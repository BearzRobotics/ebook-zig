// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Tar archives, for `.cbt` comics: the `ustar` and `pax` interchange formats
//! of POSIX.1 (the `pax` utility, "ustar Interchange Format" and "pax
//! Interchange Format"), the older header without a magic number, and GNU
//! tar's long names and base-256 sizes.
//!
//! Entries are the files as they lie in the archive. An archive compressed with
//! gzip, bzip2, XZ or Zstandard (`compressed.zig`) is unpacked whole when
//! opened, within `Limits.max_unpacked_tar`. Sparse files are left out.
//! Several threads may read at once.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("limits.zig").Limits;
const zip = @import("zip.zig");
const compressed = @import("compressed.zig");

const block = 512;

pub const Entry = struct {
    /// UTF-8 and a safe relative path. A name that is neither is replaced by
    /// `entry<number>` with the same extension.
    name: []const u8,
    data: []const u8,
};

/// An octal number, or GNU's base-256 form; null if it is neither.
fn number(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    if (text[0] == 0x80) {
        var value: u64 = 0;
        for (text[1..]) |b| value = std.math.add(u64, std.math.mul(u64, value, 256) catch return null, b) catch return null;
        return value;
    }
    const digits = mem.trim(u8, text, " \x00");
    var value: u64 = 0;
    for (digits) |c| {
        if (c < '0' or c > '7') return null;
        value = std.math.add(u64, std.math.mul(u64, value, 8) catch return null, c - '0') catch return null;
    }
    return value;
}

/// Whether the 512 bytes are a header whose checksum is right.
fn checks(header: *const [block]u8) bool {
    const wanted = number(header[148..156]) orelse return false;
    var sum: u64 = 0;
    for (header, 0..) |b, i| sum += if (i >= 148 and i < 156) ' ' else b;
    return sum == wanted;
}

/// Whether `bytes` begin like a tar archive.
pub fn isTar(bytes: []const u8) bool {
    return bytes.len >= block and bytes[0] != 0 and checks(bytes[0..block]);
}

fn field(bytes: []const u8) []const u8 {
    return bytes[0 .. mem.indexOfScalar(u8, bytes, 0) orelse bytes.len];
}

/// Whether `bytes` are a compressed file that begins like a tar archive. A
/// file that claims more than `Limits.max_unpacked_tar` bytes (an XZ stream,
/// which says so up front) is not looked into: it counts as one, and `open`
/// refuses it with the limit, as it does for the other compressions.
pub fn isCompressedTar(gpa: mem.Allocator, bytes: []const u8, limits: Limits) error{OutOfMemory}!bool {
    const how = compressed.kind(bytes) orelse return false;
    var first: [block]u8 = undefined;
    compressed.head(gpa, how, bytes, &first, limits.max_unpacked_tar) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooLarge => return true,
        else => return false,
    };
    return isTar(&first);
}

const Extended = struct {
    path: ?[]const u8 = null,
    size: ?u64 = null,
};

/// The records of a `pax` extended header: "length key=value\n", where the
/// length counts the whole record.
fn extended(data: []const u8, into: *Extended) void {
    var rest = data;
    while (rest.len != 0) {
        const space = mem.indexOfScalar(u8, rest, ' ') orelse return;
        const length = std.fmt.parseInt(usize, rest[0..space], 10) catch return;
        if (length <= space + 1 or length > rest.len or rest[length - 1] != '\n') return;
        const record = rest[space + 1 .. length - 1];
        rest = rest[length..];
        const equals = mem.indexOfScalar(u8, record, '=') orelse continue;
        const value = record[equals + 1 ..];
        if (mem.eql(u8, record[0..equals], "path")) into.path = value;
        if (mem.eql(u8, record[0..equals], "size")) into.size = std.fmt.parseInt(u64, value, 10) catch null;
    }
}

