// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Mutation fuzzer: damages real publications and runs everything on them.
//!
//!   ebookfuzz SEED ROUNDS CRASH-FILE FILE...
//!
//! The input being tried is in CRASH-FILE, so after a crash it is there. Saving
//! it is most of the time spent: give `-` to skip that, and after a crash run
//! the same SEED again with a file. Build
//! with -Doptimize=ReleaseSafe so that out-of-bounds access and overflow stop
//! the program. Memory is checked for leaks after every input.
//!
//! Half of the rounds on a ZIP publication damage one file inside it and pack
//! it again, so the damage reaches the XML, SMIL and CSS parsers.

const std = @import("std");
const mem = std.mem;
const ebook = @import("ebook");

const limits: ebook.Limits = .{
    .max_archive_bytes = 64 << 20,
    .max_entry_bytes = 16 << 20,
    .max_inflated_bytes = 128 << 20,
    .max_xml_bytes = 8 << 20,
};

const Seed = struct {
    bytes: []const u8,
    /// Entries of a ZIP publication, uncompressed.
    files: []const File = &.{},
};
const File = struct { name: []const u8, data: []const u8 };

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 5) {
        std.debug.print("usage: ebookfuzz SEED ROUNDS CRASH-FILE FILE...\n", .{});
        return 2;
    }
    var prng = std.Random.DefaultPrng.init(try std.fmt.parseInt(u64, args[1], 10));
    const random = prng.random();
    const rounds = try std.fmt.parseInt(usize, args[2], 10);

    var seeds: std.ArrayList(Seed) = .empty;
    for (args[4..]) |path| {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(64 << 20));
        try seeds.append(a, .{ .bytes = bytes, .files = unpack(a, bytes) catch &.{} });
    }

    var slowest: i64 = 0;
    for (0..rounds) |round| {
        var debug: std.heap.DebugAllocator(.{}) = .init;
        const gpa = debug.allocator();
        const seed = seeds.items[random.uintLessThan(usize, seeds.items.len)];
        const input = if (seed.files.len != 0 and random.boolean())
            try repack(gpa, random, seed.files)
        else
            try damage(gpa, random, seed.bytes);
        if (!mem.eql(u8, args[3], "-")) try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = args[3], .data = input });

        const start = std.Io.Timestamp.now(io, .awake);
        exercise(gpa, input) catch |err| if (err == error.OutOfMemory) return err;
        const took = start.durationTo(std.Io.Timestamp.now(io, .awake)).toMilliseconds();
        if (took > slowest) {
            slowest = took;
            std.debug.print("round {d}: slowest so far, {d} ms, {d} bytes\n", .{ round, took, input.len });
        }
        if (round % 5000 == 4999) std.debug.print("{d} rounds done\n", .{round + 1});
        gpa.free(input);
        if (debug.deinit() == .leak) {
            std.debug.print("round {d}: leak\n", .{round});
            return 1;
        }
    }
    std.debug.print("{d} rounds, slowest {d} ms\n", .{ rounds, slowest });
    return 0;
}

