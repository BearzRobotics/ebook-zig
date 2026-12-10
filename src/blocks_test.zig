// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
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

test "pseudo-classes and attribute operators" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p><a href='#x'>a</a><a id='x'>b</a></p><div><span>c</span><p class='en-GB'>d</p><p>e</p></div>",
        \\:root { color: #010101 }
        \\a:link { color: #020202 } a:visited { color: #ff0000 }
        \\div p:first-of-type { text-align: right }
        \\p:not(.en-GB, :root) { text-indent: 2em }
        \\[class|=en] { font-style: italic } [class^=en][class$=GB][class*=n-G] { font-weight: bold }
        \\[class^=""] { display: none }
        \\a:not(p > a) { display: none }
    );
    defer b.deinit();
    try testing.expectEqual(4, b.blocks.len);
    try testing.expectEqualStrings("ab", textOf(&b, 0));
    try testing.expectEqual(blocks.style.Color{ .r = 2, .g = 2, .b = 2 }, b.blocks[0].runs[0].color.?);
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 1, .b = 1 }, b.blocks[0].runs[1].color.?);
    try testing.expectEqual(2, b.blocks[0].style.text_indent.em);
    // `span` before it does not stop `p` being the first of its type.
    const named = b.blocks[2];
    try testing.expectEqual(.right, named.style.text_align);
    try testing.expect(named.runs[0].bold and named.runs[0].italic);
    try testing.expectEqual(0, named.style.text_indent.em);
    try testing.expectEqual(.start, b.blocks[3].style.text_align);
    try testing.expectEqual(2, b.blocks[3].style.text_indent.em);
}

test "media conditions follow the viewport" {
    const head = "<link rel='stylesheet' href='s.css' media='screen and (max-width: 500px)'/>" ++
        "<style media='print'>p { display: none }</style>";
    const bytes = try bookOf(head, "<p>a</p>", "p { text-align: right }");
    defer testing.allocator.free(bytes);
    var p = try Publication.open(testing.allocator, bytes, .{}, null);
    defer p.deinit();
    for ([_]struct { ?blocks.style.Viewport, blocks.style.Align }{
        .{ null, .start },
        .{ .{ .width = 400, .height = 600 }, .right },
        .{ .{ .width = 800, .height = 600 }, .start },
    }) |case| {
        p.viewport = case[0];
        var b = try p.blocks(testing.allocator, p.sections[0].document.?, null);
        defer b.deinit();
        try testing.expectEqual(1, b.blocks.len);
        try testing.expectEqual(case[1], b.blocks[0].style.text_align);
    }
}

test "an import keeps its media condition" {
    var b = try blocksOf("<style>@import url(s.css) print; @import 'missing.css' screen;</style>", "<p>a</p>", "p { display: none }");
    defer b.deinit();
    try testing.expectEqual(1, b.blocks.len);
}

test "lines along text" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p><u>a<s>b</s></u><a href='#x'>c</a><a class='plain' href='#x'>d</a>" ++
        "<span class='all'>e<span class='box'>f</span><span class='off'>g</span></span><abbr title='t'>h</abbr></p><h1 class='h'>i</h1>",
        \\a.plain { text-decoration: none }
        \\.all { color: #0a0b0c; text-decoration: overline wavy 2px }
        \\.box { display: inline-block }
        \\.off { text-decoration: none; color: #ffffff }
        \\.h { text-decoration-line: underline; text-decoration-color: red; text-decoration-style: double }
        \\p { text-decoration: sideways underline }
    );
    defer b.deinit();
    const runs = b.blocks[0].runs;
    try testing.expectEqual(8, runs.len);
    try testing.expect(runs[0].decoration.underline != null and runs[0].decoration.line_through == null);
    try testing.expect(runs[1].decoration.underline != null and runs[1].decoration.line_through != null);
    try testing.expect(runs[2].decoration.underline != null);
    try testing.expectEqual(blocks.style.Decorations{}, runs[3].decoration);
    const over = runs[4].decoration.overline.?;
    try testing.expectEqual(.wavy, over.style);
    try testing.expectEqual(0.125, over.thickness.?.em);
    try testing.expectEqual(blocks.style.Color{ .r = 10, .g = 11, .b = 12 }, over.color.?);
    // An inline block is not drawn over; "none" inside takes nothing away.
    try testing.expectEqual(null, runs[5].decoration.overline);
    try testing.expectEqual(over, runs[6].decoration.overline.?);
    try testing.expectEqual(.dotted, runs[7].decoration.underline.?.style);
    const heading = b.blocks[1].runs[0].decoration.underline.?;
    try testing.expectEqual(.double, heading.style);
    try testing.expectEqual(blocks.style.Color{ .r = 255, .g = 0, .b = 0 }, heading.color.?);
}

test "text off the baseline" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a<sup>b<a href='#x'>c</a><sup>d</sup></sup><sub>e</sub><span class='up'>f</span><span class='flat'>g</span></p>" ++
        "<table><tbody><tr><td>h</td><td valign='top'>i</td><td class='low'><sup>j</sup></td></tr></tbody></table>",
        \\.up { vertical-align: 0.5em } sup.flat, .flat { vertical-align: 0 }
        \\.low { vertical-align: bottom }
    );
    defer b.deinit();
    const runs = b.blocks[0].runs;
    try testing.expectEqual(.baseline, runs[0].vertical_align);
    try testing.expectEqual(.super, runs[1].vertical_align);
    // A link inside a superscript is still raised.
    try testing.expectEqual(.super, runs[2].vertical_align);
    try testing.expectEqual(1, runs[2].script_level);
    try testing.expectEqual(2, runs[3].script_level);
    try testing.expectEqual(.sub, runs[4].vertical_align);
    try testing.expectEqual(-1, runs[4].script_level);
    try testing.expectEqual(0.5, runs[5].vertical_align.shift.em);
    try testing.expectEqual(.baseline, runs[6].vertical_align);
    const row = b.blocks[1];
    try testing.expectEqual(.middle, row.cells[0].vertical_align);
    try testing.expectEqual(.top, row.cells[1].vertical_align);
    try testing.expectEqual(.bottom, row.cells[2].vertical_align);
    try testing.expectEqual(.super, row.runs[row.runs.len - 1].vertical_align);
    try testing.expectEqual(.baseline, row.runs[0].vertical_align);
}

