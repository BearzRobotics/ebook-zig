// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! 7z archives, for `.cb7` comics. The layout is that of `7zFormat.txt` (7-Zip,
//! `DOC/`); the method identifiers are those of `Methods.txt`.
//!
//! Read: files stored, or compressed with LZMA, LZMA2 or Deflate, with or
//! without the Delta filter. Not read: PPMd, BZip2, the BCJ branch filters and
//! encryption; entries that use them fail when read. Names that are encrypted
//! make the whole archive unreadable.
//!
//! In a "solid" archive many files are compressed as one stream, and reading
//! one decompresses everything before it. The first read that has to go far
//! into such a block decompresses all of it and keeps it, up to
//! `Limits.max_solid_cache`; reads near the start keep nothing. Several threads
//! may read at once: the allocator given to `open` must allow that.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("limits.zig").Limits;
const lzma = @import("lzma.zig");
const zip = @import("zip.zig");

const signature = "7z\xbc\xaf\x27\x1c";

/// The longest header, packed or not, that is read.
const max_header = 64 * 1024 * 1024;

/// A read that ends further into a block than this keeps the whole block.
const keep_beyond = 16 * 1024 * 1024;

/// The decompressed blocks of an archive, as they come to be needed.
const Cache = struct {
    gpa: mem.Allocator,
    blocks: []std.atomic.Value(?[*]u8),
    held: std.atomic.Value(u64),
};

pub fn is7z(bytes: []const u8) bool {
    return mem.startsWith(u8, bytes, signature);
}

pub const Entry = struct {
    /// UTF-8 and a safe relative path. A name that is neither is replaced by
    /// `entry<number>` with the same extension.
    name: []const u8,
    size: u64,
    encrypted: bool,
    folder: u32,
    /// Where the file starts in the folder's output.
    offset: u64,
    crc32: ?u32,
};

const Method = enum { copy, lzma, lzma2, deflate, encrypted, other };

/// One stream of compressed data and how to undo it.
const Folder = struct {
    method: Method = .other,
    props: []const u8 = &.{},
    /// The distance of a Delta filter, or 0.
    delta: u16 = 0,
    packed_offset: u64 = 0,
    packed_size: u64 = 0,
    size: u64 = 0,
    crc32: ?u32 = null,
    /// Where the data is in the archive's pack streams.
    first_stream: u64 = 0,
    streams: u64 = 1,
    outputs: u64 = 1,
    /// The output that is the folder's.
    final: u64 = 0,
};

/// A file's place in a folder.
const Part = struct { folder: u32, offset: u64, size: u64, crc32: ?u32 };

const Streams = struct {
    folders: []Folder = &.{},
    parts: []Part = &.{},
};

const ParseError = error{ Bad, OutOfMemory, TooMany };

const Cursor = struct {
    data: []const u8,

    fn take(c: *Cursor, n: u64) ParseError![]const u8 {
        if (n > c.data.len) return error.Bad;
        const out = c.data[0..@intCast(n)];
        c.data = c.data[@intCast(n)..];
        return out;
    }

    fn byte(c: *Cursor) ParseError!u8 {
        return (try c.take(1))[0];
    }

    /// 7z's variable-length number: the first byte's leading ones count the
    /// bytes that follow.
    fn number(c: *Cursor) ParseError!u64 {
        const first = try c.byte();
        var mask: u8 = 0x80;
        var value: u64 = 0;
        for (0..8) |i| {
            if (first & mask == 0) return value | @as(u64, first & (mask -% 1)) << @intCast(8 * i);
            value |= @as(u64, try c.byte()) << @intCast(8 * i);
            mask >>= 1;
        }
        return value;
    }

    /// A number of things, each of which takes at least a bit of what is left,
    /// so that a few bytes cannot ask for a great deal of memory.
    fn count(c: *Cursor, most: u64) ParseError!usize {
        const n = try c.number();
        if (n > most) return error.TooMany;
        if (n > c.data.len *| 8) return error.Bad;
        return @intCast(n);
    }

    fn bits(c: *Cursor, a: mem.Allocator, n: usize) ParseError![]bool {
        const raw = try c.take((n + 7) / 8);
        const out = try a.alloc(bool, n);
        for (out, 0..) |*b, i| b.* = raw[i / 8] & (@as(u8, 0x80) >> @intCast(i % 8)) != 0;
        return out;
    }

    /// A list of CRCs, some of which may be left out.
    fn digests(c: *Cursor, a: mem.Allocator, n: usize) ParseError![]?u32 {
        var defined: ?[]bool = null;
        if (try c.byte() == 0) defined = try c.bits(a, n);
        const out = try a.alloc(?u32, n);
        for (out, 0..) |*crc, i| {
            crc.* = if (defined == null or defined.?[i]) mem.readInt(u32, (try c.take(4))[0..4], .little) else null;
        }
        return out;
    }
};

