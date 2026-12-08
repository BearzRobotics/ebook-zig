// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! RAR archives (versions 4 and 5), read through the vendored libarchive
//! (docs/decisions/0009-libarchive-for-rar.md). Only for comic books.
//!
//! libarchive reads an archive from front to back, so every `read` opens the
//! archive again and passes over what comes first. Nothing is shared between
//! calls, and several threads may read at once.
//!
//! Not read: encrypted entries, archives split into volumes, and solid RAR 4
//! archives (libarchive's limits). libarchive allocates with `malloc`, not
//! with the caller's allocator.
//!
//! With `-Dcbr=false`, or on a target where that is the default, every `open`
//! fails with `error.Unsupported` and nothing of libarchive is linked.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("limits.zig").Limits;
const zip = @import("zip.zig");

pub const enabled = @import("build_options").cbr;

/// Whether `bytes` begin like a RAR 4 or RAR 5 archive.
pub fn isRar(bytes: []const u8) bool {
    return mem.startsWith(u8, bytes, "Rar!\x1a\x07\x00") or mem.startsWith(u8, bytes, "Rar!\x1a\x07\x01\x00");
}

pub const Entry = struct {
    /// UTF-8 and a safe relative path. A name that is neither is replaced by
    /// `entry<number>` with the same extension.
    name: []const u8,
    /// What the header says.
    size: u64,
    encrypted: bool,
    /// Which header of the archive this is, counting from zero.
    ordinal: u32,
    /// The CRC-32 of a RAR 4 file, which `read` checks: libarchive stops
    /// before its own check there. It does check RAR 5.
    crc32: ?u32,
};

/// The checksums in the file headers of a RAR 4 archive, in order; none for
/// RAR 5. The block layout is that of RAR's "technote".
fn rar4Checksums(a: mem.Allocator, bytes: []const u8, most: u32) mem.Allocator.Error![]const u32 {
    const signature = "Rar!\x1a\x07\x00";
    var list: std.ArrayList(u32) = .empty;
    if (!mem.startsWith(u8, bytes, signature)) return list.items;
    var rest = bytes[signature.len..];
    while (rest.len >= 7 and list.items.len < most) {
        const kind = rest[2];
        const flags = mem.readInt(u16, rest[3..5], .little);
        const size = mem.readInt(u16, rest[5..7], .little);
        if (size < 7 or size > rest.len) break;
        const is_file = kind == 0x74;
        var data: u64 = 0;
        // Files and sub-blocks are always followed by their data.
        if (is_file or kind == 0x7a or flags & 0x8000 != 0) {
            if (size < 11) break;
            data = mem.readInt(u32, rest[7..11], .little);
        }
        if (is_file) {
            if (size < 32) break;
            if (flags & 0x100 != 0) {
                if (size < 40) break;
                data |= @as(u64, mem.readInt(u32, rest[32..36], .little)) << 32;
            }
            try list.append(a, mem.readInt(u32, rest[16..20], .little));
        }
        if (data > rest.len - size) break;
        rest = rest[size + @as(usize, @intCast(data)) ..];
    }
    return list.items;
}

const c = struct {
    const Handle = opaque {};
    const EntryHandle = opaque {};
    const ok = 0;
    const eof = 1;
    const warn = -20;
    const regular_file = 0o100000;

    extern fn archive_read_new() ?*Handle;
    extern fn archive_read_free(*Handle) c_int;
    extern fn archive_read_support_format_rar(*Handle) c_int;
    extern fn archive_read_support_format_rar5(*Handle) c_int;
    extern fn archive_read_open_memory(*Handle, [*]const u8, usize) c_int;
    extern fn archive_read_next_header(*Handle, *?*EntryHandle) c_int;
    extern fn archive_read_data(*Handle, [*]u8, usize) isize;
    extern fn archive_errno(*Handle) c_int;
    extern fn archive_entry_pathname(*EntryHandle) ?[*:0]const u8;
    extern fn archive_entry_pathname_utf8(*EntryHandle) ?[*:0]const u8;
    extern fn archive_entry_size(*EntryHandle) i64;
    extern fn archive_entry_size_is_set(*EntryHandle) c_int;
    extern fn archive_entry_filetype(*EntryHandle) c_uint;
    extern fn archive_entry_is_encrypted(*EntryHandle) c_int;
};