test "custom properties and calculated values" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p><div class='in'><p class='b'>b</p></div><p class='c' style='--w: 3em'>c</p><p class='d'>d</p>",
        \\:root { --ink: #010203; --gap: 1em; --both: var(--gap) calc(var(--gap) * 2) }
        \\p { color: var(--ink); margin: var(--both) }
        \\.in { --ink: red; --gap: 4em }
        \\.b { text-indent: calc(var(--gap) + 10%); margin-left: var(--missing, 5em) }
        \\.c { margin-left: var(--w); color: var(--nothing) }
        \\.d { --x: var(--y); --y: var(--x); margin-left: var(--x, 7em); text-indent: var(--x); font-size: var(--gap) }
    );
    defer b.deinit();
    const a = b.blocks[0];
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 2, .b = 3 }, a.runs[0].color.?);
    try testing.expectEqual(1, a.style.margin_top.em);
    try testing.expectEqual(2, a.style.margin_left.em);
    try testing.expectEqual(null, a.style.custom);
    // `--both` was worked out where it was set, with that `--gap`.
    const second = b.blocks[1];
    try testing.expectEqual(blocks.style.Color{ .r = 255, .g = 0, .b = 0 }, second.runs[0].color.?);
    try testing.expectEqual(1, second.style.margin_top.em);
    try testing.expectEqualDeep(blocks.style.Length{ .mixed = .{ .percent = 10, .em = 4 } }, second.style.text_indent);
    try testing.expectEqual(5, second.style.margin_left.em);
    const third = b.blocks[2];
    try testing.expectEqual(3, third.style.margin_left.em);
    // Nothing to fill in: as if unset, so inherited.
    try testing.expectEqual(null, third.runs[0].color);
    // A loop has no value, only fallbacks.
    const fourth = b.blocks[3];
    try testing.expectEqual(7, fourth.style.margin_left.em);
    try testing.expectEqual(0, fourth.style.text_indent.em);
}

test "custom properties cannot grow without bound" {
    var sheet: std.ArrayList(u8) = .empty;
    defer sheet.deinit(testing.allocator);
    try sheet.appendSlice(testing.allocator, "p { --a0: x x x x x x x x;");
    for (1..40) |i| try sheet.print(testing.allocator, "--a{d}: var(--a{d}) var(--a{d}) var(--a{d}) var(--a{d});", .{ i, i - 1, i - 1, i - 1, i - 1 });
    try sheet.appendSlice(testing.allocator, "text-indent: var(--a39, 1em) }");
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(testing.allocator);
    for (0..2000) |_| try body.appendSlice(testing.allocator, "<p>a</p>");
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", body.items, sheet.items);
    defer b.deinit();
    try testing.expectEqual(2000, b.blocks.len);
}

/// The words of the blocks whose indent is 1em: what a selector picked.
fn picked(selector: []const u8, out: *std.ArrayList(u8)) !void {
    const sheet = try std.fmt.allocPrint(testing.allocator, "@namespace epub 'http://www.idpf.org/2007/ops';" ++
        "@namespace h url(http://www.w3.org/1999/xhtml); {s} {{ text-indent: 16px }}", .{selector});
    defer testing.allocator.free(sheet);
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div xmlns:e='http://www.idpf.org/2007/ops' id='d'><h2>a</h2><p lang='en-GB' class='x'>b</p>" ++
        "<p dir='rtl' data-k='Abc'>c</p><p e:type='bridge'>d</p><p class='x'></p><h2>e</h2><p>f</p></div>", sheet);
    defer b.deinit();
    out.clearRetainingCapacity();
    for (b.blocks, 0..) |block, i| {
        if (block.style.text_indent.em == 1) try out.appendSlice(testing.allocator, textOf(&b, i));
    }
}

test "selectors" {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    const cases = [_][2][]const u8{
        .{ "p:nth-child(2)", "b" },
        .{ "p:nth-child(odd)", "cf" },
        .{ "p:nth-of-type(2)", "c" },
        .{ "p:nth-last-of-type(1)", "f" },
        .{ "p:last-child", "f" },
        .{ "h2:first-of-type", "a" },
        .{ "h2:last-of-type", "e" },
        .{ "div > :nth-child(-n+2)", "ab" },
        .{ "p:nth-child(2 of .x, [dir])", "c" },
        .{ "p:only-of-type", "" },
        .{ "h2 + p", "bf" },
        .{ "h2 ~ p:not(h2 + p)", "cd" },
        .{ "div :is(h2, .x)", "abe" },
        .{ "div :where(.x, :bogus)", "b" },
        .{ "div p:not(:bogus)", "" },
        .{ "p:lang(en)", "b" },
        .{ "p:dir(rtl)", "c" },
        .{ "[data-k=abc i]", "c" },
        .{ "[data-k=abc]", "" },
        .{ "[epub|type~=bridge]", "d" },
        .{ "[*|type]", "d" },
        .{ "[type]", "" },
        .{ "[nope|type]", "" },
        .{ "h|h2", "ae" },
        .{ "*|h2", "ae" },
        .{ "|h2", "" },
        .{ "epub|h2", "" },
        .{ "div > h|*:first-child", "a" },
        .{ "p:empty + h2", "e" },
        .{ "p:has(span)", "" },
        .{ "p::first-line", "" },
    };
    for (cases) |case| {
        try picked(case[0], &out);
        testing.expectEqualStrings(case[1], out.items) catch |err| {
            std.debug.print("selector: {s}\n", .{case[0]});
            return err;
        };
    }
}

test "typography" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='t'><p>a<span class='s'>b</span></p></div><p class='l'>c\n d</p><p class='f'>e</p>",
        \\.t { line-height: 150%; letter-spacing: 2px; -epub-hyphens: auto; widows: 3; writing-mode: vertical-rl }
        \\.s { font-variant: small-caps; font-size: 2em; letter-spacing: normal; background: url(x.png) #010203; white-space: nowrap }
        \\.l { white-space: pre-line; -webkit-text-emphasis: open sesame #040506; word-wrap: break-word; line-height: 2 }
        \\.f { font: 2em/1.25 serif; font-stretch: condensed; widows: 0; orphans: 1.5 }
    );
    defer b.deinit();
    const first = b.blocks[0].runs;
    try testing.expectEqual(1.5, first[0].typography.line_height.em);
    try testing.expectEqual(0.125, first[0].typography.letter_spacing.em);
    try testing.expectEqual(.auto, first[0].typography.hyphens);
    try testing.expectEqual(3, first[0].typography.widows);
    try testing.expectEqual(.vertical_rl, first[0].typography.writing_mode);
    try testing.expectEqual(null, first[0].background);
    try testing.expect(!first[0].no_wrap);
    try testing.expectEqual(.small_caps, first[1].typography.font_variant_caps);
    // A percentage was fixed where it was written.
    try testing.expectEqual(1.5, first[1].typography.line_height.em);
    try testing.expectEqual(0, first[1].typography.letter_spacing.em);
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 2, .b = 3 }, first[1].background.?);
    try testing.expect(first[1].no_wrap);
    try testing.expectEqualStrings("c\nd", textOf(&b, 1));
    const lined = b.blocks[1].runs[0].typography;
    try testing.expect(lined.text_emphasis_style.mark == .sesame and lined.text_emphasis_style.open);
    try testing.expectEqual(blocks.style.Color{ .r = 4, .g = 5, .b = 6 }, lined.text_emphasis_color.?);
    try testing.expectEqual(.break_word, lined.overflow_wrap);
    try testing.expectEqual(2, lined.line_height.number);
    const last = b.blocks[2].runs[0].typography;
    try testing.expectEqual(1.25, last.line_height.number);
    try testing.expectEqual(75, last.font_stretch);
    try testing.expectEqual(2, last.widows);
    try testing.expectEqual(2, last.orphans);
}

