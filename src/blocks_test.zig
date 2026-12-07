// SPDX-License-Identifier: GPL-2.0-or-later
const std = @import("std");
const testing = std.testing;

const Publication = @import("publication.zig").Publication;
const blocks = @import("blocks.zig");
const zip = @import("zip.zig");
const daisy3 = @import("formats/daisy/daisy3.zig");
const kf8 = @import("formats/mobi/kf8.zig");

const container = "<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles><rootfile full-path='p.opf' media-type='application/oebps-package+xml'/></rootfiles></container>";
const package = "<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><metadata/><manifest>" ++
    "<item id='a' href='a.xhtml' media-type='application/xhtml+xml'/><item id='s' href='s.css' media-type='text/css'/>" ++
    "<item id='t' href='t.css' media-type='text/css'/><item id='i' href='i.png' media-type='image/png'/></manifest>" ++
    "<spine><itemref idref='a'/></spine></package>";

fn bookOf(head: []const u8, body: []const u8, sheet: []const u8) ![]u8 {
    var doc: std.ArrayList(u8) = .empty;
    defer doc.deinit(testing.allocator);
    try doc.print(testing.allocator, "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>T</title>{s}</head><body>{s}</body></html>", .{ head, body });
    return zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = container },
        .{ .name = "p.opf", .data = package },
        .{ .name = "a.xhtml", .data = doc.items },
        .{ .name = "s.css", .data = sheet },
        .{ .name = "t.css", .data = "p { text-indent: 2em } @import 'gone.css';" },
        .{ .name = "i.png", .data = "x" },
    });
}

fn blocksOf(head: []const u8, body: []const u8, sheet: []const u8) !blocks.Blocks {
    const file = try bookOf(head, body, sheet);
    defer testing.allocator.free(file);
    var p = try Publication.open(testing.allocator, file, .{}, null);
    defer p.deinit();
    return p.blocks(testing.allocator, 0, null);
}

fn textOf(b: *const blocks.Blocks, i: usize) []const u8 {
    return b.text[b.blocks[i].start..b.blocks[i].end];
}

test "structure, runs, links, anchors and images" {
    var b = try blocksOf("",
        \\<h2 id="top">A  <em>title</em></h2>
        \\<p>One <b>bold <a href="#top">link</a></b> and <a href="https://e.org/x">web</a>.<br/>Next</p>
        \\<ol start="3"><li>three</li><li><p>four</p><p>more</p></li></ol>
        \\<blockquote><p id="q">quoted<img src="i.png" alt="pic" width="10"/>after</p></blockquote>
        \\<hr/><pre> a
        \\  b</pre><table><tr><td>x</td><td><p>y</p></td></tr></table><p id="end"> </p>
    , "");
    defer b.deinit();
    const want = [_]struct { blocks.Kind, []const u8 }{
        .{ .heading, "A title" }, .{ .paragraph, "One bold link and web.\nNext" },
        .{ .list_item, "three" }, .{ .list_item, "four" },
        .{ .paragraph, "more" },  .{ .paragraph, "quoted" },
        .{ .image, "pic" },       .{ .paragraph, "after" },
        .{ .rule, "" },           .{ .pre, " a\n  b" },
        .{ .table_row, "x\ty" },
    };
    try testing.expectEqual(want.len, b.blocks.len);
    for (want, b.blocks, 0..) |w, got, i| {
        try testing.expectEqual(w[0], got.kind);
        try testing.expectEqualStrings(w[1], textOf(&b, i));
        // Runs cover the block.
        if (got.runs.len != 0 and got.kind != .image) {
            try testing.expectEqual(got.start, got.runs[0].start);
            try testing.expectEqual(got.end, got.runs[got.runs.len - 1].end);
            for (got.runs[1..], got.runs[0 .. got.runs.len - 1]) |next, prev| try testing.expectEqual(prev.end, next.start);
        }
    }
    try testing.expectEqual(2, b.blocks[0].level);
    try testing.expect(b.blocks[0].runs[1].italic and b.blocks[0].runs[1].bold);
    try testing.expectEqual(3, b.blocks[2].ordinal.?);
    try testing.expectEqual(4, b.blocks[3].ordinal.?);
    try testing.expectEqual(1, b.blocks[3].level);
    try testing.expectEqual(1, b.blocks[5].quote_depth);
    try testing.expectEqual(3, b.blocks[6].image.?.resource.?);
    try testing.expectEqual(10, b.blocks[6].image.?.width.?);
    try testing.expect(b.blocks[7].continued);

    var linked: usize = 0;
    for (b.blocks[1].runs) |run| if (run.link) |l| switch (l) {
        .target => |t| {
            try testing.expectEqualStrings("top", t.fragment);
            try testing.expectEqualStrings("link", b.text[run.start..run.end]);
            linked += 1;
        },
        .url => |u| {
            try testing.expectEqualStrings("https://e.org/x", u);
            linked += 1;
        },
    };
    try testing.expectEqual(2, linked);
    try testing.expectEqual(0, b.anchor("top").?);
    try testing.expectEqual(b.blocks[5].start, b.anchor("q").?);
    try testing.expectEqual(b.text.len, b.anchor("end").?);
    try testing.expectEqual(5, b.blockAt(b.anchor("q").?).?);
}