const id = struct {
    const end = 0x00;
    const header = 0x01;
    const archive_properties = 0x02;
    const additional_streams = 0x03;
    const main_streams = 0x04;
    const files = 0x05;
    const pack_info = 0x06;
    const unpack_info = 0x07;
    const substreams = 0x08;
    const size = 0x09;
    const crc = 0x0a;
    const folder = 0x0b;
    const unpack_size = 0x0c;
    const num_unpack_stream = 0x0d;
    const empty_stream = 0x0e;
    const name = 0x11;
    const encoded_header = 0x17;
};

fn methodOf(coder: []const u8) Method {
    // Copy may be written with no identifier at all.
    if (coder.len == 0) return .copy;
    const known = [_]struct { []const u8, Method }{
        .{ "\x00", .copy },                  .{ "\x21", .lzma2 },
        .{ "\x03\x01\x01", .lzma },          .{ "\x04\x01\x08", .deflate },
        .{ "\x06\xf1\x07\x01", .encrypted },
    };
    for (known) |k| if (mem.eql(u8, coder, k[0])) return k[1];
    return .other;
}

const Coder = struct { id: []const u8, props: []const u8, inputs: u64, outputs: u64 };

/// Reads one folder's description: its coders and how they are joined.
fn parseFolder(c: *Cursor) ParseError!Folder {
    var folder: Folder = .{};
    const n = try c.count(64);
    if (n == 0) return error.Bad;
    var coders: [64]Coder = undefined;
    var inputs: u64 = 0;
    var outputs: u64 = 0;
    for (coders[0..n]) |*coder| {
        const flags = try c.byte();
        if (flags & 0x80 != 0) return error.Bad;
        coder.* = .{ .id = try c.take(flags & 0x0f), .props = &.{}, .inputs = 1, .outputs = 1 };
        if (flags & 0x10 != 0) {
            coder.inputs = try c.count(64);
            coder.outputs = try c.count(64);
        }
        if (flags & 0x20 != 0) coder.props = try c.take(try c.number());
        inputs += coder.inputs;
        outputs += coder.outputs;
    }
    if (outputs == 0 or outputs - 1 > inputs) return error.Bad;
    const pairs = outputs - 1;
    var bound: [2]u64 = .{ 0, 0 };
    var used: u64 = 0;
    for (0..@intCast(pairs)) |_| {
        const in = try c.number();
        const out = try c.number();
        if (in >= inputs or out >= outputs or out >= 64) return error.Bad;
        used |= @as(u64, 1) << @intCast(out);
        bound = .{ in, out };
    }
    const streams = inputs - pairs;
    if (streams > 1) for (0..@intCast(streams)) |_| {
        _ = try c.number();
    };
    folder.streams = streams;
    folder.outputs = outputs;
    // The output no coder takes is the folder's.
    while (folder.final < 63 and used & (@as(u64, 1) << @intCast(folder.final)) != 0) folder.final += 1;

    const simple = for (coders[0..n]) |coder| {
        if (coder.inputs != 1 or coder.outputs != 1) break false;
    } else true;
    if (!simple or n > 2) {
        for (coders[0..n]) |coder| if (methodOf(coder.id) == .encrypted) {
            folder.method = .encrypted;
        };
        return folder;
    }
    var first: usize = 0;
    if (n == 2) {
        // The coder that takes the other's output is a filter on it.
        const filter: usize = @intCast(bound[0]);
        if (bound[1] == filter) return error.Bad;
        first = 1 - filter;
        const f = coders[filter];
        if (mem.eql(u8, f.id, "\x03") and f.props.len == 1) {
            folder.delta = @as(u16, f.props[0]) + 1;
        } else {
            folder.method = if (methodOf(coders[first].id) == .encrypted) .encrypted else .other;
            return folder;
        }
    }
    folder.method = methodOf(coders[first].id);
    folder.props = coders[first].props;
    return folder;
}

