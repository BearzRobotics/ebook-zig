// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
const std = @import("std");
const mem = std.mem;
const testing = std.testing;

const ebook = @import("root.zig");
const Publication = ebook.Publication;
const position = ebook.position;

/// A FictionBook with one section, and so one document, per string.
fn book(gpa: mem.Allocator, sections: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, "<FictionBook xmlns=\"http://www.gribuser.ru/xml/fictionbook/2.0\"><description><title-info><book-title>t</book-title></title-info></description><body>");
    for (sections) |s| try out.print(gpa, "<section>{s}</section>", .{s});
    try out.appendSlice(gpa, "</body></FictionBook>");
    return out.toOwnedSlice(gpa);
}

const Opened = struct {
    bytes: []u8,
    p: Publication,

    fn init(sections: []const []const u8) !Opened {
        const bytes = try book(testing.allocator, sections);
        errdefer testing.allocator.free(bytes);
        return .{ .bytes = bytes, .p = try Publication.open(testing.allocator, bytes, .{}, null) };
    }

    fn deinit(o: *Opened) void {
        o.p.deinit();
        testing.allocator.free(o.bytes);
    }

    /// The point `skip` bytes into the first `words` of section `section`,
    /// saved and read back.
    fn point(o: *Opened, section: usize, words: []const u8, skip: usize, lean: position.Lean) !position.Point {
        const gpa = testing.allocator;
        const resource = o.p.sections[section].document.?;
        var doc = try o.p.blocks(gpa, resource, null);
        defer doc.deinit();
        const offset: u32 = @intCast(mem.indexOf(u8, doc.text, words).? + skip);
        var made = try position.capture(gpa, &o.p, resource, &doc, offset, lean);
        defer made.deinit(gpa);
        const saved = try made.encode(gpa);
        defer gpa.free(saved);
        try testing.expect(mem.indexOfAny(u8, saved, " \n\t") == null);
        return position.Point.parse(gpa, saved);
    }

    /// Resolves, and checks the quality and the text that follows (or, for a
    /// `.backward` point, precedes) the place.
    fn expect(o: *Opened, at: position.Point, quality: position.Quality, text: []const u8) !void {
        const gpa = testing.allocator;
        const found = (try position.resolve(gpa, &o.p, at)).?;
        try testing.expectEqual(quality, found.quality);
        var doc = try o.p.blocks(gpa, found.resource, null);
        defer doc.deinit();
        if (at.lean == .forward) {
            try testing.expectStringStartsWith(doc.text[found.offset..], text);
        } else try testing.expectStringEndsWith(doc.text[0..found.offset], text);
        try testing.expectEqual(o.p.section_of[found.resource], found.section);
    }
};

const first = "<p>Alpha begins the story of a very long journey north.</p><p>Nobody expected the weather to turn so quickly.</p>";
const second = "<p>Бета продолжает рассказ о долгом пути на север.</p><p>The same words appear here. The same words appear here.</p>";

test "a point is found again where it was made" {
    var o: Opened = try .init(&.{ first, second });
    defer o.deinit();

    var a = try o.point(0, "weather", 0, .forward);
    defer a.deinit(testing.allocator);
    try o.expect(a, .exact, "weather to turn");

    var end = try o.point(0, "journey", "journey".len, .backward);
    defer end.deinit(testing.allocator);
    try o.expect(end, .exact, "very long journey");

    var cyrillic = try o.point(1, "рассказ", 0, .forward);
    defer cyrillic.deinit(testing.allocator);
    try o.expect(cyrillic, .exact, "рассказ о долгом");

    // Of two alike, the one at the saved place.
    var repeated = try o.point(1, "here. The same", "here. ".len, .forward);
    defer repeated.deinit(testing.allocator);
    try o.expect(repeated, .exact, "The same words appear here.");
}

test "a point survives changes to the text and to the documents" {
    var o: Opened = try .init(&.{ first, second });
    defer o.deinit();
    var a = try o.point(0, "weather", 0, .forward);
    defer a.deinit(testing.allocator);

    // Moved to another document, spaced and hyphenated differently.
    var moved: Opened = try .init(&.{ "<p>A new preface.</p>", second, "<p>Alpha begins the story of a very long journey north.</p>\n<p>Nobody   expected the wea\u{ad}ther\tto turn so quickly.</p>" });
    defer moved.deinit();
    try moved.expect(a, .exact, "wea\u{ad}ther");

    // The words before were changed: what follows still leads there.
    var edited: Opened = try .init(&.{"<p>Everything else is new, but weather to turn so quickly.</p>"});
    defer edited.deinit();
    try edited.expect(a, .partial, "weather to turn");

    // Nothing is left: the same fraction of the way, and on a character.
    var gone: Opened = try .init(&.{"<p>Совсем другой текст без единого общего слова.</p>"});
    defer gone.deinit();
    const found = (try position.resolve(testing.allocator, &gone.p, a)).?;
    try testing.expectEqual(.approximate, found.quality);
    var doc = try gone.p.blocks(testing.allocator, found.resource, null);
    defer doc.deinit();
    try testing.expect(found.offset <= doc.text.len);
    try testing.expect(std.unicode.utf8ValidateSlice(doc.text[found.offset..]));
}

