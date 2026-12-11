// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! A whole file in gzip (RFC 1952), bzip2, XZ or Zstandard (RFC 8878), for
//! compressed tar comics. gzip and Zstandard are the standard library's
//! decoders, bzip2 is `bzip2.zig`, and the XZ container is read here (the
//! `.xz` file format specification of the XZ project) around `lzma.zig`.
//!
//! One gzip member and one XZ stream are read. XZ blocks must use LZMA2 alone,
//! which is what `xz` and `tar -J` write. Zstandard's checksums are not
//! checked.

const std = @import("std");
const mem = std.mem;

const lzma = @import("lzma.zig");
const bzip2 = @import("bzip2.zig");

pub const Kind = enum { gzip, bzip2, xz, zstd };

pub const Error = error{ Corrupt, TooLarge, Unsupported, OutOfMemory };

/// The widest window a Zstandard frame may ask for.
const zstd_window = 8 * 1024 * 1024;

pub fn kind(bytes: []const u8) ?Kind {
    if (mem.startsWith(u8, bytes, "\x1f\x8b\x08")) return .gzip;
    if (bytes.len > 3 and mem.startsWith(u8, bytes, "BZh") and bytes[3] >= '1' and bytes[3] <= '9') return .bzip2;
    if (mem.startsWith(u8, bytes, "\xfd7zXZ\x00")) return .xz;
    if (mem.startsWith(u8, bytes, "\x28\xb5\x2f\xfd")) return .zstd;
    return null;
}

/// The first `out.len` bytes of the content; fails if there are fewer.
pub fn head(gpa: mem.Allocator, how: Kind, bytes: []const u8, out: []u8) Error!void {
    switch (how) {
        .gzip => {
            const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
            defer gpa.free(window);
            var input: std.Io.Reader = .fixed(bytes);
            var inflate: std.compress.flate.Decompress = .init(&input, .gzip, window);
            inflate.reader.readSliceAll(out) catch return error.Corrupt;
        },
        .zstd => {
            const window = try gpa.alloc(u8, zstd_window + std.compress.zstd.block_size_max);
            defer gpa.free(window);
            var input: std.Io.Reader = .fixed(bytes);
            var frame: std.compress.zstd.Decompress = .init(&input, window, .{ .window_len = zstd_window });
            frame.reader.readSliceAll(out) catch return error.Corrupt;
        },
        .bzip2 => {
            const First = struct {
                sink: *lzma.Sink,
                pub fn write(f: @This(), data: []const u8) bzip2.Error!void {
                    f.sink.write(data);
                }
                pub fn full(f: @This()) bool {
                    return f.sink.full();
                }
            };
            var sink: lzma.Sink = .{ .out = out, .skip = 0 };
            try bzip2.decompress(gpa, bytes, First{ .sink = &sink });
            if (!sink.full()) return error.Corrupt;
        },
        .xz => {
            var sink: lzma.Sink = .{ .out = out, .skip = 0 };
            try xz(gpa, bytes, std.math.maxInt(u64), &sink, null);
            if (!sink.full()) return error.Corrupt;
        },
    }
}