/// Everything a reading application might do.
fn exercise(gpa: mem.Allocator, input: []const u8) !void {
    var report = try ebook.validate.validate(gpa, input, limits);
    report.deinit();

    var p = try ebook.Publication.open(gpa, input, limits, null);
    defer p.deinit();
    for (0..@min(p.resources.len, 200)) |i| {
        const data = p.read(gpa, @intCast(i), null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        gpa.free(data);
    }
    for (p.sections[0..@min(p.sections.len, 20)]) |section| {
        var b = p.blocks(gpa, section.document orelse continue, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        defer b.deinit();
        // Ranges stay inside the text and in order.
        var at: u32 = 0;
        for (b.blocks) |block| {
            if (block.start < at or block.end < block.start or block.end > b.text.len) @panic("block range");
            at = block.end;
            var from = block.start;
            for (block.runs) |r| {
                if (r.start != from or r.end < r.start or r.end > block.end) @panic("run range");
                from = r.end;
            }
        }
        for (b.blocks) |block| for (block.cells) |cell| {
            if (cell.start < block.start or cell.end < cell.start or cell.end > block.end) @panic("cell range");
        };
        for (b.notes) |note| if (note.first > note.end or note.end > b.blocks.len) @panic("note range");
        for (b.anchors) |anchor| if (anchor.offset > b.text.len) @panic("anchor");
        if (!std.unicode.utf8ValidateSlice(b.text)) @panic("not UTF-8");
    }
    var timeline = try ebook.playback.Timeline.build(gpa, &p, null);
    defer timeline.deinit();
    var player = ebook.playback.Player.init(&timeline);
    player.play();
    _ = player.seek(timeline.duration_us / 2);
    for (0..50) |i| {
        _ = player.update(i * 700_000);
        _ = if (i % 7 == 0) player.escape() else if (i % 3 == 0) player.previous() else player.next();
        _ = player.positionUs();
    }
}

fn damage(gpa: mem.Allocator, random: std.Random, original: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, original);
    const words = [_][]const u8{
        "\x00\x00\x00\x00", "\xff\xff\xff\xff",                                 "\x7f\xff\xff\xff",     "\x80\x00",     "<",                           ">",
        "\"",               "'",                                                "</p>",                 "<a href='#'>", "#",                           "%",
        "..",               "/",                                                "{",                    "(",            "url(",                        "@import ",
        "&#x10FFFF;",       "id=\"a\"",                                         "idref=\"a\"",          "fallback=\"",  "npt=9999999",                 "99999999999999999999",
        "<img src='x'/>",   "<br/>",                                            "<pre>",                "<hr/>",        " ~ + > ",                     ":first-child",
        "display:none;",    "margin:9e99em;",                                   "<td colspan='99999'>", "</tr>",        " role='doc-footnote'",        " hidden=''",
        "<td><hr/>",        "<svg xmlns='http://www.w3.org/2000/svg'><image/>", "font:1px/",            "<table><tr>",  "<ol start='4294967295'><li>",
    };
    for (0..random.intRangeAtMost(u8, 1, 8)) |_| {
        const len = out.items.len;
        if (len == 0) break;
        // Headers and directories are at either end.
        const at = switch (random.uintLessThan(u8, 4)) {
            0 => random.uintLessThan(usize, @min(len, 512)),
            1 => len - 1 - random.uintLessThan(usize, @min(len, 512)),
            else => random.uintLessThan(usize, len),
        };
        switch (random.uintLessThan(u8, 6)) {
            0 => out.items[at] ^= @as(u8, 1) << random.int(u3),
            1 => out.items[at] = random.int(u8),
            2 => {
                const word = words[random.uintLessThan(usize, words.len)];
                const n = @min(word.len, len - at);
                @memcpy(out.items[at..][0..n], word[0..n]);
            },
            3 => try out.insertSlice(gpa, at, words[random.uintLessThan(usize, words.len)]),
            4 => out.replaceRangeAssumeCapacity(at, @min(len - at, random.uintLessThan(usize, 200)), ""),
            // Repeat a stretch many times: nesting and long lists.
            else => {
                var piece: [64]u8 = undefined;
                const n = @min(len - at, random.intRangeAtMost(usize, 1, piece.len));
                @memcpy(piece[0..n], out.items[at..][0..n]);
                for (0..random.uintLessThan(usize, 400)) |_| try out.insertSlice(gpa, at, piece[0..n]);
            },
        }
    }
    if (random.uintLessThan(u8, 16) == 0) out.shrinkRetainingCapacity(random.uintAtMost(usize, out.items.len));
    return out.toOwnedSlice(gpa);
}

fn unpack(a: mem.Allocator, bytes: []const u8) ![]const File {
    var archive = try ebook.zip.Archive.open(a, bytes, limits, null);
    defer archive.deinit();
    var files: std.ArrayList(File) = .empty;
    for (archive.entries) |*e| {
        if (e.isDirectory()) continue;
        var data: []const u8 = try archive.read(a, e, null);
        // The contents of audio, video and pictures do not matter.
        for ([_][]const u8{ ".mp3", ".mp4", ".wav", ".jpg", ".jpeg", ".png", ".otf", ".ttf", ".woff" }) |ext| {
            if (std.ascii.endsWithIgnoreCase(e.name, ext)) data = data[0..@min(data.len, 64)];
        }
        try files.append(a, .{ .name = e.name, .data = data });
    }
    return files.items;
}

/// A stored ZIP of `files` with one of the text files damaged.
fn repack(gpa: mem.Allocator, random: std.Random, files: []const File) ![]u8 {
    var victim = random.uintLessThan(usize, files.len);
    // Prefer the documents that steer the rest.
    for (0..4) |_| {
        const name = files[victim].name;
        if (mem.endsWith(u8, name, "ml") or mem.endsWith(u8, name, "opf") or mem.endsWith(u8, name, "ncx") or
            mem.endsWith(u8, name, "smil") or mem.endsWith(u8, name, "css")) break;
        victim = random.uintLessThan(usize, files.len);
    }
    const damaged = try damage(gpa, random, files[victim].data);
    defer gpa.free(damaged);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var central: std.ArrayList(u8) = .empty;
    defer central.deinit(gpa);
    for (files, 0..) |f, i| {
        const data = if (i == victim) damaged else f.data;
        const crc = std.hash.Crc32.hash(data);
        const offset: u32 = @intCast(out.items.len);
        const size: u32 = @intCast(data.len);
        const name_len: u16 = @intCast(f.name.len);
        try put(gpa, &out, u32, 0x04034b50);
        for ([_]u16{ 20, 0x800, 0, 0, 0x21 }) |v| try put(gpa, &out, u16, v);
        for ([_]u32{ crc, size, size }) |v| try put(gpa, &out, u32, v);
        for ([_]u16{ name_len, 0 }) |v| try put(gpa, &out, u16, v);
        try out.appendSlice(gpa, f.name);
        try out.appendSlice(gpa, data);

        try put(gpa, &central, u32, 0x02014b50);
        for ([_]u16{ 20, 20, 0x800, 0, 0, 0x21 }) |v| try put(gpa, &central, u16, v);
        for ([_]u32{ crc, size, size }) |v| try put(gpa, &central, u32, v);
        for ([_]u16{ name_len, 0, 0, 0, 0 }) |v| try put(gpa, &central, u16, v);
        for ([_]u32{ 0, offset }) |v| try put(gpa, &central, u32, v);
        try central.appendSlice(gpa, f.name);
    }
    const at: u32 = @intCast(out.items.len);
    try out.appendSlice(gpa, central.items);
    const count: u16 = @intCast(files.len);
    try put(gpa, &out, u32, 0x06054b50);
    for ([_]u16{ 0, 0, count, count }) |v| try put(gpa, &out, u16, v);
    for ([_]u32{ @intCast(central.items.len), at }) |v| try put(gpa, &out, u32, v);
    try put(gpa, &out, u16, 0);
    return out.toOwnedSlice(gpa);
}

fn put(gpa: mem.Allocator, out: *std.ArrayList(u8), comptime T: type, value: T) !void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    mem.writeInt(T, &bytes, value, .little);
    try out.appendSlice(gpa, &bytes);
}