fn parseStreams(a: mem.Allocator, c: *Cursor, limits: Limits) ParseError!Streams {
    var out: Streams = .{};
    var offsets: []u64 = &.{};
    var sizes: []u64 = &.{};
    var next = try c.byte();

    if (next == id.pack_info) {
        var at = try c.number();
        const n = try c.count(limits.max_archive_entries);
        offsets = try a.alloc(u64, n);
        sizes = try a.alloc(u64, n);
        next = try c.byte();
        if (next == id.size) {
            for (offsets, sizes) |*offset, *size| {
                offset.* = at;
                size.* = try c.number();
                at = std.math.add(u64, at, size.*) catch return error.Bad;
            }
            next = try c.byte();
        } else if (n != 0) return error.Bad;
        if (next == id.crc) {
            _ = try c.digests(a, n);
            next = try c.byte();
        }
        if (next != id.end) return error.Bad;
        next = try c.byte();
    }

    if (next == id.unpack_info) {
        if (try c.byte() != id.folder) return error.Bad;
        const n = try c.count(limits.max_archive_entries);
        // Folders kept elsewhere are not read.
        if (try c.byte() != 0) return error.Bad;
        out.folders = try a.alloc(Folder, n);
        var stream: u64 = 0;
        for (out.folders) |*folder| {
            folder.* = try parseFolder(c);
            if (stream >= offsets.len or folder.streams > offsets.len - stream) return error.Bad;
            folder.first_stream = stream;
            folder.packed_offset = offsets[@intCast(stream)];
            folder.packed_size = sizes[@intCast(stream)];
            // More than one input is a filter this does not read.
            if (folder.streams != 1 and folder.method != .encrypted) folder.method = .other;
            stream += folder.streams;
        }
        if (try c.byte() != id.unpack_size) return error.Bad;
        for (out.folders) |*folder| {
            for (0..@intCast(folder.outputs)) |i| {
                const size = try c.number();
                if (i == folder.final) folder.size = size;
            }
        }
        next = try c.byte();
        if (next == id.crc) {
            for (out.folders, try c.digests(a, n)) |*folder, crc| folder.crc32 = crc;
            next = try c.byte();
        }
        if (next != id.end) return error.Bad;
        next = try c.byte();
    }

    // How many files each folder holds, and their sizes.
    const counts = try a.alloc(u64, out.folders.len);
    @memset(counts, 1);
    var total: u64 = out.folders.len;
    const has_substreams = next == id.substreams;
    if (has_substreams) {
        next = try c.byte();
        if (next == id.num_unpack_stream) {
            total = 0;
            for (counts) |*n| {
                n.* = try c.number();
                total = std.math.add(u64, total, n.*) catch return error.TooMany;
            }
            next = try c.byte();
        }
    }
    if (total > limits.max_archive_entries) return error.TooMany;
    out.parts = try a.alloc(Part, @intCast(total));
    var index: usize = 0;
    const has_sizes = has_substreams and next == id.size;
    for (out.folders, counts, 0..) |folder, n, f| {
        var offset: u64 = 0;
        for (0..@intCast(n)) |i| {
            var size = folder.size - offset;
            // Every size but the last of a folder is written.
            if (i + 1 < n) {
                if (!has_sizes) return error.Bad;
                size = try c.number();
                if (size > folder.size - offset) return error.Bad;
            }
            out.parts[index] = .{ .folder = @intCast(f), .offset = offset, .size = size, .crc32 = null };
            offset += size;
            index += 1;
        }
    }
    if (has_substreams) {
        if (has_sizes) next = try c.byte();
        // A folder of one file with its own CRC has none here.
        var unknown: usize = 0;
        for (out.folders, counts) |folder, n| {
            if (n != 1 or folder.crc32 == null) unknown += @intCast(n);
        }
        var listed: []?u32 = &.{};
        if (next == id.crc) {
            listed = try c.digests(a, unknown);
            next = try c.byte();
        }
        var used: usize = 0;
        for (out.parts) |*part| {
            const folder = out.folders[part.folder];
            if (counts[part.folder] == 1 and folder.crc32 != null) {
                part.crc32 = folder.crc32;
            } else if (used < listed.len) {
                part.crc32 = listed[used];
                used += 1;
            }
        }
        if (next != id.end) return error.Bad;
        next = try c.byte();
    } else for (out.parts) |*part| {
        part.crc32 = out.folders[part.folder].crc32;
    }
    if (next != id.end) return error.Bad;
    return out;
}