fn fail(diag: ?*Diagnostic, code: diagnostics.Code, name: []const u8, err: Error) Error {
    Diagnostic.report(diag, code, name, null);
    return err;
}

/// What went wrong with `handle`.
fn failed(handle: *c.Handle, diag: ?*Diagnostic, name: []const u8) Error {
    if (c.archive_errno(handle) == @backingInt(std.posix.E.NOMEM)) return error.OutOfMemory;
    return fail(diag, .rar_invalid, name, error.CorruptEntry);
}

fn start(bytes: []const u8, diag: ?*Diagnostic) Error!*c.Handle {
    const handle = c.archive_read_new() orelse return error.OutOfMemory;
    errdefer _ = c.archive_read_free(handle);
    // Only these two formats and no filters, so that nothing else can be fed in.
    if (c.archive_read_support_format_rar(handle) != c.ok or
        c.archive_read_support_format_rar5(handle) != c.ok or
        c.archive_read_open_memory(handle, bytes.ptr, bytes.len) != c.ok) return failed(handle, diag, "");
    return handle;
}

pub const Archive = struct {
    arena: std.heap.ArenaAllocator,
    /// Borrowed.
    bytes: []const u8,
    limits: Limits,
    /// The regular files, in archive order.
    entries: []const Entry,
    /// Why the list stops short of the end of the file.
    problem: ?Diagnostic,

    /// Lists the archive. A damaged one gives the entries before the damage;
    /// it fails if there are none.
    pub fn open(gpa: mem.Allocator, bytes: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Archive {
        if (!enabled) return fail(diag, .rar_disabled, "", error.Unsupported);
        if (bytes.len > limits.max_archive_bytes) return fail(diag, .limit_archive_bytes, "", error.LimitExceeded);
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();

        const handle = try start(bytes, diag);
        defer _ = c.archive_read_free(handle);
        var entries: std.ArrayList(Entry) = .empty;
        var problem: ?Diagnostic = null;
        var ordinal: u32 = 0;
        const checksums = try rar4Checksums(a, bytes, limits.max_archive_entries);
        while (true) : (ordinal += 1) {
            var found: ?*c.EntryHandle = null;
            const result = c.archive_read_next_header(handle, &found);
            if (result == c.eof) break;
            if (result != c.ok and result != c.warn) {
                var why: Diagnostic = .{};
                const err = failed(handle, &why, "");
                if (err == error.OutOfMemory or entries.items.len == 0) {
                    if (diag) |d| d.* = why;
                    return err;
                }
                problem = why;
                break;
            }
            if (ordinal == limits.max_archive_entries) return fail(diag, .limit_archive_entries, "", error.LimitExceeded);
            const entry = found.?;
            if (c.archive_entry_filetype(entry) != c.regular_file) continue;
            const raw = c.archive_entry_pathname_utf8(entry) orelse c.archive_entry_pathname(entry);
            var name: []const u8 = if (raw) |r| mem.span(r) else "";
            if (name.len > limits.max_name_bytes) return fail(diag, .limit_name_bytes, "", error.LimitExceeded);
            if (name.len == 0 or zip.checkName(name) != null) {
                var extension = std.fs.path.extension(name);
                if (extension.len > 8 or !std.unicode.utf8ValidateSlice(extension)) extension = "";
                name = try std.fmt.allocPrint(a, "entry{d}{s}", .{ ordinal, extension });
            } else name = try a.dupe(u8, name);
            try entries.append(a, .{
                .name = name,
                .size = @intCast(@max(c.archive_entry_size(entry), 0)),
                .encrypted = c.archive_entry_is_encrypted(entry) != 0,
                .ordinal = ordinal,
                .crc32 = if (ordinal < checksums.len) checksums[ordinal] else null,
            });
        }
        return .{
            .bytes = bytes,
            .limits = limits,
            .entries = entries.items,
            .problem = problem,
            // Copied last: it must hold everything allocated from it.
            .arena = arena,
        };
    }

    pub fn deinit(a: *Archive) void {
        a.arena.deinit();
        a.* = undefined;
    }

    /// The bytes of `entry`, which the caller frees with `gpa`. Bounded by
    /// `Limits.max_entry_bytes`; the checksum is checked.
    pub fn read(a: *const Archive, gpa: mem.Allocator, entry: *const Entry, diag: ?*Diagnostic) Error![]u8 {
        if (!enabled) return fail(diag, .rar_disabled, "", error.Unsupported);
        const name = entry.name;
        if (entry.encrypted) return fail(diag, .rar_encrypted, name, error.Unsupported);
        if (entry.size > a.limits.max_entry_bytes) return fail(diag, .limit_entry_bytes, name, error.LimitExceeded);

        const handle = try start(a.bytes, diag);
        defer _ = c.archive_read_free(handle);
        var header: ?*c.EntryHandle = null;
        for (0..@as(usize, entry.ordinal) + 1) |_| {
            const result = c.archive_read_next_header(handle, &header);
            if (result != c.ok and result != c.warn) return failed(handle, diag, name);
        }

        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        // The declared size is only a hint: a few bytes must not reserve much.
        try out.ensureTotalCapacity(gpa, @intCast(@min(entry.size, @as(u64, a.bytes.len) *| 8)));
        var chunk: [32 * 1024]u8 = undefined;
        while (true) {
            const n = c.archive_read_data(handle, &chunk, chunk.len);
            if (n == 0) break;
            if (n < 0) return failed(handle, diag, name);
            if (@as(u64, @intCast(n)) > a.limits.max_entry_bytes - out.items.len) return fail(diag, .limit_entry_bytes, name, error.LimitExceeded);
            try out.appendSlice(gpa, chunk[0..@intCast(n)]);
        }
        if (c.archive_entry_size_is_set(header.?) != 0 and out.items.len != entry.size) return fail(diag, .rar_invalid, name, error.CorruptEntry);
        if (entry.crc32) |expected| {
            if (std.hash.Crc32.hash(out.items) != expected) return fail(diag, .rar_invalid, name, error.CorruptEntry);
        }
        return out.toOwnedSlice(gpa);
    }
};

/// A RAR 4 archive of stored (uncompressed) files, for tests; the caller frees
/// it.
pub fn testArchive(gpa: mem.Allocator, files: []const [2][]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, "Rar!\x1a\x07\x00");
    // The main header: type, flags, size and two reserved fields.
    try testHeader(gpa, &out, "\x73\x00\x00\x0d\x00\x00\x00\x00\x00\x00\x00");
    for (files) |file| {
        const name, const data = file;
        var header: std.ArrayList(u8) = .empty;
        defer header.deinit(gpa);
        // Type "file", and the flag saying that data follows.
        try header.appendSlice(gpa, "\x74\x00\x80");
        try testInt(gpa, &header, u16, @intCast(32 + name.len));
        try testInt(gpa, &header, u32, @intCast(data.len));
        try testInt(gpa, &header, u32, @intCast(data.len));
        try header.append(gpa, 3); // made on Unix
        try testInt(gpa, &header, u32, std.hash.Crc32.hash(data));
        try testInt(gpa, &header, u32, 0x21 << 16); // 1980-01-01
        try header.appendSlice(gpa, "\x1d\x30"); // version 2.9, stored
        try testInt(gpa, &header, u16, @intCast(name.len));
        try testInt(gpa, &header, u32, 0o100644);
        try header.appendSlice(gpa, name);
        try testHeader(gpa, &out, header.items);
        try out.appendSlice(gpa, data);
    }
    try testHeader(gpa, &out, "\x7b\x00\x40\x07\x00");
    return out.toOwnedSlice(gpa);
}

fn testInt(gpa: mem.Allocator, out: *std.ArrayList(u8), comptime T: type, value: T) !void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    mem.writeInt(T, &bytes, value, .little);
    try out.appendSlice(gpa, &bytes);
}

/// `rest` behind its checksum, the low half of its CRC-32.
fn testHeader(gpa: mem.Allocator, out: *std.ArrayList(u8), rest: []const u8) !void {
    try testInt(gpa, out, u16, @truncate(std.hash.Crc32.hash(rest)));
    try out.appendSlice(gpa, rest);
}