test "boxes" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='d'><p>a</p><p class='p'>b</p></div><p>c<img src='i.png' alt='' class='i'/></p>" ++
        "<table border='1'><tr><td bgcolor='#070809'>d</td></tr></table>",
        \\.d { border: 2px dashed red; padding: 1em 2em; background: #eee; --w: 4px }
        \\.d { border-left: var(--w) double }
        \\.p { margin: 0; page-break-inside: avoid; width: 50%; max-width: calc(10em + 10%); height: auto; float: right }
        \\.i { width: 3em; float: left; border-style: solid none }
    );
    defer b.deinit();
    // The box of the div, and the floated and sized paragraph in it.
    try testing.expectEqual(2, b.containers.len);
    try testing.expectEqual(.right, b.containers[1].box.float);
    const box = b.containers[0];
    try testing.expectEqual(0, box.first);
    try testing.expectEqual(2, box.end);
    try testing.expectEqual(.dashed, box.box.border_top_style);
    try testing.expectEqual(0.125, box.box.border_top_width.em);
    try testing.expectEqual(blocks.style.Color{ .r = 255, .g = 0, .b = 0 }, box.box.border_top_color.?);
    try testing.expectEqual(.double, box.box.border_left_style);
    try testing.expectEqual(0.25, box.box.border_left_width.em);
    // The shorthand put the colour back.
    try testing.expectEqual(null, box.box.border_left_color);
    try testing.expectEqual(1, box.box.padding_top.em);
    try testing.expectEqual(2, box.box.padding_left.em);
    const p = b.blocks[1].style.box;
    try testing.expectEqual(.avoid, p.break_inside);
    try testing.expectEqual(50, p.width.?.percent);
    try testing.expectEqualDeep(blocks.style.Length{ .mixed = .{ .percent = 10, .em = 10 } }, p.max_width.?);
    try testing.expectEqual(null, p.height);
    try testing.expectEqual(.right, p.float);
    // Nothing of the parent's box is inherited.
    try testing.expectEqual(null, p.background_color);
    const picture = b.blocks[3].image.?.box;
    try testing.expectEqual(3, picture.width.?.em);
    try testing.expectEqual(.left, picture.float);
    try testing.expectEqual(.solid, picture.border_top_style);
    try testing.expectEqual(.none, picture.border_left_style);
    try testing.expectEqual(blocks.style.Color{ .r = 7, .g = 8, .b = 9 }, b.blocks[4].cells[0].box.background_color.?);
}

test "list styles" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<ol><li>a</li></ol><ul><li>b<ul><li>c</li></ul></li></ul><ol type='i'><li>d</li></ol>" ++
        "<ul class='s'><li>e</li></ul><ul class='n'><li>f</li></ul>",
        \\.s { list-style: '– ' inside }
        \\.n { list-style: none }
    );
    defer b.deinit();
    const kinds = [_]blocks.style.layout.ListType{ .decimal, .disc, .circle, .lower_roman, .string, .none };
    for (kinds, b.blocks) |kind, block| try testing.expectEqual(kind, block.style.typography.list_style_type);
    try testing.expectEqualStrings("– ", b.blocks[4].style.typography.list_style_string);
    try testing.expectEqual(.inside, b.blocks[4].style.typography.list_style_position);
    var buffer: [32]u8 = undefined;
    const fourth = b.blocks[3];
    try testing.expectEqualStrings("i.", blocks.style.marker(&buffer, fourth.style.typography.list_style_type, "", fourth.ordinal));
}

/// The font weight of the paragraph's one run, under `sheet`.
fn weightUnder(sheet: []const u8) !u16 {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='d'><p id='i' class='c'>a</p></div>", sheet);
    defer b.deinit();
    return b.blocks[0].style.font_weight;
}

test "cascade layers" {
    const cases = [_]struct { []const u8, u16 }{
        // No layer beats any layer, whatever the specificity.
        .{ "p { font-weight: 100 } @layer a { #i { font-weight: 200 } }", 100 },
        // The later layer wins, and the order is set by first naming.
        .{ "@layer a { p { font-weight: 100 } } @layer b { p { font-weight: 200 } }", 200 },
        .{ "@layer b, a; @layer a { p { font-weight: 100 } } @layer b { #i { font-weight: 200 } }", 100 },
        // A layer's own rules beat those of layers inside it.
        .{ "@layer a { p { font-weight: 100 } @layer in { #i { font-weight: 200 } } }", 100 },
        .{ "@layer a.in { p { font-weight: 200 } } @layer a { p { font-weight: 100 } }", 100 },
        // Important declarations turn the order round.
        .{ "@layer a { p { font-weight: 100 !important } } @layer b { p { font-weight: 200 !important } }", 100 },
        .{ "@layer a { p { font-weight: 100 !important } } p { font-weight: 200 !important }", 100 },
        .{ "@layer { p { font-weight: 100 } } @layer { p { font-weight: 200 } }", 200 },
        .{ "@import 't.css' layer(x); p { font-weight: 300 }", 300 },
    };
    for (cases) |case| {
        testing.expectEqual(case[1], try weightUnder(case[0])) catch |err| {
            std.debug.print("sheet: {s}\n", .{case[0]});
            return err;
        };
    }
}

test "nested rules and @supports" {
    const cases = [_]struct { []const u8, u16 }{
        .{ ".d { p { font-weight: 100 } }", 100 },
        .{ ".d { > p { font-weight: 100 } }", 100 },
        .{ "p { &.c { font-weight: 100 } }", 100 },
        .{ ".c { .d & { font-weight: 100 } }", 100 },
        .{ ".d { & { p { font-weight: 100 } } }", 100 },
        .{ ".d { & p { font-weight: 100 } }", 100 },
        .{ "p { color: red; & em { color: blue } font-weight: 100 }", 100 },
        .{ "p { @media screen { font-weight: 100 } }", 100 },
        .{ "p { @media print { font-weight: 100 } }", 400 },
        // `&` carries the specificity of the most specific parent.
        .{ "#i, .zz { & { font-weight: 100 } } p.c { font-weight: 200 }", 100 },
        .{ "@supports (font-weight: bold) { p { font-weight: 100 } }", 100 },
        .{ "@supports (display: grid) { p { font-weight: 100 } }", 400 },
        .{ "@supports not (display: flex) { p { font-weight: 100 } }", 100 },
        .{ "@supports (nonsense: 1) or selector(p > a) { p { font-weight: 100 } }", 100 },
        .{ "@supports selector(p:has(a)) { p { font-weight: 100 } }", 100 },
        .{ "@supports selector(p:has(a:has(b))) { p { font-weight: 100 } }", 400 },
        .{ "@supports selector(p:hover) { p { font-weight: 100 } }", 100 },
        .{ "@supports selector(::slotted(a)) { p { font-weight: 100 } }", 100 },
        .{ "@supports (color: red) and (nonsense: 1) { p { font-weight: 100 } }", 400 },
        .{ "@supports (color: red) or (color: red) and (color: red) { p { font-weight: 100 } }", 400 },
    };
    for (cases) |case| {
        testing.expectEqual(case[1], try weightUnder(case[0])) catch |err| {
            std.debug.print("sheet: {s}\n", .{case[0]});
            return err;
        };
    }
}