/// Decompresses `size` bytes at `offset` of a folder's output into a new
/// slice.
fn unpack(gpa: mem.Allocator, bytes: []const u8, folder: Folder, offset: u64, size: u64, max_window: u64) (lzma.Error || error{ Unsupported, Encrypted })![]u8 {
    switch (folder.method) {
        .encrypted => return error.Encrypted,
        .other => return error.Unsupported,
        else => {},
    }
    // Pack positions count from the end of the 32-byte signature header.
    const start = std.math.add(u64, 32, folder.packed_offset) catch return error.Corrupt;
    if (start > bytes.len or folder.packed_size > bytes.len - start) return error.Corrupt;
    const input = bytes[@intCast(start)..][0..@intCast(folder.packed_size)];
    if (offset > folder.size or size > folder.size - offset) return error.Corrupt;

    const out = try gpa.alloc(u8, @intCast(size));
    errdefer gpa.free(out);
    var sink: lzma.Sink = .{ .out = out, .skip = offset, .delta = folder.delta };
    if (size == 0) return out;
    switch (folder.method) {
        .copy => {
            if (input.len != folder.size) return error.Corrupt;
            // Without a filter the file is there as it is.
            if (folder.delta == 0) {
                @memcpy(out, input[@intCast(offset)..][0..out.len]);
            } else sink.write(input);
        },
        .lzma => try lzma.decompress(gpa, folder.props, input, folder.size, max_window, &sink),
        .lzma2 => try lzma.decompress2(gpa, folder.props, input, folder.size, max_window, &sink),
        .deflate => {
            var reader: std.Io.Reader = .fixed(input);
            const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
            defer gpa.free(window);
            var inflate: std.compress.flate.Decompress = .init(&reader, .raw, window);
            while (!sink.full()) {
                const byte = inflate.reader.takeByte() catch return error.Corrupt;
                sink.write(&.{byte});
            }
        },
        .encrypted, .other => unreachable,
    }
    return out;
}

fn fail(diag: ?*Diagnostic, code: diagnostics.Code, name: []const u8, err: Error) Error {
    Diagnostic.report(diag, code, name, null);
    return err;
}

