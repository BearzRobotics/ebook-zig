// SPDX-License-Identifier: GPL-2.0-or-later
//! SMIL 1.0 as used by DAISY 2.02: the synchronization files that tie text
//! elements to audio clips, and the master SMIL.
//!
//! References:
//! - DAISY Format 2.02 Specification (DAISY Consortium, 2001), §4 "SMIL" and
//!   the "SMIL 1.0 DTD" it uses (W3C Recommendation, SMIL 1.0, 1998).
//! - SMIL 1.0 §3.5-3.6 for clock values ("npt=12.5s", "0:01:02.5").
//!
//! The result is flattened: every `par` of the body in document order, with its
//! text reference and the audio clips inside it. That is what playback and
//! text/audio synchronization need. Nested timing semantics (`endsync`,
//! `dur`, repeat, switch) are **not** interpreted; they are kept as written
//! where useful, and elements outside this model are counted in
//! `ignored_elements` instead of being dropped silently.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("../../diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("../../limits.zig").Limits;
const xmldoc = @import("../../xmldoc.zig");

pub const Meta = struct {
    name: []const u8,
    content: []const u8,
};

/// An `audio` element. Times are microseconds from the start of `src`.
pub const Clip = struct {
    id: []const u8,
    src: []const u8,
    /// Null when absent or not a clock value this parser reads.
    begin_us: ?u64,
    end_us: ?u64,

    /// Length of the clip, if both ends are known and ordered.
    pub fn durationUs(c: Clip) ?u64 {
        const b = c.begin_us orelse return null;
        const e = c.end_us orelse return null;
        return if (e >= b) e - b else null;
    }
};

pub const Par = struct {
    id: []const u8,
    class: []const u8,
    /// `system-required` as written, e.g. `pagenumber-on` (the page-number
    /// toggle of DAISY 2.02); "" if absent.
    system_required: []const u8,
    /// `text@src` ("ncc.html#id"); "" if the par has no text.
    text_src: []const u8,
    text_id: []const u8,
    clips: []const Clip,
};

/// A `ref` of a master SMIL: one per SMIL file of the book, in reading order.
pub const Ref = struct {
    id: []const u8,
    title: []const u8,
    src: []const u8,
};

pub const Smil = struct {
    arena: std.heap.ArenaAllocator,
    meta: []const Meta,
    /// `dur` of the body's first `seq`, when it is a clock value.
    duration_us: ?u64,
    pars: []const Par,
    refs: []const Ref,
    ignored_elements: u32,

    pub fn deinit(s: *Smil) void {
        s.arena.deinit();
        s.* = undefined;
    }

    pub fn metaValue(s: *const Smil, name: []const u8) ?[]const u8 {
        for (s.meta) |m| if (mem.eql(u8, m.name, name)) return m.content;
        return null;
    }

    /// Sum of the lengths of all clips with known length.
    pub fn audioDurationUs(s: *const Smil) u64 {
        var total: u64 = 0;
        for (s.pars) |p| for (p.clips) |c| {
            total +|= c.durationUs() orelse 0;
        };
        return total;
    }
};