/// All of the content, at most `max` bytes, which the caller frees.
pub fn all(gpa: mem.Allocator, how: Kind, bytes: []const u8, max: u64) Error![]u8 {
    const limit: std.Io.Limit = .limited64(max);
    switch (how) {
        .gzip => {
            const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
            defer gpa.free(window);
            var input: std.Io.Reader = .fixed(bytes);
            var inflate: std.compress.flate.Decompress = .init(&input, .gzip, window);
            const out = inflate.reader.allocRemaining(gpa, limit) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.StreamTooLong => return error.TooLarge,
                error.ReadFailed => return error.Corrupt,
            };
            errdefer gpa.free(out);
            // The library keeps the trailer and leaves checking it to us.
            const trailer = inflate.container_metadata.gzip;
            if (std.hash.Crc32.hash(out) != trailer.crc or @as(u32, @truncate(out.len)) != trailer.count) return error.Corrupt;
            return out;
        },
        .zstd => {
            const window = try gpa.alloc(u8, zstd_window + std.compress.zstd.block_size_max);
            defer gpa.free(window);
            var input: std.Io.Reader = .fixed(bytes);
            var frame: std.compress.zstd.Decompress = .init(&input, window, .{ .window_len = zstd_window });
            return frame.reader.allocRemaining(gpa, limit) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.StreamTooLong => return error.TooLarge,
                error.ReadFailed => return error.Corrupt,
            };
        },
        .bzip2 => {
            var list: std.ArrayList(u8) = .empty;
            errdefer list.deinit(gpa);
            const Collect = struct {
                gpa: mem.Allocator,
                list: *std.ArrayList(u8),
                max: u64,
                pub fn write(c: @This(), data: []const u8) bzip2.Error!void {
                    if (data.len > c.max - c.list.items.len) return error.TooLarge;
                    try c.list.appendSlice(c.gpa, data);
                }
                pub fn full(_: @This()) bool {
                    return false;
                }
            };
            try bzip2.decompress(gpa, bytes, Collect{ .gpa = gpa, .list = &list, .max = max });
            return list.toOwnedSlice(gpa);
        },
        .xz => {
            var total: u64 = 0;
            var nothing: lzma.Sink = .{ .out = &.{}, .skip = 0 };
            // First the size, from the index.
            try xz(gpa, bytes, max, &nothing, &total);
            const out = try gpa.alloc(u8, @intCast(total));
            errdefer gpa.free(out);
            var sink: lzma.Sink = .{ .out = out, .skip = 0 };
            try xz(gpa, bytes, max, &sink, null);
            return out;
        },
    }
}

/// A variable-length number of the XZ format.
fn number(data: []const u8, at: *usize) Error!u64 {
    var value: u64 = 0;
    for (0..9) |i| {
        if (at.* >= data.len) return error.Corrupt;
        const b = data[at.*];
        at.* += 1;
        value |= @as(u64, b & 0x7f) << @intCast(7 * i);
        if (b & 0x80 == 0) return value;
    }
    return error.Corrupt;
}

fn crcOk(data: []const u8, stored: []const u8) bool {
    return std.hash.Crc32.hash(data) == mem.readInt(u32, stored[0..4], .little);
}

