// SPDX-License-Identifier: GPL-2.0-or-later
//! Content documents (XHTML and SVG): the parsed tree, what it refers to, and
//! its plain text.
//!
//! References:
//! - EPUB 3.3 §6 (XHTML and SVG content documents).
//! - HTML Living Standard (which attributes hold URLs); SVG 2 (`href`, and the
//!   older `xlink:href`).
//!
//! Documents are parsed as XML, as EPUB requires; there is no HTML error
//! recovery. XHTML named entities (`&nbsp;`) are accepted because EPUB 2's
//! XHTML 1.1 documents use them.
//!
//! URLs inside CSS are collected from `<style>` elements and `style`
//! attributes, and from style sheet files with `parseStylesheet`.
//!
//! Not collected: `srcset`.

const std = @import("std");
const mem = std.mem;
const Io = std.Io;

const diagnostics = @import("../../diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("../../limits.zig").Limits;
const xmldoc = @import("../../xmldoc.zig");
const package = @import("package.zig");
const css = @import("../../css/parser.zig");
const css_references = @import("../../css/references.zig");

pub const xhtml_ns = "http://www.w3.org/1999/xhtml";
pub const svg_ns = "http://www.w3.org/2000/svg";
const xlink_ns = "http://www.w3.org/1999/xlink";

pub const ReferenceKind = enum {
    /// `a` or `area`: somewhere the reader can go.
    link,
    image,
    /// `link rel=stylesheet`, or CSS `@import`.
    stylesheet,
    /// A CSS `url()`: a font, a background image and so on.
    css_url,
    /// `audio`, `video`, `source`, `track`.
    media,
    script,
    /// Other `link` relations, `iframe`, `embed`, `object`, SVG `use`.
    other,
};

pub const Reference = struct {
    kind: ReferenceKind,
    /// As written.
    href: []const u8,
    /// Resolved against the document's directory. A bare `#fragment` is the
    /// document itself. Whether an archive path exists is not checked here.
    location: package.Location,
    /// After `#`, as written; "" if none.
    fragment: []const u8,
};

/// A parsed content document. Owns its tree and reference list.
pub const Content = struct {
    arena: std.heap.ArenaAllocator,
    document: xmldoc.Document,
    /// `head/title` with white space collapsed; "" if none.
    title: []const u8,
    /// In document order.
    references: []const Reference,

    pub fn deinit(c: *Content) void {
        c.document.deinit();
        c.arena.deinit();
        c.* = undefined;
    }

    /// Writes the readable text: the `body` (or the whole of an SVG document)
    /// without scripts and styles, white space collapsed except in `pre`, one
    /// line per block, and images replaced by their `alt` text. This follows
    /// the markup only; CSS that hides or reorders text is not applied. `gpa`
    /// is for temporary storage.
    pub fn writeText(c: *const Content, gpa: mem.Allocator, w: *Io.Writer) (Io.Writer.Error || mem.Allocator.Error)!void {
        const root = c.document.root;
        const start = root.childNs(xhtml_ns, "body") orelse root;
        var text: Text = .{ .w = w };

        // An explicit stack: `Limits.max_xml_depth` can be raised.
        const Frame = struct { rest: []const @TypeOf(start.children[0]), block: bool, pre: bool };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(gpa);
        var frame: Frame = .{ .rest = start.children, .block = false, .pre = false };
        while (true) {
            if (frame.rest.len == 0) {
                if (frame.block) text.newline();
                frame = stack.pop() orelse return;
                continue;
            }
            const node = frame.rest[0];
            frame.rest = frame.rest[1..];
            switch (node) {
                .text, .cdata => |t| try text.add(t, frame.pre),
                .element => |e| {
                    const name = e.name.local;
                    if (oneOf(name, &.{ "script", "style" })) continue;
                    const html = mem.eql(u8, e.name.uri, xhtml_ns);
                    if (html and mem.eql(u8, name, "br")) text.newline();
                    if (html and mem.eql(u8, name, "img")) try text.add(e.attr("alt") orelse "", false);
                    const block = oneOf(name, &block_elements);
                    if (block) text.newline();
                    try stack.append(gpa, frame);
                    frame = .{ .rest = e.children, .block = block, .pre = frame.pre or (html and mem.eql(u8, name, "pre")) };
                },
                else => {},
            }
        }
    }
};

const block_elements = [_][]const u8{
    "address", "article", "aside",      "blockquote", "caption", "dd",   "details", "dialog", "div",
    "dl",      "dt",      "figcaption", "figure",     "footer",  "h1",   "h2",      "h3",     "h4",
    "h5",      "h6",      "header",     "hr",         "li",      "main", "nav",     "ol",     "p",
    "pre",     "section", "summary",    "table",      "td",      "th",   "tr",      "ul",
};

fn oneOf(name: []const u8, set: []const []const u8) bool {
    for (set) |s| if (mem.eql(u8, name, s)) return true;
    return false;
}

/// Holds back white space until there is something to separate.
const Text = struct {
    w: *Io.Writer,
    written: bool = false,
    pending: enum { none, space, newline } = .none,

    fn newline(t: *Text) void {
        t.pending = .newline;
    }

    fn add(t: *Text, s: []const u8, pre: bool) Io.Writer.Error!void {
        for (s) |ch| {
            const white = ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n';
            if (white and !pre) {
                if (t.pending == .none) t.pending = .space;
                continue;
            }
            if (t.written) switch (t.pending) {
                .none => {},
                .space => try t.w.writeByte(' '),
                .newline => try t.w.writeByte('\n'),
            };
            t.pending = .none;
            t.written = true;
            try t.w.writeByte(ch);
        }
    }
};

/// Parses `bytes`, the content document found at archive path `path`.
pub fn parse(gpa: mem.Allocator, bytes: []const u8, path: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Content {
    var document = try xmldoc.parseWith(gpa, bytes, path, limits, .{ .xhtml_entities = true }, diag);
    errdefer document.deinit();
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    const base = if (mem.lastIndexOfScalar(u8, path, '/')) |i| path[0..i] else "";
    const own_path = try a.dupe(u8, path);
    var references: std.ArrayList(Reference) = .empty;

    var stack: std.ArrayList(*const xmldoc.Element) = .empty;
    try stack.append(a, document.root);
    while (stack.pop()) |el| {
        var found: [2]?struct { ReferenceKind, []const u8 } = .{ null, null };
        const name = el.name.local;
        if (mem.eql(u8, el.name.uri, xhtml_ns)) {
            if (oneOf(name, &.{ "a", "area" })) {
                if (el.attr("href")) |v| found[0] = .{ .link, v };
            } else if (mem.eql(u8, name, "img")) {
                if (el.attr("src")) |v| found[0] = .{ .image, v };
            } else if (mem.eql(u8, name, "link")) {
                if (el.attr("href")) |v| found[0] = .{ if (isStylesheet(el.attr("rel") orelse "")) .stylesheet else .other, v };
            } else if (mem.eql(u8, name, "script")) {
                if (el.attr("src")) |v| found[0] = .{ .script, v };
            } else if (oneOf(name, &.{ "audio", "video", "source", "track" })) {
                if (el.attr("src")) |v| found[0] = .{ .media, v };
                if (el.attr("poster")) |v| found[1] = .{ .image, v };
            } else if (oneOf(name, &.{ "iframe", "embed" })) {
                if (el.attr("src")) |v| found[0] = .{ .other, v };
            } else if (mem.eql(u8, name, "object")) {
                if (el.attr("data")) |v| found[0] = .{ .other, v };
            }
        } else if (mem.eql(u8, el.name.uri, svg_ns)) {
            const kind: ?ReferenceKind = if (mem.eql(u8, name, "a")) .link else if (mem.eql(u8, name, "image")) .image else if (mem.eql(u8, name, "use")) .other else null;
            if (kind) |k| if (el.attr("href") orelse el.attrNs(xlink_ns, "href")) |v| {
                found[0] = .{ k, v };
            };
        }
        for (found) |maybe| {
            const kind, const value = maybe orelse continue;
            try references.append(a, try reference(a, kind, base, own_path, value));
        }
        if (el.attr("style")) |style| {
            var block = try css.parse(.block_contents, gpa, style, path, limits, diag);
            defer block.deinit();
            var urls: css_references.List = .empty;
            try css_references.fromItems(a, &urls, block.value);
            try appendCss(a, &references, urls.items, base, own_path);
        }
        if (mem.eql(u8, name, "style") and (mem.eql(u8, el.name.uri, xhtml_ns) or mem.eql(u8, el.name.uri, svg_ns))) {
            const text = try el.textContent(a);
            var sheet = try css.parse(.stylesheet, gpa, text, path, limits, diag);
            defer sheet.deinit();
            var urls: css_references.List = .empty;
            try css_references.fromRules(a, &urls, sheet.value);
            try appendCss(a, &references, urls.items, base, own_path);
        }
        // Pushed last child first, so they are visited in document order.
        var i = el.children.len;
        while (i > 0) {
            i -= 1;
            if (el.children[i] == .element) try stack.append(a, el.children[i].element);
        }
    }

    var title: []const u8 = "";
    if (document.root.childNs(xhtml_ns, "head")) |head| if (head.childNs(xhtml_ns, "title")) |t| {
        var out: Io.Writer.Allocating = .init(a);
        var text: Text = .{ .w = &out.writer };
        const raw = try t.textContent(a);
        text.add(raw, false) catch return error.OutOfMemory;
        title = out.written();
    };

    return .{ .arena = arena, .document = document, .title = title, .references = references.items };
}

/// The references of a style sheet file. Owns its list.
pub const Stylesheet = struct {
    arena: std.heap.ArenaAllocator,
    /// `stylesheet` for `@import`, `css_url` for `url()`.
    references: []const Reference,

    pub fn deinit(s: *Stylesheet) void {
        s.arena.deinit();
        s.* = undefined;
    }
};

/// Reads the style sheet at archive path `path` and resolves what it refers
/// to against its own directory.
pub fn parseStylesheet(gpa: mem.Allocator, bytes: []const u8, path: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Stylesheet {
    var sheet = try css.parse(.stylesheet, gpa, bytes, path, limits, diag);
    defer sheet.deinit();
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var urls: css_references.List = .empty;
    try css_references.fromRules(a, &urls, sheet.value);
    var references: std.ArrayList(Reference) = .empty;
    const base = if (mem.lastIndexOfScalar(u8, path, '/')) |i| path[0..i] else "";
    try appendCss(a, &references, urls.items, base, try a.dupe(u8, path));
    return .{ .arena = arena, .references = references.items };
}

fn appendCss(a: mem.Allocator, list: *std.ArrayList(Reference), urls: []const css_references.Url, base: []const u8, own_path: []const u8) mem.Allocator.Error!void {
    for (urls) |u| try list.append(a, try reference(a, if (u.kind == .import) .stylesheet else .css_url, base, own_path, u.text));
}

/// `value` is copied. An empty value or a bare fragment is the source itself.
fn reference(a: mem.Allocator, kind: ReferenceKind, base: []const u8, own_path: []const u8, value: []const u8) mem.Allocator.Error!Reference {
    const href = try a.dupe(u8, mem.trim(u8, value, " \t\r\n"));
    const hash = mem.indexOfScalar(u8, href, '#');
    return .{
        .kind = kind,
        .href = href,
        .location = if (href.len == 0 or href[0] == '#') .{ .archive = own_path } else try package.resolveHref(a, base, href),
        .fragment = if (hash) |i| href[i + 1 ..] else "",
    };
}

fn isStylesheet(rel: []const u8) bool {
    var it = mem.tokenizeAny(u8, rel, " \t\r\n");
    while (it.next()) |token| if (std.ascii.eqlIgnoreCase(token, "stylesheet")) return true;
    return false;
}

const testing = std.testing;

const sample =
    \\<html xmlns="http://www.w3.org/1999/xhtml" xmlns:svg="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink">
    \\<head><title>  A
    \\ title </title><link rel="Stylesheet" href="../css/a.css"/><style>p{}</style></head>
    \\<body>
    \\  <h1>One</h1>
    \\  <p>Two&nbsp;<em>three</em>
    \\     four<br/>five <a href="#x">six</a> <a href="b.xhtml#y">seven</a></p>
    \\  <script src="s.js">var hidden;</script>
    \\  <img src="http://example.com/i.png" alt="eight"/>
    \\  <svg:svg><svg:image xlink:href="i.svg"/></svg:svg>
    \\  <pre>a  b
    \\c</pre>
    \\</body></html>
;

test "title, references and text" {
    var c = try parse(testing.allocator, sample, "OEBPS/text/a.xhtml", .{}, null);
    defer c.deinit();
    try testing.expectEqualStrings("A title", c.title);

    const want = [_]struct { ReferenceKind, ?[]const u8, []const u8 }{
        .{ .stylesheet, "OEBPS/css/a.css", "" },
        .{ .link, "OEBPS/text/a.xhtml", "x" },
        .{ .link, "OEBPS/text/b.xhtml", "y" },
        .{ .script, "OEBPS/text/s.js", "" },
        .{ .image, null, "" },
        .{ .image, "OEBPS/text/i.svg", "" },
    };
    try testing.expectEqual(want.len, c.references.len);
    for (want, c.references) |w, got| {
        try testing.expectEqual(w[0], got.kind);
        if (w[1]) |p| try testing.expectEqualStrings(p, got.location.archive) else try testing.expect(got.location == .remote);
        try testing.expectEqualStrings(w[2], got.fragment);
    }

    var out: Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try c.writeText(testing.allocator, &out.writer);
    try testing.expectEqualStrings("One\nTwo\u{a0}three four\nfive six seven\neight\na  b\nc", out.written());
}

test "URLs in style elements, style attributes and style sheet files" {
    const doc = "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>@import 'a.css'; p { b: url(i.png) }</style></head><body style='x: url(&quot;../j.png&quot;)'/></html>";
    var c = try parse(testing.allocator, doc, "OEBPS/text/a.xhtml", .{}, null);
    defer c.deinit();
    const want = [_]struct { ReferenceKind, []const u8 }{
        .{ .stylesheet, "OEBPS/text/a.css" },
        .{ .css_url, "OEBPS/text/i.png" },
        .{ .css_url, "OEBPS/j.png" },
    };
    try testing.expectEqual(want.len, c.references.len);
    for (want, c.references) |w, got| {
        try testing.expectEqual(w[0], got.kind);
        try testing.expectEqualStrings(w[1], got.location.archive);
    }

    var sheet = try parseStylesheet(testing.allocator, "@font-face { src: url(../fonts/f.otf#x), url(data:font/otf;base64,AA) }", "OEBPS/css/s.css", .{}, null);
    defer sheet.deinit();
    try testing.expectEqualStrings("OEBPS/fonts/f.otf", sheet.references[0].location.archive);
    try testing.expectEqualStrings("x", sheet.references[0].fragment);
    try testing.expect(sheet.references[1].location == .remote);
}

test "malformed documents are errors; out of memory leaks nothing" {
    var d: Diagnostic = .{};
    try testing.expectError(error.MalformedDocument, parse(testing.allocator, "<html><p></html>", "a.xhtml", .{}, &d));
    var i: usize = 0;
    while (true) : (i += 1) {
        var fa = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = i });
        if (parse(fa.allocator(), sample, "a.xhtml", .{}, null)) |ok| {
            var c = ok;
            c.deinit();
            break;
        } else |err| try testing.expectEqual(error.OutOfMemory, err);
    }
}