pub const Archive = struct {
    arena: std.heap.ArenaAllocator,
    /// Borrowed.
    bytes: []const u8,
    limits: Limits,
    /// The files that have contents, in archive order.
    entries: []const Entry,
    folders: []const Folder,
    cache: *Cache,

    pub fn open(gpa: mem.Allocator, bytes: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Archive {
        if (bytes.len > limits.max_archive_bytes) return fail(diag, .limit_archive_bytes, "", error.LimitExceeded);
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        var out: Archive = .{ .arena = undefined, .bytes = bytes, .limits = limits, .entries = &.{}, .folders = &.{}, .cache = undefined };
        parse(gpa, arena.allocator(), &out, diag) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Bad => return fail(diag, .sevenz_invalid, "", error.InvalidPublication),
            error.TooMany => return fail(diag, .limit_archive_entries, "", error.LimitExceeded),
            error.Encrypted => return fail(diag, .sevenz_encrypted, "", error.Unsupported),
            error.Reported => return error.InvalidPublication,
        };
        const cache = try arena.allocator().create(Cache);
        const blocks = try arena.allocator().alloc(std.atomic.Value(?[*]u8), out.folders.len);
        @memset(blocks, .init(null));
        cache.* = .{ .gpa = gpa, .blocks = blocks, .held = .init(0) };
        out.cache = cache;
        // Copied last: it must hold everything allocated from it.
        out.arena = arena;
        return out;
    }

    fn parse(gpa: mem.Allocator, a: mem.Allocator, out: *Archive, diag: ?*Diagnostic) (ParseError || error{ Encrypted, Reported })!void {
        const bytes = out.bytes;
        const limits = out.limits;
        if (bytes.len < 32 or !is7z(bytes) or bytes[6] != 0) return error.Bad;
        if (std.hash.Crc32.hash(bytes[12..32]) != mem.readInt(u32, bytes[8..12], .little)) return error.Bad;
        const offset = mem.readInt(u64, bytes[12..20], .little);
        const size = mem.readInt(u64, bytes[20..28], .little);
        // An empty archive.
        if (size == 0) return;
        if (size > max_header or offset > bytes.len - 32 or size > bytes.len - 32 - offset) return error.Bad;
        var header: []const u8 = bytes[@intCast(32 + offset)..][0..@intCast(size)];
        if (std.hash.Crc32.hash(header) != mem.readInt(u32, bytes[28..32], .little)) return error.Bad;

        var c: Cursor = .{ .data = header };
        var kind = try c.byte();
        if (kind == id.encoded_header) {
            const streams = try parseStreams(a, &c, limits);
            if (streams.folders.len != 1) return error.Bad;
            const folder = streams.folders[0];
            if (folder.size > max_header) return error.Bad;
            header = unpack(a, bytes, folder, 0, folder.size, max_header) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Encrypted => return error.Encrypted,
                else => return error.Bad,
            };
            if (folder.crc32) |crc| if (std.hash.Crc32.hash(header) != crc) return error.Bad;
            c = .{ .data = header };
            kind = try c.byte();
        }
        if (kind != id.header) return error.Bad;

        var streams: Streams = .{};
        var next = try c.byte();
        if (next == id.archive_properties) {
            while (true) {
                if (try c.byte() == id.end) break;
                _ = try c.take(try c.number());
            }
            next = try c.byte();
        }
        if (next == id.additional_streams) return error.Bad;
        if (next == id.main_streams) {
            streams = try parseStreams(a, &c, limits);
            next = try c.byte();
        }
        out.folders = streams.folders;
        if (next == id.end) return;
        if (next != id.files) return error.Bad;

        const count = try c.count(limits.max_archive_entries);
        const empty = try a.alloc(bool, count);
        @memset(empty, false);
        var names: []const u8 = &.{};
        while (true) {
            const property = try c.byte();
            if (property == id.end) break;
            var body: Cursor = .{ .data = try c.take(try c.number()) };
            switch (property) {
                id.empty_stream => @memcpy(empty, try body.bits(a, count)),
                id.name => {
                    if (try body.byte() != 0) return error.Bad;
                    names = body.data;
                },
                else => {},
            }
        }

        var entries: std.ArrayList(Entry) = .empty;
        var units: std.ArrayList(u16) = .empty;
        defer units.deinit(gpa);
        var part: usize = 0;
        var at: usize = 0;
        for (empty, 0..) |is_empty, number| {
            // UTF-16LE, ended by a zero.
            units.clearRetainingCapacity();
            while (at + 2 <= names.len) {
                const unit = mem.readInt(u16, names[at..][0..2], .little);
                at += 2;
                if (unit == 0) break;
                if (units.items.len == limits.max_name_bytes) {
                    Diagnostic.report(diag, .limit_name_bytes, "", null);
                    return error.Reported;
                }
                try units.append(gpa, mem.nativeToLittle(u16, unit));
            }
            // Directories and empty files have no stream.
            if (is_empty) continue;
            if (part >= streams.parts.len) return error.Bad;
            const p = streams.parts[part];
            part += 1;
            var name: []const u8 = std.unicode.utf16LeToUtf8Alloc(a, units.items) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => "",
            };
            if (name.len > limits.max_name_bytes) name = "";
            name = try zip.safeName(a, name, number);
            try entries.append(a, .{
                .name = name,
                .size = p.size,
                .encrypted = streams.folders[p.folder].method == .encrypted,
                .folder = p.folder,
                .offset = p.offset,
                .crc32 = p.crc32,
            });
        }
        out.entries = entries.items;
    }

    pub fn deinit(a: *Archive) void {
        for (a.cache.blocks, a.folders) |*kept, folder| {
            if (kept.load(.acquire)) |data| a.cache.gpa.free(data[0..@intCast(folder.size)]);
        }
        a.arena.deinit();
        a.* = undefined;
    }

    /// The bytes of `entry`, which the caller frees with `gpa`. Bounded by
    /// `Limits.max_entry_bytes`; the checksum is checked.
    pub fn read(a: *const Archive, gpa: mem.Allocator, entry: *const Entry, diag: ?*Diagnostic) Error![]u8 {
        const name = entry.name;
        if (entry.size > a.limits.max_entry_bytes) return fail(diag, .limit_entry_bytes, name, error.LimitExceeded);
        // What comes before it in a solid folder is decompressed too.
        if (entry.offset +| entry.size > a.limits.max_inflated_bytes) return fail(diag, .limit_inflated_bytes, name, error.LimitExceeded);
        const folder = a.folders[entry.folder];
        const data = if (a.keptBlock(entry)) |whole|
            try gpa.dupe(u8, whole[@intCast(entry.offset)..][0..@intCast(entry.size)])
        else
            unpack(gpa, a.bytes, folder, entry.offset, entry.size, a.limits.max_entry_bytes) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Corrupt => return fail(diag, .sevenz_invalid, name, error.CorruptEntry),
                error.TooLarge => return fail(diag, .limit_entry_bytes, name, error.LimitExceeded),
                error.Unsupported => return fail(diag, .sevenz_invalid, name, error.Unsupported),
                error.Encrypted => return fail(diag, .sevenz_encrypted, name, error.Unsupported),
            };
        errdefer gpa.free(data);
        if (entry.crc32) |crc| {
            if (std.hash.Crc32.hash(data) != crc) return fail(diag, .sevenz_invalid, name, error.CorruptEntry);
        }
        return data;
    }

    /// The whole block that holds `entry`, if it is or can now be kept.
    fn keptBlock(a: *const Archive, entry: *const Entry) ?[]const u8 {
        const folder = a.folders[entry.folder];
        const slot = &a.cache.blocks[entry.folder];
        if (slot.load(.acquire)) |data| return data[0..@intCast(folder.size)];
        // Stored data needs no keeping.
        if (folder.method == .copy and folder.delta == 0) return null;
        if (entry.offset + entry.size <= keep_beyond or folder.size > a.limits.max_inflated_bytes) return null;
        // Room first, so that several blocks stay within the limit together.
        if (a.cache.held.fetchAdd(folder.size, .monotonic) +| folder.size > a.limits.max_solid_cache) {
            _ = a.cache.held.fetchSub(folder.size, .monotonic);
            return null;
        }
        // A failure here is left to the read of the one file, which may still
        // succeed: the damage can lie after it.
        const whole = unpack(a.cache.gpa, a.bytes, folder, 0, folder.size, a.limits.max_entry_bytes) catch {
            _ = a.cache.held.fetchSub(folder.size, .monotonic);
            return null;
        };
        if (slot.cmpxchgStrong(null, whole.ptr, .acq_rel, .acquire)) |first| {
            // Another thread was quicker.
            a.cache.gpa.free(whole);
            _ = a.cache.held.fetchSub(folder.size, .monotonic);
            return first.?[0..@intCast(folder.size)];
        }
        return whole;
    }
};