test "generated content and counters" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div><h2>One</h2><p data-x='!'>a <q>b <q>c</q></q></p><h2>Two</h2></div>" ++
        "<ol><li>d<ol><li>e</li></ol></li></ol>",
        \\div { counter-reset: part }
        \\h2 { counter-increment: part }
        \\h2::before { content: counter(part, upper-roman) ". " / "spoken" }
        \\h2:last-of-type:after { content: " (" counter(part) " of " counter(never) ")"; display: block; font-style: italic }
        \\p:after { content: attr(data-x) }
        \\ol { counter-reset: n } li { counter-increment: n } li::marker { content: counters(n, ".") ")"; color: #010101 }
    );
    defer b.deinit();
    try testing.expectEqualStrings("I. One", textOf(&b, 0));
    try testing.expectEqualStrings("a \u{201C}b \u{2018}c\u{2019}\u{201D}!", textOf(&b, 1));
    try testing.expectEqualStrings("II. Two", textOf(&b, 2));
    try testing.expectEqualStrings("(2 of 0)", textOf(&b, 3));
    try testing.expect(b.blocks[0].runs[0].generated);
    try testing.expect(!b.blocks[0].runs[b.blocks[0].runs.len - 1].generated);
    try testing.expect(b.blocks[3].runs[0].generated and b.blocks[3].runs[0].italic);
    try testing.expectEqualStrings("1)", b.blocks[4].marker);
    try testing.expectEqualStrings("1.1)", b.blocks[5].marker);
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 1, .b = 1 }, b.blocks[5].marker_style.?.color.?);
}

test "markers without a ::marker rule" {
    var b = try blocksOf("", "<ul><li>a<p>b</p></li></ul><ol start='4'><li><p>c</p></li></ol>", "");
    defer b.deinit();
    try testing.expectEqualStrings("\u{2022}", b.blocks[0].marker);
    try testing.expectEqualStrings("", b.blocks[1].marker);
    try testing.expectEqualStrings("4.", b.blocks[2].marker);
}

test "first letters and lines" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='c'><p>\u{201C}Once<em> upon</em></p><p>more</p></div><p class='c'>e</p>",
        \\.c::first-letter { font-size: 3em; float: left; color: #020202 }
        \\.c:first-line { text-transform: uppercase }
    );
    defer b.deinit();
    const first = b.blocks[0];
    // The quotation mark goes with the letter.
    try testing.expectEqual(4, first.first_letter.?.end - first.start);
    try testing.expectEqual(.left, first.first_letter.?.box.float);
    try testing.expectEqual(3, first.runs[0].font_size);
    try testing.expectEqual(first.first_letter.?.end, first.runs[0].end);
    try testing.expectEqual(1, first.runs[1].font_size);
    try testing.expectEqual(.uppercase, first.first_line.?.text_transform);
    // Only the first block of the element.
    try testing.expectEqual(null, b.blocks[1].first_letter);
    try testing.expectEqual(null, b.blocks[1].first_line);
    try testing.expectEqual(3, b.blocks[2].runs[0].font_size);
}

test "generated content is bounded" {
    var sheet: std.ArrayList(u8) = .empty;
    defer sheet.deinit(testing.allocator);
    try sheet.appendSlice(testing.allocator, "p::before { content: '");
    try sheet.appendNTimes(testing.allocator, 'x', 100_000);
    try sheet.appendSlice(testing.allocator, "' }");
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(testing.allocator);
    for (0..100) |_| try body.appendSlice(testing.allocator, "<p>a</p>");
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", body.items, sheet.items);
    defer b.deinit();
    try testing.expectEqual(100, b.blocks.len);
    try testing.expect(b.text.len < 300_000);
}

test "saved positions leave generated text out" {
    const position = @import("position.zig");
    const bytes = try bookOf("<link rel='stylesheet' href='s.css'/>", "<h2>One</h2><p>two three</p>", "h2::before { content: 'Chapter ' } p::before { content: 'x ' }");
    defer testing.allocator.free(bytes);
    var p = try Publication.open(testing.allocator, bytes, .{}, null);
    defer p.deinit();
    var b = try p.blocks(testing.allocator, 0, null);
    defer b.deinit();
    const offset: u32 = @intCast(std.mem.indexOf(u8, b.text, "three").?);
    var point = try position.capture(testing.allocator, &p, 0, &b, offset, .forward);
    defer point.deinit(testing.allocator);
    try testing.expectEqualStrings("Onetwo", point.before);
    try testing.expectEqualStrings("three", point.after);
    const found = (try position.resolve(testing.allocator, &p, point)).?;
    try testing.expectEqual(offset, found.offset);
    try testing.expectEqual(.exact, found.quality);
}

test "a value the property does not take is dropped, so the one before holds" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p><p class='x'>b</p><p class='y'>c</p><p class='z'>d</p>",
        \\p { color: #010203; color: nonsense(1); font-weight: 300; font-weight: bold bold }
        \\.x { font-weight: 900; font-weight: revert; color: rgb(1, 2, 3, 4) }
        \\.y { margin-top: 5px; margin-top: 5 }
        \\.z { color: rgb(1 2 3 / .5); display: flow list-item; text-indent: 1px hanging hanging }
    );
    defer b.deinit();
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 2, .b = 3 }, b.blocks[0].runs[0].color.?);
    try testing.expectEqual(300, b.blocks[0].style.font_weight);
    // `revert` goes back to what the default sheet says, which is nothing for <p>.
    try testing.expectEqual(400, b.blocks[1].style.font_weight);
    try testing.expectEqual(blocks.style.Color{ .r = 1, .g = 2, .b = 3 }, b.blocks[1].runs[0].color.?);
    try testing.expectEqual(5.0 / 16.0, b.blocks[2].style.margin_top.em);
    try testing.expectEqual(.list_item, b.blocks[3].kind);
    try testing.expectEqual(0, b.blocks[3].style.text_indent.em);
}