pub const Archive = struct {
    arena: std.heap.ArenaAllocator,
    limits: Limits,
    /// The regular files, in archive order. Their data lies in the archive, or
    /// in `unpacked`.
    entries: []const Entry,
    /// A compressed archive, unpacked; allocated with `arena`'s allocator.
    unpacked: ?[]u8 = null,
    /// Why the list stops short of the end of the file.
    problem: ?Diagnostic,

    /// Lists the archive, which may be compressed and must outlive the result.
    /// A damaged one gives the entries before the damage; it fails if there
    /// are none. A damaged compressed stream fails altogether.
    pub fn open(gpa: mem.Allocator, input: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Archive {
        if (input.len > limits.max_archive_bytes) return fail(diag, .limit_archive_bytes, error.LimitExceeded);
        var unpacked: ?[]u8 = null;
        errdefer if (unpacked) |u| gpa.free(u);
        if (compressed.kind(input)) |how| {
            unpacked = compressed.all(gpa, how, input, limits.max_unpacked_tar) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.TooLarge => fail(diag, .limit_inflated_bytes, error.LimitExceeded),
                error.Unsupported => fail(diag, .tar_invalid, error.Unsupported),
                error.Corrupt => fail(diag, .tar_invalid, error.InvalidPublication),
            };
        }
        const bytes: []const u8 = unpacked orelse input;
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();

        var entries: std.ArrayList(Entry) = .empty;
        var problem: ?Diagnostic = null;
        var next: Extended = .{};
        var at: usize = 0;
        var headers: u32 = 0;
        while (true) {
            // The end is a block of zeros; many archives are simply cut there.
            if (at == bytes.len) break;
            if (bytes.len - at < block) {
                problem = damaged();
                break;
            }
            const header = bytes[at..][0..block];
            if (mem.allEqual(u8, header, 0)) break;
            at += block;
            const kind = header[156];
            var size = number(header[124..136]) orelse {
                problem = damaged();
                break;
            };
            if (!checks(header)) {
                problem = damaged();
                break;
            }
            // Headers that describe the next one have their own sizes.
            const descriptive = kind == 'x' or kind == 'g' or kind == 'L' or kind == 'K';
            if (!descriptive) size = next.size orelse size;
            // Links, devices, directories and pipes have no data.
            if (kind >= '2' and kind <= '6') size = 0;
            if (size > bytes.len - at) {
                problem = damaged();
                break;
            }
            const data = bytes[at..][0..@intCast(size)];
            // Data is padded to a whole block.
            at += @min(mem.alignForward(usize, data.len, block), bytes.len - at);
            if (headers == limits.max_archive_entries) return fail(diag, .limit_archive_entries, error.LimitExceeded);
            headers += 1;

            switch (kind) {
                'x' => extended(data, &next),
                'L' => next.path = field(data),
                'g', 'K' => {},
                else => {
                    defer next = .{};
                    if (kind != '0' and kind != 0 and kind != '7') continue;
                    var name = next.path orelse blk: {
                        const base = field(header[0..100]);
                        // Only POSIX headers use these bytes for the directory.
                        const prefix = if (mem.eql(u8, header[257..263], "ustar\x00")) field(header[345..500]) else "";
                        break :blk if (prefix.len == 0) base else try std.fmt.allocPrint(a, "{s}/{s}", .{ prefix, base });
                    };
                    // The old form of a directory.
                    if (mem.endsWith(u8, name, "/")) continue;
                    if (name.len > limits.max_name_bytes) return fail(diag, .limit_name_bytes, error.LimitExceeded);
                    name = try zip.safeName(a, name, headers - 1);
                    try entries.append(a, .{ .name = name, .data = data });
                },
            }
        }
        if (problem != null and entries.items.len == 0) {
            if (diag) |d| d.* = problem.?;
            return error.InvalidPublication;
        }
        return .{
            .limits = limits,
            .entries = entries.items,
            .unpacked = unpacked,
            .problem = problem,
            // Copied last: it must hold everything allocated from it.
            .arena = arena,
        };
    }

    fn damaged() Diagnostic {
        var d: Diagnostic = .{};
        Diagnostic.report(&d, .tar_invalid, "", null);
        return d;
    }

    fn fail(diag: ?*Diagnostic, code: diagnostics.Code, err: Error) Error {
        Diagnostic.report(diag, code, "", null);
        return err;
    }

    pub fn deinit(a: *Archive) void {
        if (a.unpacked) |u| a.arena.child_allocator.free(u);
        a.arena.deinit();
        a.* = undefined;
    }

    /// A copy of `entry`'s bytes, which the caller frees with `gpa`.
    pub fn read(a: *const Archive, gpa: mem.Allocator, entry: *const Entry, diag: ?*Diagnostic) Error![]u8 {
        if (entry.data.len > a.limits.max_entry_bytes) {
            Diagnostic.report(diag, .limit_entry_bytes, entry.name, null);
            return error.LimitExceeded;
        }
        return gpa.dupe(u8, entry.data);
    }
};

pub const TestFile = struct {
    name: []const u8,
    data: []const u8,
    kind: u8 = '0',
};

/// A `ustar` archive, for tests; the caller frees it.
pub fn testArchive(gpa: mem.Allocator, files: []const TestFile) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (files) |file| {
        var header: [block]u8 = @splat(0);
        @memcpy(header[0..file.name.len], file.name);
        header[100..108].* = "0000644\x00".*;
        _ = try std.fmt.bufPrint(header[124..136], "{o:0>11}\x00", .{file.data.len});
        header[156] = file.kind;
        header[257..265].* = "ustar\x0000".*;
        header[148..156].* = @splat(' ');
        var sum: u32 = 0;
        for (header) |b| sum += b;
        _ = try std.fmt.bufPrint(header[148..156], "{o:0>6}\x00 ", .{sum});
        try out.appendSlice(gpa, &header);
        try out.appendSlice(gpa, file.data);
        try out.appendNTimes(gpa, 0, mem.alignForward(usize, file.data.len, block) - file.data.len);
    }
    try out.appendNTimes(gpa, 0, 2 * block);
    return out.toOwnedSlice(gpa);
}