/// A 7z archive of stored files in one solid folder, for tests; the caller
/// frees it. Names are ASCII.
pub fn testArchive(gpa: mem.Allocator, files: []const [2][]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendNTimes(gpa, 0, 32);
    var total: usize = 0;
    for (files) |file| {
        try out.appendSlice(gpa, file[1]);
        total += file[1].len;
    }
    var h: std.ArrayList(u8) = .empty;
    defer h.deinit(gpa);
    try h.appendSlice(gpa, &.{ id.header, id.main_streams, id.pack_info, 0, 1, id.size });
    try testNumber(gpa, &h, total);
    try h.appendSlice(gpa, &.{ id.end, id.unpack_info, id.folder, 1, 0, 1, 1, 0, id.unpack_size });
    try testNumber(gpa, &h, total);
    try h.appendSlice(gpa, &.{ id.end, id.substreams, id.num_unpack_stream });
    try testNumber(gpa, &h, files.len);
    if (files.len > 1) {
        try h.append(gpa, id.size);
        for (files[0 .. files.len - 1]) |file| try testNumber(gpa, &h, file[1].len);
    }
    try h.appendSlice(gpa, &.{ id.crc, 1 });
    for (files) |file| try testInt(gpa, &h, u32, std.hash.Crc32.hash(file[1]));
    try h.appendSlice(gpa, &.{ id.end, id.end, id.files });
    try testNumber(gpa, &h, files.len);
    var length: usize = 1;
    for (files) |file| length += 2 * (file[0].len + 1);
    try h.append(gpa, id.name);
    try testNumber(gpa, &h, length);
    try h.append(gpa, 0);
    for (files) |file| {
        for (file[0]) |c| try h.appendSlice(gpa, &.{ c, 0 });
        try h.appendSlice(gpa, &.{ 0, 0 });
    }
    try h.appendSlice(gpa, &.{ id.end, id.end });

    const offset = out.items.len - 32;
    try out.appendSlice(gpa, h.items);
    out.items[0..8].* = (signature ++ "\x00\x04").*;
    mem.writeInt(u64, out.items[12..20], offset, .little);
    mem.writeInt(u64, out.items[20..28], h.items.len, .little);
    mem.writeInt(u32, out.items[28..32], std.hash.Crc32.hash(h.items), .little);
    mem.writeInt(u32, out.items[8..12], std.hash.Crc32.hash(out.items[12..32]), .little);
    return out.toOwnedSlice(gpa);
}