test ":has() and the states of a page in use" {
    const cases = [_][2][]const u8{
        .{ "div:has(.t)", "x" },
        .{ "div:has(> .t)", "" },
        .{ "div:has(> section > .t)", "x" },
        .{ "p:has(+ .s)", "y" },
        .{ "p:has(~ .s)", "y" },
        .{ "p:has(+ .nope)", "" },
        .{ ".c:has(i), .b:has(.nope)", "w" },
        .{ "div:not(:has(p))", "w" },
        .{ ":has(:hover)", "" },
        .{ "p:hover, p:focus-visible", "" },
        .{ "p:not(:visited):not(:hover)", "xy" },
        .{ "p::selection, p::-webkit-foo, p::part(x)", "" },
        .{ "p::before:hover", "" },
        .{ "a:has(b:has(c)), p", "" },
        .{ "p:has()", "" },
        .{ "p:has(::before)", "" },
    };
    for (cases) |case| {
        const sheet = try std.fmt.allocPrint(testing.allocator, "{s} {{ text-indent: 16px }}", .{case[0]});
        defer testing.allocator.free(sheet);
        var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='a'><section><p class='t'>x</p></section></div>" ++
            "<div class='b'><p>y</p><span class='s'>z</span></div><div class='c'><i>w</i></div>", sheet);
        defer b.deinit();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(testing.allocator);
        for (b.blocks, 0..) |block, i| {
            if (block.style.text_indent.em == 1) try out.appendSlice(testing.allocator, textOf(&b, i));
        }
        // `p, a:has(b:has(c))` is spoiled as a whole, so is `a:has(...), p`.
        testing.expectEqualStrings(case[1], out.items) catch |err| {
            std.debug.print("selector: {s}\n", .{case[0]});
            return err;
        };
    }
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

test "footnotes, their references and hidden notes" {
    var b = try blocksOf("<style>.gone { display: none }</style>",
        \\<p>Text<a xmlns:epub="http://www.idpf.org/2007/ops" epub:type="noteref" href="#n1">1</a>
        \\<a role="doc-noteref" href="#n2">2</a> <a href="#n1">plain</a></p>
        \\<aside xmlns:epub="http://www.idpf.org/2007/ops" epub:type="footnote" id="n1"><p>one</p><p>more</p></aside>
        \\<div class="gone" id="box"><p>unseen</p><ol><li role="doc-endnote" id="n2">two</li></ol></div>
        \\<p>after</p>
    , "");
    defer b.deinit();
    try testing.expectEqual(5, b.blocks.len);
    var refs: usize = 0;
    for (b.blocks[0].runs) |r| refs += @intFromBool(r.noteref);
    try testing.expectEqual(2, refs);
    const one = b.note("n1").?;
    try testing.expectEqual(.footnote, one.kind);
    try testing.expectEqual(1, one.first);
    try testing.expectEqual(3, one.end);
    try testing.expect(!one.hidden);
    const two = b.note("n2").?;
    try testing.expectEqual(.endnote, two.kind);
    try testing.expect(two.hidden);
    try testing.expectEqualStrings("two", textOf(&b, two.first));
    try testing.expectEqual(1, b.blocks[two.first].note.?);
    try testing.expect(b.blocks[4].note == null);
    try testing.expectEqualStrings("after", textOf(&b, 4));
    try testing.expect(b.anchor("box") != null);
}

test "text transform, direction and language" {
    var b = try blocksOf("<style>h1 { text-transform: uppercase } .r { direction: rtl }</style>",
        \\<h1>title</h1><div dir="rtl" lang="ar"><p>x <span dir="ltr" xml:lang="en">word</span></p></div>
        \\<p class="r">y</p><p dir="auto">z</p>
    , "");
    defer b.deinit();
    try testing.expectEqualStrings("title", textOf(&b, 0));
    try testing.expectEqual(.uppercase, b.blocks[0].runs[0].transform);
    try testing.expectEqual(.rtl, b.blocks[1].style.direction);
    try testing.expectEqualStrings("ar", b.blocks[1].lang);
    try testing.expectEqualStrings("en", b.blocks[1].runs[1].lang);
    try testing.expectEqual(.ltr, b.blocks[1].runs[1].direction);
    try testing.expectEqual(.rtl, b.blocks[2].style.direction);
    try testing.expectEqualStrings("", b.blocks[2].lang);
    try testing.expectEqual(.auto, b.blocks[3].style.direction);
}

test "table cells keep their columns" {
    var b = try blocksOf("", "<table><tr><th colspan='2'>head</th><th>h</th></tr>" ++
        "<tr><td></td><td rowspan='2'><p>a</p><p>b</p></td><td> </td></tr><tr><td/><td/></tr>" ++
        "<tr><td colspan='0'><table><tr><td>in</td><td>ner</td></tr></table></td></tr></table>", "");
    defer b.deinit();
    try testing.expectEqual(3, b.blocks.len);
    const head = b.blocks[0].cells;
    try testing.expectEqual(2, head.len);
    try testing.expect(head[0].header);
    try testing.expectEqual(2, head[0].columns);
    try testing.expectEqualStrings("head", b.text[head[0].start..head[0].end]);
    const row = b.blocks[1].cells;
    try testing.expectEqualStrings("\ta b\t", textOf(&b, 1));
    try testing.expectEqual(3, row.len);
    try testing.expectEqual(row[0].start, row[0].end);
    try testing.expectEqualStrings("a b", b.text[row[1].start..row[1].end]);
    try testing.expectEqual(2, row[1].rows);
    try testing.expectEqual(1, b.blocks[2].cells.len);
    try testing.expectEqual(1, b.blocks[2].cells[0].columns);
    try testing.expectEqualStrings("in ner", textOf(&b, 2));
}