pub fn parse(gpa: mem.Allocator, bytes: []const u8, path: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Smil {
    var doc = try xmldoc.parse(gpa, bytes, path, limits, diag);
    defer doc.deinit();
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    const root = doc.root;
    // SMIL 1.0 has no namespace.
    if (root.name.uri.len != 0 or !mem.eql(u8, root.name.local, "smil")) {
        Diagnostic.report(diag, .daisy_smil_invalid, path, null);
        Diagnostic.locate(diag, 0, 0, "root element is not smil");
        return error.InvalidPublication;
    }
    var meta: std.ArrayList(Meta) = .empty;
    var pars: std.ArrayList(Par) = .empty;
    var refs: std.ArrayList(Ref) = .empty;
    var ignored: u32 = 0;
    var duration: ?u64 = null;

    if (root.child("head")) |head| {
        var it = head.elements();
        while (it.next()) |el| {
            if (mem.eql(u8, el.name.local, "meta")) {
                try meta.append(a, .{ .name = try a.dupe(u8, el.attr("name") orelse ""), .content = try a.dupe(u8, el.attr("content") orelse "") });
            } else if (!mem.eql(u8, el.name.local, "layout")) ignored += 1;
        }
    }
    if (root.child("body")) |body| {
        if (body.child("seq")) |seq| {
            if (seq.attr("dur")) |d| duration = parseClock(d);
        }
        try walk(a, body, &pars, &refs, &ignored);
    }
    return .{
        .arena = arena,
        .meta = meta.items,
        .duration_us = duration,
        .pars = pars.items,
        .refs = refs.items,
        .ignored_elements = ignored,
    };
}

fn walk(a: mem.Allocator, el: *const xmldoc.Element, pars: *std.ArrayList(Par), refs: *std.ArrayList(Ref), ignored: *u32) mem.Allocator.Error!void {
    var it = el.elements();
    while (it.next()) |child| {
        const n = child.name.local;
        if (mem.eql(u8, n, "seq")) {
            try walk(a, child, pars, refs, ignored);
        } else if (mem.eql(u8, n, "par")) {
            var clips: std.ArrayList(Clip) = .empty;
            var par: Par = .{
                .id = try a.dupe(u8, child.attr("id") orelse ""),
                .class = try a.dupe(u8, child.attr("class") orelse ""),
                .system_required = try a.dupe(u8, child.attr("system-required") orelse ""),
                .text_src = "",
                .text_id = "",
                .clips = &.{},
            };
            try readPar(a, child, &par, &clips, ignored);
            par.clips = clips.items;
            try pars.append(a, par);
        } else if (mem.eql(u8, n, "ref")) {
            try refs.append(a, .{
                .id = try a.dupe(u8, child.attr("id") orelse ""),
                .title = try a.dupe(u8, child.attr("title") orelse ""),
                .src = try a.dupe(u8, child.attr("src") orelse ""),
            });
        } else ignored.* += 1;
    }
}

fn readPar(a: mem.Allocator, el: *const xmldoc.Element, par: *Par, clips: *std.ArrayList(Clip), ignored: *u32) mem.Allocator.Error!void {
    var it = el.elements();
    while (it.next()) |child| {
        const n = child.name.local;
        if (mem.eql(u8, n, "text")) {
            if (par.text_src.len == 0) {
                par.text_src = try a.dupe(u8, child.attr("src") orelse "");
                par.text_id = try a.dupe(u8, child.attr("id") orelse "");
            } else ignored.* += 1;
        } else if (mem.eql(u8, n, "audio")) {
            try clips.append(a, .{
                .id = try a.dupe(u8, child.attr("id") orelse ""),
                .src = try a.dupe(u8, child.attr("src") orelse ""),
                .begin_us = if (child.attr("clip-begin")) |v| parseClock(v) else null,
                .end_us = if (child.attr("clip-end")) |v| parseClock(v) else null,
            });
        } else if (mem.eql(u8, n, "seq")) {
            try readPar(a, child, par, clips, ignored);
        } else ignored.* += 1;
    }
}

/// Parses a SMIL 1.0 clock value to microseconds: `npt=` prefix optional;
/// `h:mm:ss(.f)`, `mm:ss(.f)`, or a time count (`12.5s`, `250ms`, `1.5min`,
/// `2h`, bare number = seconds). Null if it is none of these or overflows.
pub fn parseClock(text: []const u8) ?u64 {
    var s = mem.trim(u8, text, " \t\r\n");
    if (mem.startsWith(u8, s, "npt=")) s = s[4..];
    if (s.len == 0) return null;

    if (mem.indexOfScalar(u8, s, ':') != null) {
        var parts = mem.splitScalar(u8, s, ':');
        var fields: [3][]const u8 = undefined;
        var n: usize = 0;
        while (parts.next()) |p| {
            if (n == 3) return null;
            fields[n] = p;
            n += 1;
        }
        if (n < 2) return null;
        var total: u64 = 0;
        for (fields[0 .. n - 1]) |f| {
            const v = std.fmt.parseInt(u64, f, 10) catch return null;
            total = std.math.add(u64, std.math.mul(u64, total, 60) catch return null, v) catch return null;
        }
        const secs = parseDecimalUs(fields[n - 1]) orelse return null;
        // `total` counts the whole minutes (hours already folded in).
        const whole = std.math.mul(u64, total, 60_000_000) catch return null;
        return std.math.add(u64, whole, secs) catch null;
    }
    const units = [_]struct { []const u8, u64 }{ .{ "ms", 1_000 }, .{ "min", 60_000_000 }, .{ "h", 3_600_000_000 }, .{ "s", 1_000_000 } };
    for (units) |u| if (mem.endsWith(u8, s, u[0])) {
        const v = parseDecimalUs(s[0 .. s.len - u[0].len]) orelse return null; // value in millionths of the unit
        const scaled = std.math.mul(u128, v, u[1]) catch return null;
        const out = scaled / 1_000_000;
        return std.math.cast(u64, out);
    };
    return parseDecimalUs(s);
}

/// "12.345678" -> 12_345_678 (millionths); extra fraction digits are cut.
fn parseDecimalUs(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    const dot = mem.indexOfScalar(u8, text, '.');
    const whole_text = text[0 .. dot orelse text.len];
    const frac_text = if (dot) |d| text[d + 1 ..] else "";
    if (whole_text.len == 0 and frac_text.len == 0) return null;
    const whole = if (whole_text.len == 0) 0 else std.fmt.parseInt(u64, whole_text, 10) catch return null;
    var frac: u64 = 0;
    var digits: usize = 0;
    for (frac_text) |c| {
        if (c < '0' or c > '9') return null;
        if (digits < 6) {
            frac = frac * 10 + (c - '0');
            digits += 1;
        }
    }
    while (digits < 6) : (digits += 1) frac *= 10;
    return std.math.add(u64, std.math.mul(u64, whole, 1_000_000) catch return null, frac) catch null;
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "clock values" {
    const cases = [_]struct { []const u8, ?u64 }{
        .{ "npt=0.000s", 0 },
        .{ "npt=0.888s", 888_000 },
        .{ "npt=12s", 12_000_000 },
        .{ "12.5s", 12_500_000 },
        .{ "250ms", 250_000 },
        .{ "1.5min", 90_000_000 },
        .{ "2h", 7_200_000_000 },
        .{ "7", 7_000_000 },
        .{ "0:01:02.5", 62_500_000 },
        .{ "npt=1:02:03", 3_723_000_000 },
        .{ "02:30", 150_000_000 },
        .{ "1.1234567s", 1_123_456 }, // extra digits cut
        .{ ".5s", 500_000 },
        .{ "", null },
        .{ "npt=", null },
        .{ "abc", null },
        .{ "1:2:3:4", null },
        .{ "1:xx", null },
        .{ "-1s", null },
        .{ "1.2.3s", null },
        .{ "99999999999999999999s", null },
        .{ "18446744073710s", null },
    };
    for (cases) |c| try testing.expectEqual(c[1], parseClock(c[0]));
}

const sample =
    \\<?xml version="1.0" encoding="utf-8"?>
    \\<!DOCTYPE smil PUBLIC "-//W3C//DTD SMIL 1.0//EN" "SMIL10.dtd">
    \\<smil>
    \\ <head><meta name="dc:title" content="T"/><meta name="ncc:timeInThisSmil" content="00:00:25.130"/><layout><region id="r"/></layout></head>
    \\ <body><seq dur="25.130s">
    \\  <par endsync="last" id="p1"><text src="ncc.html#h1" id="t1"/>
    \\    <seq><audio src="a.mp3" clip-begin="npt=0.000s" clip-end="npt=0.888s" id="a1"/><audio src="a.mp3" clip-begin="npt=0.888s" clip-end="npt=2.5s" id="a2"/></seq></par>
    \\  <par id="p2" system-required="pagenumber-on" class="page"><text src="ncc.html#pg" id="t2"/><audio src="a.mp3" clip-begin="bogus" clip-end="npt=3s" id="a3"/></par>
    \\  <par id="p3"><img src="x.png"/></par>
    \\  <audio src="stray.mp3"/>
    \\ </seq></body>
    \\</smil>
;

test "content SMIL" {
    var s = try parse(testing.allocator, sample, "book/x.smil", .{}, null);
    defer s.deinit();
    try testing.expectEqualStrings("T", s.metaValue("dc:title").?);
    try testing.expectEqual(@as(?u64, 25_130_000), s.duration_us);
    try testing.expectEqual(@as(usize, 3), s.pars.len);
    try testing.expectEqualStrings("ncc.html#h1", s.pars[0].text_src);
    try testing.expectEqual(@as(usize, 2), s.pars[0].clips.len);
    try testing.expectEqual(@as(?u64, 1_612_000), s.pars[0].clips[1].durationUs());
    try testing.expectEqualStrings("pagenumber-on", s.pars[1].system_required);
    try testing.expectEqual(@as(?u64, null), s.pars[1].clips[0].begin_us);
    try testing.expectEqual(@as(?u64, null), s.pars[1].clips[0].durationUs());
    try testing.expectEqual(@as(usize, 0), s.pars[2].clips.len);
    try testing.expectEqual(@as(u32, 2), s.ignored_elements); // img in par, stray audio under seq
    try testing.expectEqual(@as(u64, 888_000 + 1_612_000), s.audioDurationUs());
}

test "master SMIL refs" {
    var s = try parse(testing.allocator, "<smil><head/><body><ref title='A' src='a.smil#x' id='r1'/><ref src='b.smil'/></body></smil>", "master.smil", .{}, null);
    defer s.deinit();
    try testing.expectEqual(@as(usize, 2), s.refs.len);
    try testing.expectEqualStrings("a.smil#x", s.refs[0].src);
    try testing.expectEqualStrings("", s.refs[1].title);
}

test "invalid" {
    var d: Diagnostic = .{};
    try testing.expectError(error.InvalidPublication, parse(testing.allocator, "<html/>", "x.smil", .{}, &d));
    try testing.expectEqual(diagnostics.Code.daisy_smil_invalid, d.code.?);
    try testing.expectError(error.InvalidPublication, parse(testing.allocator, "<smil xmlns='urn:x'/>", "x.smil", .{}, &d));
    try testing.expectError(error.MalformedDocument, parse(testing.allocator, "<smil>", "x.smil", .{}, &d));
    var s = try parse(testing.allocator, "<smil/>", "x.smil", .{}, null);
    s.deinit();
}

test "out of memory is clean" {
    var i: usize = 0;
    while (true) : (i += 1) {
        var fa = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = i });
        if (parse(fa.allocator(), sample, "x.smil", .{}, null)) |ok| {
            var s = ok;
            s.deinit();
            break;
        } else |err| try testing.expectEqual(error.OutOfMemory, err);
    }
}