fn testInt(gpa: mem.Allocator, out: *std.ArrayList(u8), comptime T: type, value: T) !void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    mem.writeInt(T, &bytes, value, .little);
    try out.appendSlice(gpa, &bytes);
}

fn testNumber(gpa: mem.Allocator, out: *std.ArrayList(u8), value: usize) !void {
    try out.append(gpa, 0xff);
    try testInt(gpa, out, u64, value);
}

const testing = std.testing;

test "a coder with no identifier is Copy" {
    try testing.expectEqual(Method.copy, methodOf(""));
    try testing.expectEqual(Method.copy, methodOf("\x00"));
}

test "a block read far in is decompressed once and kept, within its limit" {
    const gpa = testing.allocator;
    const big = try gpa.alloc(u8, keep_beyond + 100);
    defer gpa.free(big);
    var prng = std.Random.DefaultPrng.init(9);
    prng.random().bytes(big);
    // Stored data is never kept; a Delta filter of nothing makes it count.
    const file = try testArchive(gpa, &.{ .{ "a", big }, .{ "b", "the end" } });
    defer gpa.free(file);
    for ([_]u64{ 0, 1 << 30 }) |cache| {
        var a = try Archive.open(gpa, file, .{ .max_solid_cache = cache }, null);
        defer a.deinit();
        for (0..2) |_| {
            const got = try a.read(gpa, &a.entries[1], null);
            defer gpa.free(got);
            try testing.expectEqualStrings("the end", got);
        }
        try testing.expectEqual(0, a.cache.held.load(.monotonic));
        // The same bytes through the Delta filter.
        const folders = try gpa.dupe(Folder, a.folders);
        defer gpa.free(folders);
        folders[0].delta = 1;
        const plain = a.folders;
        a.folders = folders;
        defer a.folders = plain;
        var entry = a.entries[1];
        entry.crc32 = null;
        var first: [7]u8 = undefined;
        for (0..2) |round| {
            const got = try a.read(gpa, &entry, null);
            defer gpa.free(got);
            if (round == 0) first = got[0..7].* else try testing.expectEqualStrings(&first, got);
        }
        try testing.expectEqual(if (cache == 0) 0 else folders[0].size, a.cache.held.load(.monotonic));
    }
}