test "a comic position is kept by the page's name" {
    const gpa = testing.allocator;
    const before = try ebook.zip.testArchive(&.{ .{ .name = "02.jpg", .data = "b" }, .{ .name = "03.jpg", .data = "c" } });
    defer gpa.free(before);
    var p = try Publication.open(gpa, before, .{}, null);
    defer p.deinit();
    const resource = p.sections[1].document.?;
    var doc = try p.blocks(gpa, resource, null);
    defer doc.deinit();
    var at = try position.capture(gpa, &p, resource, &doc, 0, .forward);
    defer at.deinit(gpa);
    try testing.expectEqualStrings("03.jpg", at.path);

    // A page was added in front.
    const after = try ebook.zip.testArchive(&.{ .{ .name = "01.jpg", .data = "a" }, .{ .name = "02.jpg", .data = "b" }, .{ .name = "03.jpg", .data = "c" } });
    defer gpa.free(after);
    var longer = try Publication.open(gpa, after, .{}, null);
    defer longer.deinit();
    const found = (try position.resolve(gpa, &longer, at)).?;
    try testing.expectEqual(.exact, found.quality);
    try testing.expectEqual(2, found.section.?);
}

test "saved positions that are damaged" {
    const gpa = testing.allocator;
    for ([_][]const u8{ "", "ebz2;r=1;o=1;n=1", "ebz1", "ebz1;r=x;o=1;n=1", "ebz1;r=1;o=1", "ebz1;r=1;o=1;n=1;a=%", "ebz1;r=1;o=1;n=1;a=%zz", "ebz1;r=1;o=1;n=1;a=%FF" }) |bad| {
        try testing.expectError(error.InvalidPosition, position.Point.parse(gpa, bad));
    }
    // Unknown fields are ignored, and numbers that make no sense are survived.
    var odd = try position.Point.parse(gpa, "ebz1;r=4000000000;o=4000000000;n=0;z=later;nonsense;p=%00");
    defer odd.deinit(gpa);
    var o: Opened = try .init(&.{first});
    defer o.deinit();
    try testing.expectEqual(.approximate, (try position.resolve(gpa, &o.p, odd)).?.quality);

    // Random changes parse or fail cleanly, and what parses resolves.
    var good = try o.point(0, "weather", 0, .forward);
    defer good.deinit(gpa);
    const saved = try good.encode(gpa);
    defer gpa.free(saved);
    var random: std.Random.DefaultPrng = .init(1);
    const r = random.random();
    for (0..2000) |_| {
        const copy = try gpa.dupe(u8, saved);
        defer gpa.free(copy);
        for (0..r.intRangeAtMost(usize, 1, 4)) |_| copy[r.uintLessThan(usize, copy.len)] = r.int(u8);
        var at = position.Point.parse(gpa, copy) catch continue;
        defer at.deinit(gpa);
        const found = (try position.resolve(gpa, &o.p, at)).?;
        var doc = try o.p.blocks(gpa, found.resource, null);
        defer doc.deinit();
        try testing.expect(found.offset <= doc.text.len);
    }
}

test "positions under allocation failure" {
    var o: Opened = try .init(&.{ first, second });
    defer o.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: mem.Allocator, p: *Publication) !void {
            const resource = p.sections[1].document.?;
            var doc = try p.blocks(gpa, resource, null);
            defer doc.deinit();
            var made = try position.capture(gpa, p, resource, &doc, 10, .forward);
            defer made.deinit(gpa);
            const saved = try made.encode(gpa);
            defer gpa.free(saved);
            var at = try position.Point.parse(gpa, saved);
            defer at.deinit(gpa);
            _ = try position.resolve(gpa, p, at);
        }
    }.run, .{&o.p});
}

test "a quote goes to another copy and comes back to the same words" {
    const gpa = testing.allocator;
    var a: Opened = try .init(&.{ "<p>Nothing here.</p>", "<p>It was the best of times, it was the worst of times, it was the age of wisdom.</p>" });
    defer a.deinit();
    const resource = a.p.sections[1].document.?;
    var doc = try a.p.blocks(gpa, resource, null);
    defer doc.deinit();
    const start: u32 = @intCast(mem.indexOf(u8, doc.text, "the worst").?);
    const length: u32 = "the worst of times".len;
    var q = try position.quote(gpa, &doc, start, start + length);
    defer q.deinit(gpa);
    try testing.expectEqualStrings("the worst of times", q.exact);
    try testing.expect(mem.endsWith(u8, q.prefix, "it was "));

    const found = (try position.fromQuote(gpa, &a.p, "", q)).?;
    try testing.expectEqual(resource, found.start.resource);
    try testing.expectEqualStrings("the worst of times", doc.text[found.start.offset..found.end.offset]);

    // Another reader's spacing, and no context at all.
    const loose = (try position.fromQuote(gpa, &a.p, "no such path", .{ .prefix = "", .exact = "age  of\nwisdom", .suffix = "" })).?;
    try testing.expectEqualStrings("age of wisdom", doc.text[loose.start.offset..loose.end.offset]);

    try testing.expect(try position.fromQuote(gpa, &a.p, "", .{ .prefix = "", .exact = "the age of reason", .suffix = "" }) == null);
    try testing.expect(try position.fromQuote(gpa, &a.p, "", .{ .prefix = "", .exact = " ", .suffix = "" }) == null);
    try testing.expectError(error.InvalidPosition, position.fromQuote(gpa, &a.p, "", .{ .prefix = "", .exact = "\xff", .suffix = "" }));
}

fn quoted(gpa: mem.Allocator, p: *Publication) !void {
    var doc = try p.blocks(gpa, p.sections[0].document.?, null);
    defer doc.deinit();
    var q = try position.quote(gpa, &doc, 2, 9);
    defer q.deinit(gpa);
    _ = try position.fromQuote(gpa, p, "", q) orelse return error.TestExpectedResult;
}

test "quotes survive allocation failure" {
    var a: Opened = try .init(&.{"<p>Some words to quote from, and some more after them.</p>"});
    defer a.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, quoted, .{&a.p});
}