test "nothing inside a cell ends its row" {
    var b = try blocksOf("", "<table><tr><td>a<hr/>b</td><td><svg xmlns='http://www.w3.org/2000/svg'><image href='i.png'/><text>c</text></svg></td>" ++
        "<td><img src='i.png' alt='d'/><div hidden=''><p role='doc-footnote'>gone</p></div><hr/></td></tr></table>", "");
    defer b.deinit();
    try testing.expectEqual(1, b.blocks.len);
    try testing.expectEqualStrings("a b\tc\td", textOf(&b, 0));
    try testing.expectEqual(3, b.blocks[0].cells.len);
    try testing.expectEqual(0, b.notes.len);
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

    const file = try bookOf("<link rel='stylesheet' href='s.css'/>", "<ul><li id='a'>a<img src='i.png' alt=''/>b</li></ul><table><tr><td/><td lang='fr'>t</td></tr></table><div hidden='hidden'><p role='doc-footnote' id='f'>n</p></div>" ++
        "<p style='color: red'>\u{9b}c</p>", "p { x: y } [");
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

test "taken-back line breaks take their anchors with them" {
    var b = try blocksOf("", "<pre>x\n<a id='a'/>\n</pre><pre>y\n<a id='b'/>\n\n</pre>", "");
    defer b.deinit();
    for (b.anchors) |a| try testing.expect(a.offset <= b.text.len);
}

test "style sheets cannot take memory or time out of proportion" {
    const css = @import("css/parser.zig");
    // A parse asks for no more than it may.
    const commas: [4096]u8 = @splat(',');
    try testing.expectError(error.LimitExceeded, css.parse(.stylesheet, testing.allocator, &commas, "", .{ .max_css_memory = 8192 }, null));

    // A block followed by one word of `!important` is given up on before it is
    // built, at every level.
    const deep = "a:{a:{a:{a:{a:{a:{a:{a:{a:{a:{a:{a:{x}important}important}important}important}important}important}important}important}important}important}important}important";
    var parsed = try css.parse(.block_contents, testing.allocator, deep, "", .{}, null);
    defer parsed.deinit();
    try testing.expect(parsed.used < 64 * 1024);

    // Only a `style` element's own text is a sheet; a name too long is no font.
    var long: [600]u8 = @splat('f');
    var sheet: std.ArrayList(u8) = .empty;
    defer sheet.deinit(testing.allocator);
    try sheet.print(testing.allocator, "p {{ font-family: {s} }}", .{&long});
    var b = try blocksOf("<style>p { color: red }<style>p { display: none }</style></style>",
        \\<p class="c c c" style="font-family: Serif">x <span style="font-family: Mono">y</span></p>
    , sheet.items);
    defer b.deinit();
    try testing.expectEqualStrings("x y", b.text);
    try testing.expectEqualStrings("Serif", b.blocks[0].style.font_family);
    try testing.expect(b.blocks[0].runs[1].code);
    var linked = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>x</p>", sheet.items);
    defer linked.deinit();
    try testing.expectEqualStrings("", linked.blocks[0].style.font_family);

    // Out of steps in the middle of a compound, nothing more is tried.
    const selector = @import("style/selector.zig");
    var doc = try @import("xmldoc.zig").parse(testing.allocator, "<p class='a'/>", "t", .{}, null);
    defer doc.deinit();
    const node: selector.Node = .{ .element = doc.root, .parent = null };
    var steps: u64 = 3;
    const tests: [100]selector.Test = @splat(.{ .class = "a" });
    try testing.expect(!selector.matches(.{ .compounds = &.{.{ .tests = &tests, .combinator = .descendant }}, .specificity = 0 }, &node, &steps, null));
    try testing.expectEqual(0, steps);
}

test "fonts the book brings are chosen for its runs" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a <b>b</b> <i>c</i> <b><i>d</i></b></p><p class='two'>e</p><p class='other'>f</p><p class='none'>g</p>",
        \\@font-face { font-family: Book Face; src: url(i.png) }
        \\@font-face { font-family: "book face"; font-weight: bold; src: url(t.css) format("truetype") }
        \\@font-face { font-family: Book Face; font-style: italic; font-weight: 300 800;
        \\             src: local("x"), url(gone.ttf), url(s.css) format("svg"), url(a.xhtml) format(woff2), url(i.png) }
        \\@font-face { font-family: Lost; src: url(gone.ttf) }
        \\@font-face { src: url(i.png) } @font-face { font-family: NoSource }
        \\p { font-family: BOOK FACE, serif }
        \\.two { font: 12px Times  New Roman }
        \\.other { font-family: Lost }
        \\.none { font-family: inherit }
    );
    defer b.deinit();
    // a.xhtml is resource 0, s.css 1, t.css 2 and i.png 3.
    try testing.expectEqual(4, b.fonts.len);
    try testing.expectEqualStrings("Book Face", b.fonts[0].family);
    const runs = b.blocks[0].runs;
    var chosen: [4]u32 = undefined;
    var n: usize = 0;
    for (runs) |r| {
        const text = std.mem.trim(u8, b.text[r.start..r.end], " ");
        if (text.len == 0) continue;
        chosen[n] = b.fonts[r.font.?].resource;
        n += 1;
    }
    // Plain, bold, italic, bold italic.
    try testing.expectEqualSlices(u32, &.{ 3, 2, 0, 0 }, &chosen);
    // The italic face has two usable files, of one rule.
    try testing.expectEqual(b.fonts[2].face, b.fonts[3].face);
    try testing.expectEqual(3, b.fonts[3].resource);
    try testing.expectEqual(300, b.fonts[2].weight_min);

    try testing.expectEqualStrings("Times New Roman", b.blocks[1].runs[0].font_family);
    try testing.expect(b.blocks[1].runs[0].font == null);
    // Declared, but the file is not there.
    try testing.expect(b.blocks[2].runs[0].font == null);
    try testing.expectEqualStrings("BOOK FACE", b.blocks[0].style.font_family);
}

test "of two rules for the same face the later one is used" {
    var b = try blocksOf("<style>@font-face{font-family:f;src:url(i.png)} @font-face{font-family:F;src:url(s.css)} p{font-family:f}</style>", "<p>a</p>", "");
    defer b.deinit();
    try testing.expectEqual(1, b.fonts[b.blocks[0].runs[0].font.?].resource);
}

test "shorthands for flex, columns, overflow and logical properties" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<div class='a'><p>x</p></div><div class='b'><p>y</p></div>",
        \\.a { display: flex; flex: 2 3 10px; overflow: hidden auto; columns: 3; gap: 4px 8px; margin-inline-start: 5px }
        \\.b { writing-mode: vertical-rl; margin-block-start: 7px; flex: 1 2 3 4 }
    );
    defer b.deinit();
    const a = b.containers[0].box;
    try testing.expectEqual(.flex, a.formatting);
    try testing.expectEqual(2, a.flex_grow);
    try testing.expectEqual(.hidden, a.overflow_x);
    try testing.expectEqual(.auto, a.overflow_y);
    try testing.expectEqual(3, a.column_count.?);
    try testing.expect(a.row_gap != null and a.column_gap != null);
}

test "@counter-style, the standard's other styles and symbols()" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<ol class='a'><li>x</li><li>y</li><li>z</li></ol><ol class='b'><li>x</li></ol>" ++
        "<ol class='c'><li>x</li><li>y</li></ol><ol class='d'><li>x</li></ol><p class='n'>n</p>",
        \\@counter-style bracket { system: numeric; symbols: "0" "1"; prefix: "["; suffix: "] " }
        \\@counter-style bad { system: numeric; symbols: "0" }
        \\.a { list-style-type: bracket }
        \\.b { list-style: thai }
        \\.c { list-style-type: symbols(cyclic "*" "+") }
        \\.d { list-style-type: bad }
        \\.n::before { content: counter(x, bracket) " " counter(x, hiragana) }
        \\.n { counter-increment: x 3 }
    );
    defer b.deinit();
    try testing.expectEqualStrings("[1] ", b.blocks[0].marker);
    try testing.expectEqualStrings("[10] ", b.blocks[1].marker);
    try testing.expectEqualStrings("[11] ", b.blocks[2].marker);
    try testing.expectEqualStrings("๑.", b.blocks[3].marker);
    try testing.expectEqualStrings("* ", b.blocks[4].marker);
    try testing.expectEqualStrings("+ ", b.blocks[5].marker);
    // A style that is not valid is no style: its name is written in decimal.
    try testing.expectEqualStrings("1.", b.blocks[6].marker);
}

