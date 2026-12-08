// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Time and peak memory of opening, reading and validating publications.
//!
//!   ebookbench FILE...
//!
//! One line per file, tab separated: size, then milliseconds and peak bytes
//! for `open`, for reading every resource once, and for `validate`. The file's
//! own bytes are not counted, and no name is printed. Each step runs once.

const std = @import("std");
const mem = std.mem;
const ebook = @import("ebook");

/// Counts what is live through it.
const Counting = struct {
    child: mem.Allocator,
    live: usize = 0,
    peak: usize = 0,

    fn allocator(c: *Counting) mem.Allocator {
        return .{ .ptr = c, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn change(c: *Counting, old: usize, new: usize) void {
        c.live = c.live - old + new;
        c.peak = @max(c.peak, c.live);
    }
    fn alloc(ctx: *anyopaque, len: usize, alignment: mem.Alignment, ra: usize) ?[*]u8 {
        const c: *Counting = @ptrCast(@alignCast(ctx));
        const p = c.child.rawAlloc(len, alignment, ra) orelse return null;
        c.change(0, len);
        return p;
    }
    fn resize(ctx: *anyopaque, memory: []u8, alignment: mem.Alignment, new_len: usize, ra: usize) bool {
        const c: *Counting = @ptrCast(@alignCast(ctx));
        if (!c.child.rawResize(memory, alignment, new_len, ra)) return false;
        c.change(memory.len, new_len);
        return true;
    }
    fn remap(ctx: *anyopaque, memory: []u8, alignment: mem.Alignment, new_len: usize, ra: usize) ?[*]u8 {
        const c: *Counting = @ptrCast(@alignCast(ctx));
        const p = c.child.rawRemap(memory, alignment, new_len, ra) orelse return null;
        c.change(memory.len, new_len);
        return p;
    }
    fn free(ctx: *anyopaque, memory: []u8, alignment: mem.Alignment, ra: usize) void {
        const c: *Counting = @ptrCast(@alignCast(ctx));
        c.child.rawFree(memory, alignment, ra);
        c.live -= memory.len;
    }
};

fn micros(io: std.Io, since: std.Io.Timestamp) i64 {
    return since.durationTo(std.Io.Timestamp.now(io, .awake)).toMicroseconds();
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const base = std.heap.smp_allocator;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const w = &stdout.interface;
    const limits: ebook.Limits = .{};

    for (args[1..]) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, base, .limited(limits.max_archive_bytes)) catch continue;
        defer base.free(bytes);

        var opening: Counting = .{ .child = base };
        var start = std.Io.Timestamp.now(io, .awake);
        var book = ebook.Publication.open(opening.allocator(), bytes, limits, null) catch continue;
        const open_us = micros(io, start);
        const open_peak = opening.peak;

        opening.peak = opening.live;
        start = std.Io.Timestamp.now(io, .awake);
        for (0..book.resources.len) |i| {
            const data = book.read(opening.allocator(), @intCast(i), null) catch continue;
            opening.allocator().free(data);
        }
        const read_us = micros(io, start);
        const read_peak = opening.peak;
        book.deinit();

        var checking: Counting = .{ .child = base };
        start = std.Io.Timestamp.now(io, .awake);
        var report = try ebook.validate.validate(checking.allocator(), bytes, limits);
        const check_us = micros(io, start);
        report.deinit();

        try w.print("{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\n", .{ bytes.len, open_us, open_peak, read_us, read_peak, check_us, checking.peak });
    }
    try w.flush();
}