test "the cascade" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/><style>p.x { color: #f00 } div > p { text-align: right }</style>", "<p class='x' id='i' style='margin-left: 24px'>a<span>b</span></p><div><p>c</p></div><p class='gone'>no</p>" ++
        "<h1>d</h1><p class='y' align='center'>e</p><p>f</p><p>g</p>",
        \\@import url(t.css);
        \\p { color: blue; font: italic bold 24px/1.5 "Some Face", serif }
        \\#i { color: green } .x { color: black }
        \\span { font-weight: normal !important; font-size: 50% }
        \\span { font-weight: bold }
        \\.gone, p:hover { display: none }
        \\h1 { page-break-before: always; margin: 1em 2em }
        \\.y { text-align: right; font: 12pt serif }
        \\h1 + p ~ p { color: rgb(1, 2, 3) }
        \\@media print { p { display: none } } @media screen { p:first-child { font-size: 2rem } }
    );
    defer b.deinit();
    try testing.expectEqual(6, b.blocks.len);
    const first = b.blocks[0];
    try testing.expectEqual(2, first.style.font_size);
    try testing.expectEqual(1.5, first.style.margin_left.em);
    // 2em of a font twice the base size.
    try testing.expectEqual(4, first.style.text_indent.em);
    try testing.expectEqualStrings("Some Face", first.style.font_family);
    try testing.expectEqual(blocks.style.Color{ .r = 0, .g = 128, .b = 0 }, first.runs[0].color.?);
    try testing.expect(first.runs[0].bold and first.runs[0].italic);
    try testing.expect(!first.runs[1].bold);
    try testing.expectEqual(1, first.runs[1].font_size);
    try testing.expectEqual(.right, b.blocks[1].style.text_align);
    try testing.expectEqual(.page, b.blocks[2].style.break_before);
    try testing.expectEqual(4, b.blocks[2].style.margin_left.em);
    // A sheet beats a presentation attribute.
    try testing.expectEqual(.right, b.blocks[3].style.text_align);
    try testing.expect(!b.blocks[3].runs[0].italic);
    try testing.expectEqual(blocks.style.Color{ .r = 0, .g = 0, .b = 255 }, b.blocks[3].runs[0].color.?);
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 2, .b = 3 }, b.blocks[4].runs[0].color.?);
}

fn buildOnce(gpa: std.mem.Allocator, p: *Publication) !void {
    var b = try p.blocks(gpa, 0, null);
    b.deinit();
}

test "invisible content and reversed lists" {
    var b = try blocksOf("<style>.x { visibility: hidden } .y { visibility: visible }</style>",
        \\<p class="x" id="h">no <img src="i.png" alt="no"/><span class="y">yes</span></p><hr class="x"/>
        \\<ol reversed="reversed"><li>c</li><li>b</li><li>a</li></ol>
        \\<ol reversed="" start="9"><li>i</li><li value="4">j</li><li>k</li></ol>
    , "");
    defer b.deinit();
    try testing.expectEqual(7, b.blocks.len);
    try testing.expectEqualStrings("yes", textOf(&b, 0));
    try testing.expectEqual(0, b.anchor("h").?);
    for ([_]u32{ 3, 2, 1, 9, 4, 3 }, b.blocks[1..]) |want, got| try testing.expectEqual(want, got.ordinal.?);
}

test "inline SVG gives its pictures and words" {
    var b = try blocksOf("", "<svg xmlns='http://www.w3.org/2000/svg'><title>no</title><style>x{}</style><image href='i.png'/><g><text>Two <tspan>words</tspan></text></g></svg>", "");
    defer b.deinit();
    try testing.expectEqual(2, b.blocks.len);
    try testing.expectEqual(.image, b.blocks[0].kind);
    try testing.expectEqualStrings("Two words", textOf(&b, 1));
}