test "@page rules and the page property" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p class='w'>a</p><p>b</p>",
        \\@page { margin: 1em 2em; size: A4 landscape }
        \\@page wide:first, :left { margin-top: 5%; size: 10em; background: #eee }
        \\@page :bogus { margin: 9em }
        \\@page { size: 1em 2em 3em }
        \\.w { page: wide }
    );
    defer b.deinit();
    try testing.expectEqual(3, b.pages.len);
    try testing.expectEqual(1, b.pages[0].margin[0].?.em);
    try testing.expectEqual(2, b.pages[0].margin[1].?.em);
    try testing.expect(b.pages[0].size.?.landscape);
    try testing.expectEqualStrings("wide", b.pages[1].name);
    try testing.expect(b.pages[1].first);
    try testing.expectEqual(5, b.pages[1].margin[0].?.percent);
    try testing.expectEqual(10, b.pages[1].size.?.width.?.em);
    try testing.expectEqual(10, b.pages[1].size.?.height.?.em);
    try testing.expect(b.pages[1].background_color != null);
    try testing.expectEqual(.left, b.pages[2].side);
    try testing.expectEqualStrings("wide", b.blocks[0].style.page);
    try testing.expectEqualStrings("", b.blocks[1].style.page);
}

test "the font shorthand sets and resets all it should" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p class='a'>a</p><p class='b'>b</p><p class='c'>c</p><p class='d'>d</p>",
        \\.a { font-variant: oldstyle-nums; font-kerning: none; font: italic small-caps bold condensed 20px/1.5 "Foo Bar", serif }
        \\.b { font-weight: 700; font: normal normal normal normal normal 20px serif }
        \\.c { font-weight: 700; font: menu }
        \\.d { font-weight: 700; font: bold 12px }
    );
    defer b.deinit();
    const a = b.blocks[0].style;
    try testing.expect(a.italic);
    try testing.expectEqual(.small_caps, a.typography.font_variant_caps);
    try testing.expectEqual(700, a.font_weight);
    try testing.expectEqual(75, a.typography.font_stretch);
    try testing.expectEqual(1.5, a.typography.line_height.number);
    try testing.expectEqual(.auto, a.typography.font_kerning);
    try testing.expectEqual(.normal, a.typography.font_variant_numeric.figure);
    // Five words before the size are too many: nothing is set.
    try testing.expectEqual(700, b.blocks[1].style.font_weight);
    try testing.expectEqual(400, b.blocks[2].style.font_weight);
    // A declaration without a family is not one.
    try testing.expectEqual(700, b.blocks[3].style.font_weight);
}

test "baselines, container-type, box-decoration-break and text-autospace" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p>",
        \\p { dominant-baseline: central; alignment-baseline: text-top; box-decoration-break: clone; container-type: inline-size; text-autospace: no-autospace; interpolate-size: allow-keywords }
        \\p { container-type: bogus; text-autospace: ideograph-alpha extra }
    );
    defer b.deinit();
    const s = b.blocks[0].style;
    try testing.expectEqual(.central, s.typography.dominant_baseline);
    try testing.expectEqual(.text_top, s.box.alignment_baseline);
    try testing.expectEqual(.clone, s.box.box_decoration_break);
    try testing.expectEqual(.inline_size, s.box.container_type);
    try testing.expectEqual(.no_autospace, s.typography.text_autospace);
    try testing.expectEqual(.allow_keywords, s.box.interpolate_size);
}

test "transforms, filters, transitions, animations and containment are read" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p><p>b</p><p>c</p>",
        \\p:nth-child(1) { transform: translate(10px, 20px) rotate(45deg); transform: wobble(1); filter: blur(2px); will-change: transform, opacity; contain: layout paint; cursor: url(a.cur) 1 2, pointer; font-palette: --brand }
        \\p:nth-child(2) { transition: opacity 1s ease-in 0.5s, transform 2s; animation: spin 3s linear infinite alternate; container: sidebar / inline-size; margin-trim: block-start }
        \\p:nth-child(3) { transition: 1s 2s 3s; animation: bogus bogus2 1s; container: a b / size; rotate: x 45deg; scale: 2 }
    );
    defer b.deinit();
    const one = b.blocks[0].style;
    // The invalid declaration is dropped, so the earlier one stands.
    try testing.expectEqualStrings("translate(10px, 20px) rotate(45deg)", one.box.transform);
    try testing.expectEqualStrings("blur(2px)", one.box.filter);
    try testing.expectEqualStrings("transform, opacity", one.box.will_change);
    try testing.expectEqualStrings("layout paint", one.box.contain);
    try testing.expectEqualStrings("url(a.cur) 1 2, pointer", one.typography.cursor);
    try testing.expectEqualStrings("--brand", one.typography.font_palette);
    const two = b.blocks[1].style;
    try testing.expectEqualStrings("opacity,transform", two.box.transition_property);
    try testing.expectEqualStrings("1s,2s", two.box.transition_duration);
    try testing.expectEqualStrings("ease-in,ease", two.box.transition_timing_function);
    try testing.expectEqualStrings("0.5s,0s", two.box.transition_delay);
    try testing.expectEqualStrings("spin", two.box.animation_name);
    try testing.expectEqualStrings("infinite", two.box.animation_iteration_count);
    try testing.expectEqualStrings("alternate", two.box.animation_direction);
    try testing.expectEqualStrings("sidebar", two.box.container_name);
    try testing.expectEqual(.inline_size, two.box.container_type);
    try testing.expectEqualStrings("block-start", two.box.margin_trim);
    const three = b.blocks[2].style;
    // Three times, or two names, are more than a layer holds.
    try testing.expectEqualStrings("", three.box.transition_property);
    try testing.expectEqualStrings("", three.box.animation_name);
    try testing.expectEqualStrings("a b", three.box.container_name);
    try testing.expectEqual(.size, three.box.container_type);
    try testing.expectEqualStrings("x 45deg", three.box.rotate);
    try testing.expectEqualStrings("2", three.box.scale);
}

test "font-face unicode-range, font-stretch and local()" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p>",
        \\@font-face { font-family: F; unicode-range: U+0-7F, U+4E00-9FFF, U+3??; font-stretch: 75% 125%; src: local(Helvetica), local("Fira Sans"), url(i.png) }
        \\@font-face { font-family: F; unicode-range: U+80-FF; src: url(t.css) }
        \\@font-face { font-family: G; unicode-range: bogus; font-stretch: wide; src: url(i.png) }
        \\p { font-family: F }
    );
    defer b.deinit();
    try testing.expectEqual(3, b.fonts.len);
    const f = b.fonts[0];
    try testing.expectEqual(3, f.unicode_ranges.len);
    try testing.expectEqual(@as(u32, 0x4E00), f.unicode_ranges[1][0]);
    try testing.expectEqual(@as(u32, 0x3FF), f.unicode_ranges[2][1]);
    try testing.expectEqual(75, f.stretch_min);
    try testing.expectEqual(125, f.stretch_max);
    try testing.expectEqual(2, f.locals.len);
    try testing.expectEqualStrings("Fira Sans", f.locals[1]);
    try testing.expect(f.covers('a'));
    try testing.expect(!f.covers(0xE9));
    // A range or width that is not valid is ignored.
    try testing.expectEqual(0, b.fonts[2].unicode_ranges.len);
    try testing.expectEqual(100, b.fonts[2].stretch_min);
}