/// Walks the stream's index and decodes each block into `sink`. With
/// `total_only`, only adds up the sizes.
fn xz(gpa: mem.Allocator, bytes: []const u8, max: u64, sink: *lzma.Sink, total_only: ?*u64) Error!void {
    var end = bytes.len;
    // Streams may be padded with zeros, in fours.
    while (end >= 4 and mem.allEqual(u8, bytes[end - 4 .. end], 0)) end -= 4;
    if (end < 32 or !mem.startsWith(u8, bytes, "\xfd7zXZ\x00") or !mem.eql(u8, bytes[end - 2 .. end], "YZ")) return error.Corrupt;
    const flags = bytes[6..8];
    if (!crcOk(flags, bytes[8..12]) or flags[0] != 0 or flags[1] > 0x0f) return error.Corrupt;
    const footer = bytes[end - 12 .. end];
    if (!crcOk(footer[4..10], footer[0..4]) or !mem.eql(u8, footer[8..10], flags)) return error.Corrupt;
    const index_size = (@as(u64, mem.readInt(u32, footer[4..8], .little)) + 1) * 4;
    if (index_size > end - 24) return error.Corrupt;
    const index = bytes[end - 12 - @as(usize, @intCast(index_size)) .. end - 12];
    if (index[0] != 0 or !crcOk(index[0 .. index.len - 4], index[index.len - 4 ..])) return error.Corrupt;

    const check: u8 = flags[1];
    const check_size: usize = if (check == 0) 0 else @as(usize, 4) << @intCast((check - 1) / 3);
    var at: usize = 1;
    const records = try number(index, &at);
    // Each record takes two bytes at least.
    if (records > index.len / 2) return error.Corrupt;
    var block: usize = 12;
    const blocks_end = end - 12 - index.len;
    var total: u64 = 0;
    for (0..@intCast(records)) |_| {
        const unpadded = try number(index, &at);
        const size = try number(index, &at);
        if (size > max - total) return error.TooLarge;
        total += size;
        if (unpadded > blocks_end - block) return error.Corrupt;
        // The check follows the data's padding, which `unpadded` leaves out.
        const padded = mem.alignForward(usize, @intCast(unpadded), 4);
        if (padded > blocks_end - block) return error.Corrupt;
        const whole = bytes[block..][0..@intCast(unpadded)];
        const after = bytes[block..][0..padded];
        block += padded;
        if (total_only != null) continue;

        if (whole.len < 8 or whole[0] == 0) return error.Corrupt;
        const header_size = (@as(usize, whole[0]) + 1) * 4;
        if (header_size + check_size > whole.len) return error.Corrupt;
        const header = whole[0..header_size];
        if (!crcOk(header[0 .. header_size - 4], header[header_size - 4 ..])) return error.Corrupt;
        const fields = header[0 .. header_size - 4];
        // One filter and no unknown flags.
        if (fields[1] & 0x3f != 0) return error.Unsupported;
        var f: usize = 2;
        if (fields[1] & 0x40 != 0) _ = try number(fields, &f);
        if (fields[1] & 0x80 != 0) _ = try number(fields, &f);
        // LZMA2, with its one byte of properties.
        if (try number(fields, &f) != 0x21) return error.Unsupported;
        if (try number(fields, &f) != 1 or f >= fields.len) return error.Corrupt;
        const data = whole[header_size .. whole.len - check_size];

        const before = sink.pos;
        // `sink` counts on from block to block.
        var part: lzma.Sink = .{ .out = sink.out[@intCast(@min(before, sink.out.len))..], .skip = 0 };
        part.out = part.out[0..@intCast(@min(size, part.out.len))];
        try lzma.decompress2(gpa, fields[f..][0..1], data, size, size, &part);
        sink.pos = before + size;
        // A check can be made only of a block that was kept whole.
        if (part.out.len == size) {
            const stored = after[after.len - check_size ..];
            const right = switch (check) {
                1 => crcOk(part.out, stored),
                4 => std.hash.crc.@"CRC-64/XZ".hash(part.out) == mem.readInt(u64, stored[0..8], .little),
                10 => ok: {
                    var digest: [32]u8 = undefined;
                    std.crypto.hash.sha2.Sha256.hash(part.out, &digest, .{});
                    break :ok mem.eql(u8, &digest, stored);
                },
                else => true,
            };
            if (!right) return error.Corrupt;
        }
        if (sink.out.len != 0 and sink.full()) break;
    }
    if (total_only) |out| out.* = total;
}

const testing = std.testing;

/// The same 3,000 bytes from `gzip -9`, `bzip2 -9`, `xz -9` and `zstd -19`.
const samples = [_][]const u8{
    @embedFile("testdata/words.gz"),
    @embedFile("testdata/words.bz2"),
    @embedFile("testdata/words.xz"),
    @embedFile("testdata/words.zst"),
};

fn unpackAll(gpa: mem.Allocator, bytes: []const u8) Error!void {
    const out = try all(gpa, kind(bytes) orelse return error.Corrupt, bytes, 1 << 20);
    gpa.free(out);
}

test "each compression, whole and in part" {
    const gpa = testing.allocator;
    var expected: [3000]u8 = undefined;
    for (&expected, 0..) |*b, i| b.* = "the quick brown fox "[(i * 7) % 20];
    for (samples) |file| {
        const how = kind(file).?;
        const out = try all(gpa, how, file, 3000);
        defer gpa.free(out);
        try testing.expectEqualStrings(&expected, out);
        var first: [512]u8 = undefined;
        try head(gpa, how, file, &first);
        try testing.expectEqualStrings(expected[0..512], &first);
        try testing.expectError(error.TooLarge, all(gpa, how, file, 2999));
    }
}

test "compressed data, damaged and cut" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(0x1f);
    const random = prng.random();
    var copy: [4096]u8 = undefined;
    for (samples) |file| for (0..2000) |round| {
        @memcpy(copy[0..file.len], file);
        var n = file.len;
        if (round % 5 == 0) n = random.uintAtMost(usize, n) else for (0..random.intRangeAtMost(usize, 1, 4)) |_| {
            copy[random.uintLessThan(usize, n)] ^= random.int(u8);
        }
        unpackAll(gpa, copy[0..n]) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {},
        };
    };
}

test "decompression under allocation failure" {
    for (samples) |file| try testing.checkAllAllocationFailures(testing.allocator, unpackAll, .{file});
}