test "the other formats give the same shapes" {
    const talking = try daisy3.testBook();
    defer testing.allocator.free(talking);
    var p = try Publication.open(testing.allocator, talking, .{}, null);
    defer p.deinit();
    var b = try p.blocks(testing.allocator, p.sections[0].document.?, null);
    defer b.deinit();
    try testing.expectEqual(4, b.blocks.len);
    try testing.expectEqualStrings("Three", textOf(&b, 0));
    try testing.expectEqual(.heading, b.blocks[1].kind);
    try testing.expectEqualStrings("Text", textOf(&b, 2));
    try testing.expectEqual(.image, b.blocks[3].kind);
    try testing.expectEqual(b.blocks[1].start, b.anchor(p.toc[0].target.?.fragment) orelse b.anchor("h").?);

    const azw3 = try kf8.testBook(testing.allocator);
    defer testing.allocator.free(azw3);
    var k = try Publication.open(testing.allocator, azw3, .{}, null);
    defer k.deinit();
    var part = try k.blocks(testing.allocator, k.sections[0].document.?, null);
    defer part.deinit();
    try testing.expect(part.blocks.len != 0);
    try testing.expect(part.anchor(k.toc[0].target.?.fragment) != null);
}

test "the matching limit bounds the work, not just the matches" {
    var head: std.ArrayList(u8) = .empty;
    defer head.deinit(testing.allocator);
    try head.appendSlice(testing.allocator, "<style>");
    // Many rules that all try the same long attribute, and one that sets a lot.
    for (0..5000) |_| try head.appendSlice(testing.allocator, "p.no{color:red}");
    try head.appendSlice(testing.allocator, "p{");
    for (0..5000) |_| try head.appendSlice(testing.allocator, "color:red;");
    try head.appendSlice(testing.allocator, "}</style>");
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(testing.allocator);
    try body.appendSlice(testing.allocator, "<p class='");
    for (0..4000) |_| try body.appendSlice(testing.allocator, "no2 ");
    try body.appendSlice(testing.allocator, "'>x</p>");
    for (0..2000) |_| try body.appendSlice(testing.allocator, "<p class='no'>y</p>");
    var b = try blocksOf(head.items, body.items, "");
    defer b.deinit();
    // The default sheet still applies after the limit is spent.
    try testing.expectEqual(2001, b.blocks.len);
    try testing.expectEqual(1, b.blocks[2000].style.margin_top.em);
}

fn buildOften(p: *Publication, failures: *std.atomic.Value(u32)) void {
    for (0..20) |_| buildOnce(std.heap.smp_allocator, p) catch {
        _ = failures.fetchAdd(1, .monotonic);
    };
}

test "several threads may build blocks of one publication" {
    const file = try bookOf("<link rel='stylesheet' href='s.css'/>", "<p><a href='#a' id='a'>x</a></p>", "p { color: red }");
    defer testing.allocator.free(file);
    var p = try Publication.open(testing.allocator, file, .{}, null);
    defer p.deinit();
    var failures: std.atomic.Value(u32) = .init(0);
    var threads: [4]std.Thread = undefined;
    for (&threads) |*t| t.* = try std.Thread.spawn(.{}, buildOften, .{ &p, &failures });
    for (threads) |t| t.join();
    try testing.expectEqual(0, failures.load(.monotonic));
}

test "hostile input, wrong resources and out of memory" {
    var deep: std.ArrayList(u8) = .empty;
    defer deep.deinit(testing.allocator);
    for (0..200) |_| try deep.appendSlice(testing.allocator, "<div>");
    try deep.appendSlice(testing.allocator, "x");
    for (0..200) |_| try deep.appendSlice(testing.allocator, "</div>");
    // Many ancestors to try, many times over.
    var slow = try blocksOf("<style>z div div div div div div div div { color: red }</style>", deep.items, "");
    slow.deinit();

    const file = try bookOf("<link rel='stylesheet' href='s.css'/>", "<ul><li id='a'>a<img src='i.png' alt=''/>b</li></ul><p style='color: red'>\u{9b}c</p>", "p { x: y } [");
    defer testing.allocator.free(file);
    var p = try Publication.open(testing.allocator, file, .{}, null);
    defer p.deinit();
    try testing.expectError(error.Unsupported, p.blocks(testing.allocator, 1, null));
    try testing.expectError(error.EntryNotFound, p.blocks(testing.allocator, 99, null));
    var b = try p.blocks(testing.allocator, 0, null);
    defer b.deinit();
    try testing.expectEqualStrings("c", textOf(&b, b.blocks.len - 1));
    try testing.checkAllAllocationFailures(testing.allocator, buildOnce, .{&p});
}