test "@page margin boxes" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>", "<p>a</p>",
        \\@page { margin: 2cm; @top-center { content: "Title"; color: red; font-size: 9pt }
        \\  @bottom-right { content: "Page " counter(page) " of " counter(pages); text-align: right }
        \\  @bottom-left-corner { background: #eee } @sideways { content: "no" } @top-left { } }
        \\@page :first { @top-center { content: none } }
    );
    defer b.deinit();
    try testing.expectEqual(2, b.pages.len);
    try testing.expectEqual(4, b.page_boxes.len);
    try testing.expectEqual(.top_center, b.page_boxes[0].kind);
    try testing.expectEqualStrings("\"Title\"", b.page_boxes[0].content);
    try testing.expect(b.page_boxes[0].style.color.?.r == 255);
    try testing.expectEqual(.bottom_right, b.page_boxes[1].kind);
    try testing.expectEqualStrings("\"Page \" counter(page) \" of \" counter(pages)", b.page_boxes[1].content);
    try testing.expectEqual(.bottom_left_corner, b.page_boxes[2].kind);
    try testing.expect(b.page_boxes[2].style.box.background_color != null);
    try testing.expectEqual(1, b.page_boxes[3].page);
}

test "values a shorthand makes outlive the shorthand" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>",
        \\<div class="a">a</div><div class="b">b</div><div class="c">c</div><div class="d">d</div>
    , "div { border: 1px solid } .a { flex: auto } .b { flex: 3 } .c { flex: 10px; flex-flow: column; white-space: preserve; text-wrap: balance; background: url(i.png) } .d { flex: none }");
    defer b.deinit();
    var found: usize = 0;
    for (b.containers) |c| {
        if (c.box.flex_grow == 0 and c.box.flex_shrink == 0) found += 1;
        if (c.box.flex_grow == 3) {
            try testing.expectEqual(1, c.box.flex_shrink);
            try testing.expectEqual(0, c.box.flex_basis.?.percent);
            found += 1;
        }
        if (c.box.flex_grow == 1 and c.box.flex_direction == .column) found += 1;
    }
    try testing.expectEqual(3, found);
}

fn nestedBook(failed: *bool) void {
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(testing.allocator);
    for (0..200) |_| body.appendSlice(testing.allocator, "<div style='flex: 1'>") catch return;
    body.appendSlice(testing.allocator, "<p class='q'>deep</p>") catch return;
    for (0..200) |_| body.appendSlice(testing.allocator, "</div>") catch return;
    var b = blocksOf("<link rel='stylesheet' href='s.css'/>", body.items, ".q::first-letter { color: red } div::before { content: 'x' }") catch {
        failed.* = true;
        return;
    };
    b.deinit();
}

test "deeply nested elements fit an ordinary thread's stack" {
    var failed = false;
    const thread = try std.Thread.spawn(.{ .stack_size = 8 << 20 }, nestedBook, .{&failed});
    thread.join();
    try testing.expect(!failed);
}

test "container style queries" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>",
        \\<div class="card warm"><div><p>one</p></div></div>
        \\<div class="card cold"><div><p>two</p></div></div>
        \\<p>three</p>
    ,
        \\.card { container-name: card other; }
        \\.warm { --tone: warm; --big: 1 }
        \\.cold { --tone: cold }
        \\@container style(--tone: warm) { p { font-weight: bold } }
        \\@container card style(--tone: cold) { p { font-style: italic } }
        \\@container card style(--big) { p { text-align: center } }
        \\@container not style(--big) { p { text-align: right } }
        \\@container nowhere { p { color: red } }
        \\@container card (width > 1px), style(--nothing) { p { color: red } }
        \\@container not (width > 1px) { p { color: red } }
        \\@container style((--tone: warm) and (--big: 1)) { @container card { p { text-indent: 2em } } }
        \\@container style(font-weight: bold) { p { color: red } }
        \\@container style(--tone: warm) or { p { color: red } }
    );
    defer b.deinit();
    var checked: usize = 0;
    for (b.blocks) |block| {
        const text = b.text[block.start..block.end];
        const warm = std.mem.eql(u8, text, "one");
        const cold = std.mem.eql(u8, text, "two");
        try testing.expectEqual(warm, block.runs[0].bold);
        try testing.expectEqual(cold, block.runs[0].italic);
        try testing.expectEqual(null, block.runs[0].color);
        try testing.expectEqual(@as(blocks.style.Align, if (warm) .center else .right), block.style.text_align);
        try testing.expectEqual(@as(f32, if (warm) 2 else 0), block.style.text_indent.em);
        checked += 1;
    }
    try testing.expectEqual(3, checked);
}

test "mask layers" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>",
        \\<div class="a">a</div><div class="b">b</div>
    ,
        \\.a { border: 1px solid; mask: url(m.svg#x) center / contain no-repeat content-box, linear-gradient(black, transparent) no-clip padding-box subtract luminance }
        \\.b { border: 1px solid; mask-image: url(n.png); mask: url(m.png) wibble; mask-mode: alpha }
    );
    defer b.deinit();
    var found: usize = 0;
    for (b.containers) |c| {
        if (c.box.mask_image.len == 2) {
            try testing.expectEqualStrings("content-box,padding-box", c.box.mask_origin);
            try testing.expectEqualStrings("content-box,no-clip", c.box.mask_clip);
            try testing.expectEqualStrings("add,subtract", c.box.mask_composite);
            try testing.expectEqualStrings("match-source,luminance", c.box.mask_mode);
            try testing.expectEqual(2, c.box.mask_position.len);
            try testing.expectEqual(2, c.box.mask_size.len);
            try testing.expectEqual(2, c.box.mask_repeat.len);
            found += 1;
        } else if (c.box.mask_image.len == 1) {
            try testing.expectEqualStrings("alpha", c.box.mask_mode);
            found += 1;
        }
    }
    try testing.expectEqual(2, found);
}

test "default sheet, and values that are not values" {
    var b = try blocksOf("<link rel='stylesheet' href='s.css'/>",
        \\<ul>a<ul>b</ul></ul>
        \\<h2><strong>c</strong></h2>
        \\<pre> d  e</pre>
        \\<p class="c">f</p>
        \\<p class="v">g</p>
        \\<audio src="a.mp3">hidden</audio>
    ,
        \\pre { white-space: pre-wrap; white-space: -moz-pre-wrap }
        \\.c { text-align: center; text-align: -moz-center }
        \\.v { writing-mode: vertical-rl }
    );
    defer b.deinit();
    try testing.expectEqual(6, b.blocks.len);
    try testing.expectEqual(1, b.blocks[0].style.margin_top.em);
    try testing.expectEqual(0, b.blocks[1].style.margin_top.em);
    try testing.expect(b.blocks[2].runs[0].bold);
    try testing.expectEqualStrings(" d  e", textOf(&b, 3));
    try testing.expectEqual(.center, b.blocks[4].style.text_align);
    // In vertical text the margins of a paragraph are at its sides.
    try testing.expectEqual(1, b.blocks[5].style.margin_right.em);
    try testing.expectEqual(0, b.blocks[5].style.margin_top.em);
}
