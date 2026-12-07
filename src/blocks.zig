// SPDX-License-Identifier: GPL-2.0-or-later
//! A content document as a flat list of blocks with computed styles (decision
//! 0007), the same for every format. `Publication.blocks` is the way in.
//!
//! Positions are byte offsets into `Blocks.text`. Blocks are separated there
//! by a line feed that belongs to none of them. The only control characters in
//! it are line feeds, and tabs between table cells and in preformatted text.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("limits.zig").Limits;
const xmldoc = @import("xmldoc.zig");
const shown = @import("text.zig");
const content = @import("formats/epub/content.zig");
const css = @import("css/parser.zig");
const css_references = @import("css/references.zig");
pub const style = @import("style/style.zig");
const publication = @import("publication.zig");
const Publication = publication.Publication;
const Target = publication.Target;

pub const Link = union(enum) {
    target: Target,
    /// `http`, `https` or `mailto`.
    url: []const u8,
};

/// A stretch of a block's text that looks one way and leads one place. Runs
/// cover their block without gaps.
pub const Run = struct {
    start: u32,
    end: u32,
    bold: bool,
    italic: bool,
    /// Computer code, to be set in a fixed-width face.
    code: bool,
    /// In ems of the reader's base size.
    font_size: f32,
    /// The first family asked for; "" for the reader's.
    font_family: []const u8,
    color: ?style.Color,
    link: ?Link,
};

pub const Kind = enum { paragraph, heading, list_item, pre, table_row, image, rule };

pub const Image = struct {
    /// Null for a picture the publication does not hold.
    resource: ?u32,
    alt: []const u8,
    /// Pixels, where the markup says.
    width: ?u32,
    height: ?u32,
};

pub const Block = struct {
    kind: Kind,
    /// The block's text is `text[start..end]`.
    start: u32,
    end: u32,
    /// 1 to 6 for a heading; for anything in a list, how deep, from 1.
    level: u8,
    /// The number of an item of an ordered list.
    ordinal: ?u32,
    quote_depth: u8,
    /// The rest of a block that an image interrupted.
    continued: bool,
    /// Of the element that made the block. Side margins in ems include those
    /// of the elements around it. A page break is always `break_before`.
    style: style.Computed,
    image: ?Image,
    runs: []const Run,
};

pub const Anchor = struct { id: []const u8, offset: u32 };

pub const Blocks = struct {
    arena: std.heap.ArenaAllocator,
    text: []const u8,
    blocks: []const Block,
    /// Every id of the document, in order.
    anchors: []const Anchor,

    pub fn deinit(b: *Blocks) void {
        b.arena.deinit();
        b.* = undefined;
    }

    /// Where a link's or contents entry's fragment is.
    pub fn anchor(b: *const Blocks, id: []const u8) ?u32 {
        for (b.anchors) |a| if (mem.eql(u8, a.id, id)) return a.offset;
        return null;
    }

    /// The last block that starts at or before `offset`.
    pub fn blockAt(b: *const Blocks, offset: u32) ?usize {
        var low: usize = 0;
        var high: usize = b.blocks.len;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (b.blocks[middle].start <= offset) low = middle + 1 else high = middle;
        }
        return if (low == 0) null else low - 1;
    }
};

const xlink_ns = "http://www.w3.org/1999/xlink";
const mathml_ns = "http://www.w3.org/1998/Math/MathML";
/// Elements nested deeper are left out; only a raised XML limit reaches it.
const max_depth = 512;
const max_sheets = 64;
const max_sheet_bytes = 16 * 1024 * 1024;
const OOM = mem.Allocator.Error;

pub fn build(gpa: mem.Allocator, p: *Publication, resource: u32, diag: ?*Diagnostic) Error!Blocks {
    if (resource >= p.resources.len) {
        Diagnostic.report(diag, .zip_entry_not_found, "", null);
        return error.EntryNotFound;
    }
    const r = p.resources[resource];
    if (!mem.eql(u8, r.media_type, "application/xhtml+xml") and !mem.eql(u8, r.media_type, "application/x-dtbook+xml") and !mem.eql(u8, r.media_type, "text/html")) {
        Diagnostic.report(diag, .epub_not_content_document, r.path, null);
        return error.Unsupported;
    }
    const limits = p.openLimits();
    const bytes = try p.read(gpa, resource, diag);
    defer gpa.free(bytes);
    var parsed = try content.parse(gpa, bytes, r.path, limits, diag);
    defer parsed.deinit();

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();

    var b: Builder = .{
        .a = arena.allocator(),
        .gpa = gpa,
        .temp = scratch.allocator(),
        .p = p,
        .resource = resource,
        .sheets = try style.Sheets.init(scratch.allocator(), limits),
        .mobi = p.source == .mobi,
    };
    try b.collectSheets(parsed.document.root, 0);
    const root: style.selector.Node = .{ .element = parsed.document.root, .parent = null, .before = &.{} };
    try b.element(&root, .{ .computed = .{} }, 0);
    try b.close();
    try b.placeAnchors();

    return .{ .arena = arena, .text = b.text.items, .blocks = b.blocks.items, .anchors = b.anchors.items };
}

/// What the blocks made inside an element are.
const Shape = struct {
    kind: Kind = .paragraph,
    level: u8 = 0,
    ordinal: ?u32 = null,
    style: style.Computed = .{ .display = .block },
    /// Set once a block of this shape has been made.
    made: ?*bool = null,
    interrupted: ?*bool = null,
};

const Counter = struct {
    next: u32 = 1,
    /// `<ol reversed>`.
    down: bool = false,
};

/// What an element hands to its children.
const Context = struct {
    computed: style.Computed,
    shape: Shape = .{},
    root_size: f32 = 1,
    quote_depth: u8 = 0,
    list_depth: u8 = 0,
    /// The numbering of the enclosing ordered list.
    number: ?*Counter = null,
    margin_left: f32 = 0,
    margin_right: f32 = 0,
    link: ?Link = null,
    code: bool = false,
    in_row: bool = false,
    /// DTBook's heading level.
    section: u8 = 0,
};

const Builder = struct {
    /// What is returned.
    a: mem.Allocator,
    gpa: mem.Allocator,
    /// Gone when the blocks are built.
    temp: mem.Allocator,
    p: *Publication,
    resource: u32,
    sheets: style.Sheets,
    mobi: bool,
    sheet_count: usize = 0,
    sheet_bytes: usize = 0,
    seen_sheets: std.AutoHashMapUnmanaged(u32, void) = .empty,

    text: std.ArrayList(u8) = .empty,
    blocks: std.ArrayList(Block) = .empty,
    anchors: std.ArrayList(Anchor) = .empty,
    /// Anchors waiting for the next thing in the text.
    waiting: usize = 0,
    open: ?Block = null,
    runs: std.ArrayList(Run) = .empty,
    space: bool = false,
    page_break: bool = false,
    families: std.StringHashMapUnmanaged([]const u8) = .empty,

    // -------------------------------------------------------- sheets

    fn collectSheets(b: *Builder, el: *const xmldoc.Element, depth: u32) OOM!void {
        if (depth > max_depth) return;
        const name = el.name.local;
        if (mem.eql(u8, name, "link")) {
            var words = mem.tokenizeAny(u8, el.attr("rel") orelse "", " \t\r\n");
            var sheet = false;
            while (words.next()) |word| {
                if (std.ascii.eqlIgnoreCase(word, "stylesheet")) sheet = true;
                if (std.ascii.eqlIgnoreCase(word, "alternate")) return;
            }
            if (sheet and forScreen(el.attr("media"))) {
                if (el.attr("href")) |href| try b.load(b.resource, href, 0);
            }
        } else if (mem.eql(u8, name, "style") and forScreen(el.attr("media"))) {
            try b.addSheet(try el.textContent(b.temp), b.resource, 0);
        }
        var it = el.elements();
        while (it.next()) |child| try b.collectSheets(child, depth + 1);
    }

    fn forScreen(media: ?[]const u8) bool {
        var it = mem.tokenizeAny(u8, media orelse return true, " ,\t\r\n");
        var empty = true;
        while (it.next()) |word| {
            empty = false;
            if (std.ascii.eqlIgnoreCase(word, "all") or std.ascii.eqlIgnoreCase(word, "screen")) return true;
        }
        return empty;
    }

    fn load(b: *Builder, from: u32, href: []const u8, depth: u32) OOM!void {
        const target = b.p.resolve(from, href) orelse return;
        if ((try b.seen_sheets.getOrPut(b.temp, target.resource)).found_existing) return;
        const bytes = b.p.read(b.gpa, target.resource, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // A sheet that cannot be read styles nothing.
            else => return,
        };
        defer b.gpa.free(bytes);
        try b.addSheet(try b.temp.dupe(u8, bytes), target.resource, depth);
    }

    /// Imports first, then the sheet itself.
    fn addSheet(b: *Builder, bytes: []const u8, resource: u32, depth: u32) OOM!void {
        if (b.sheet_count >= max_sheets or bytes.len > max_sheet_bytes - b.sheet_bytes) return;
        b.sheet_count += 1;
        b.sheet_bytes += bytes.len;
        if (depth < 8 and std.ascii.findIgnoreCase(bytes, "@import") != null) {
            if (css.parse(.stylesheet, b.temp, bytes, "", b.sheets.limits, null)) |sheet| {
                var urls: css_references.List = .empty;
                try css_references.fromRules(b.temp, &urls, sheet.value);
                for (urls.items) |url| if (url.kind == .import) try b.load(resource, url.text, depth + 1);
            } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        }
        try b.sheets.addAuthor(bytes);
    }

    /// What HTML's old presentation attributes ask for, as declarations.
    fn hints(b: *Builder, el: *const xmldoc.Element) OOM![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        const name = el.name.local;
        if (el.attr("align")) |v| for ([_][]const u8{ "left", "right", "center", "justify" }) |known| {
            if (std.ascii.eqlIgnoreCase(v, known)) try out.print(b.temp, "text-align:{s};", .{known});
        };
        if (mem.eql(u8, name, "font")) {
            if (el.attr("color")) |v| if (plain(v, "#")) try out.print(b.temp, "color:{s};", .{v});
            if (el.attr("face")) |v| if (plain(v, " -")) try out.print(b.temp, "font-family:\"{s}\";", .{v});
            if (el.attr("size")) |v| {
                // HTML: 1 to 7, or relative to 3.
                const sizes = [_][]const u8{ "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large" };
                var n: i32 = std.fmt.parseInt(i8, v, 10) catch 3;
                if (v.len != 0 and (v[0] == '+' or v[0] == '-')) n += 3;
                try out.print(b.temp, "font-size:{s};", .{sizes[@intCast(std.math.clamp(n, 1, 7) - 1)]});
            }
        }
        // MOBI's meaning for these on a paragraph (MobileRead wiki).
        if (b.mobi and (mem.eql(u8, name, "p") or mem.eql(u8, name, "div"))) {
            if (el.attr("width")) |v| if (plain(v, ".%-")) try out.print(b.temp, "text-indent:{s};", .{v});
            if (el.attr("height")) |v| if (plain(v, ".%-")) try out.print(b.temp, "margin-top:{s};", .{v});
        }
        return out.items;
    }

    /// Letters, digits and `also`: nothing that could end a declaration.
    fn plain(v: []const u8, also: []const u8) bool {
        if (v.len == 0 or v.len > 64) return false;
        for (v) |c| if (!std.ascii.isAlphanumeric(c) and mem.indexOfScalar(u8, also, c) == null) return false;
        return true;
    }

    // ---------------------------------------------------------- walk

    fn element(b: *Builder, node: *const style.selector.Node, outer: Context, depth: u32) OOM!void {
        const el = node.element;
        const name = el.name.local;
        var computed = try b.sheets.compute(b.temp, node, outer.computed, outer.root_size, try b.hints(el));
        const dtbook = mem.eql(u8, el.name.uri, content.dtbook_ns);
        if (dtbook and computed.display == .@"inline" and isDtbookBlock(name)) computed.display = if (mem.eql(u8, name, "li")) .list_item else .block;

        if (el.attr("id") orelse el.attrNs(xmldoc.xml_namespace, "id")) |id| try b.addAnchor(id);
        if (mem.eql(u8, name, "a")) if (el.attr("name")) |id| try b.addAnchor(id);
        if (computed.display == .none or depth > max_depth) return b.hidden(el, 0);

        var in = outer;
        in.computed = computed;
        if (depth == 0) in.root_size = computed.font_size;

        if (el.name.is(content.svg_ns, "svg")) return b.svg(el, in, 0);
        if (el.name.is(mathml_ns, "math")) {
            const alt = el.attr("alttext") orelse try el.textContent(b.temp);
            return b.add(alt, in);
        }
        if (mem.eql(u8, name, "br")) return b.lineBreak();
        if (mem.eql(u8, name, "img")) {
            const alt = el.attr("alt") orelse "";
            if (in.in_row) return b.add(alt, in);
            return b.image(el.attr("src"), alt, el, in);
        }
        if (mem.eql(u8, name, "a")) {
            if (el.attr("href") orelse el.attrNs(xlink_ns, "href")) |href| in.link = try b.link(href);
        }
        if (mem.eql(u8, name, "code") or mem.eql(u8, name, "kbd") or mem.eql(u8, name, "samp") or mem.eql(u8, name, "tt")) in.code = true;
        if ((mem.eql(u8, name, "td") or mem.eql(u8, name, "th")) and in.in_row) try b.cell();

        var number: Counter = .{};
        if (mem.eql(u8, name, "ul") or mem.eql(u8, name, "ol") or (dtbook and mem.eql(u8, name, "list"))) {
            in.list_depth +|= 1;
            const ordered = mem.eql(u8, name, "ol") or (dtbook and mem.eql(u8, el.attr("type") orelse "", "ol"));
            if (ordered) {
                // HTML: a reversed list starts at the number of its items.
                number.down = el.attr("reversed") != null;
                if (number.down) {
                    var items = el.elements();
                    number.next = 0;
                    while (items.next()) |item| {
                        if (mem.eql(u8, item.name.local, "li")) number.next +|= 1;
                    }
                }
                if (el.attr("start")) |v| number.next = std.fmt.parseInt(u32, v, 10) catch number.next;
            }
            in.number = if (ordered) &number else null;
        }
        if (dtbook and mem.startsWith(u8, name, "level")) in.section +|= 1;

        const block = computed.display != .@"inline" and !in.in_row;
        var made = false;
        var interrupted = false;
        if (block) {
            try b.close();
            if (computed.break_before == .page) b.page_break = true;
            in.margin_left += switch (computed.margin_left) {
                .em => |e| e,
                .percent => 0,
            };
            in.margin_right += switch (computed.margin_right) {
                .em => |e| e,
                .percent => 0,
            };
            var shape: Shape = .{ .style = computed, .interrupted = &interrupted, .level = in.list_depth };
            if (computed.margin_left == .em) shape.style.margin_left = .{ .em = in.margin_left };
            if (computed.margin_right == .em) shape.style.margin_right = .{ .em = in.margin_right };
            if (headingLevel(name, dtbook, in.section)) |level| {
                shape.kind = .heading;
                shape.level = level;
            } else if (outer.shape.kind == .heading or outer.shape.kind == .pre) {
                shape.kind = outer.shape.kind;
                shape.level = outer.shape.level;
            } else if (computed.preformatted) {
                shape.kind = .pre;
            } else if (computed.display == .list_item) {
                shape.kind = .list_item;
                shape.made = &made;
                if (in.number) |n| {
                    if (el.attr("value")) |v| n.next = std.fmt.parseInt(u32, v, 10) catch n.next;
                    shape.ordinal = n.next;
                    n.next = if (n.down) n.next -| 1 else n.next +| 1;
                }
            } else if (outer.shape.kind == .list_item) {
                // The item's first block is the item.
                shape.kind = .list_item;
                shape.ordinal = outer.shape.ordinal;
                shape.made = outer.shape.made;
            }
            if (mem.eql(u8, name, "tr")) {
                shape.kind = .table_row;
                in.in_row = true;
            }
            if (mem.eql(u8, name, "blockquote")) in.quote_depth +|= 1;
            in.shape = shape;
        }
        if (mem.eql(u8, name, "hr")) return b.rule(in);

        var before: std.ArrayList(*const xmldoc.Element) = .empty;
        for (el.children) |child| switch (child) {
            .text, .cdata => |t| try b.add(t, in),
            .element => |e| {
                const next: style.selector.Node = .{ .element = e, .parent = node, .before = before.items };
                try b.element(&next, in, depth + 1);
                try before.append(b.temp, e);
            },
            else => {},
        };
        if (block) {
            try b.close();
            if (computed.break_after == .page) b.page_break = true;
        }
    }

    /// Ids inside what is not shown still lead to the place.
    fn hidden(b: *Builder, el: *const xmldoc.Element, depth: u32) OOM!void {
        if (depth > max_depth) return;
        var it = el.elements();
        while (it.next()) |child| {
            if (child.attr("id")) |id| try b.addAnchor(id);
            try b.hidden(child, depth + 1);
        }
    }

    /// The pictures and words of inline SVG, as in a cover or a fixed page.
    /// Each `text` element is a paragraph, in document order.
    fn svg(b: *Builder, el: *const xmldoc.Element, in: Context, depth: u32) OOM!void {
        if (depth > max_depth) return;
        var it = el.elements();
        while (it.next()) |child| {
            if (child.attr("id")) |id| try b.addAnchor(id);
            if (child.name.is(content.svg_ns, "image")) {
                try b.image(child.attr("href") orelse child.attrNs(xlink_ns, "href"), "", child, in);
            } else if (child.name.is(content.svg_ns, "text")) {
                var words = in;
                words.computed.preformatted = false;
                try b.close();
                try b.add(try child.textContent(b.temp), words);
                try b.close();
            } else try b.svg(child, in, depth + 1);
        }
    }

    fn headingLevel(name: []const u8, dtbook: bool, section: u8) ?u8 {
        if (name.len == 2 and name[0] == 'h' and name[1] >= '1' and name[1] <= '6') return name[1] - '0';
        if (dtbook and mem.eql(u8, name, "hd")) return @max(1, @min(section, 6));
        return null;
    }

    fn isDtbookBlock(name: []const u8) bool {
        for ([_][]const u8{
            "dtbook", "book",    "frontmatter", "bodymatter", "rearmatter", "level",    "level1",  "level2",    "level3",
            "level4", "level5",  "level6",      "p",          "list",       "li",       "hd",      "linegroup", "line",
            "note",   "sidebar", "prodnote",    "annotation", "doctitle",   "imggroup", "caption", "docauthor", "bridgehead",
            "poem",   "stanza",  "blockquote",  "epigraph",   "byline",     "dateline", "address", "table",     "tr",
        }) |block| if (mem.eql(u8, name, block)) return true;
        return false;
    }

    fn link(b: *Builder, href: []const u8) OOM!?Link {
        if (b.p.resolve(b.resource, href)) |target| {
            var t = target;
            t.fragment = try b.a.dupe(u8, target.fragment);
            return .{ .target = t };
        }
        for ([_][]const u8{ "http:", "https:", "mailto:" }) |scheme| {
            if (std.ascii.startsWithIgnoreCase(href, scheme)) return .{ .url = try b.a.dupe(u8, try shown.clean(b.temp, href, .one)) };
        }
        return null;
    }

    // -------------------------------------------------------- output

    fn addAnchor(b: *Builder, id: []const u8) OOM!void {
        try b.anchors.append(b.a, .{ .id = try b.a.dupe(u8, mem.trim(u8, id, " \t\r\n")), .offset = 0 });
        b.waiting += 1;
    }

    /// Gives the waiting anchors the current end of the text.
    fn placeAnchors(b: *Builder) OOM!void {
        for (b.anchors.items[b.anchors.items.len - b.waiting ..]) |*a| a.offset = @intCast(b.text.items.len);
        b.waiting = 0;
    }

    fn start(b: *Builder, in: Context, kind: Kind) OOM!Block {
        if (b.text.items.len != 0 or b.blocks.items.len != 0) try b.text.append(b.a, '\n');
        const shape = in.shape;
        var out: Block = .{
            .kind = kind,
            .start = @intCast(b.text.items.len),
            .end = 0,
            .level = shape.level,
            .ordinal = shape.ordinal,
            .quote_depth = in.quote_depth,
            .continued = if (shape.interrupted) |i| i.* else false,
            .style = shape.style,
            .image = null,
            .runs = &.{},
        };
        if (kind == .list_item) if (shape.made) |made| {
            if (made.*) {
                out.kind = .paragraph;
                out.ordinal = null;
            }
            made.* = true;
        };
        out.style.break_before = if (b.page_break) .page else if (shape.style.break_before == .page) .auto else shape.style.break_before;
        if (shape.style.break_after == .page) out.style.break_after = .auto;
        out.style.font_family = try b.family(out.style.font_family);
        b.page_break = false;
        if (shape.interrupted) |i| i.* = false;
        return out;
    }

    fn family(b: *Builder, name: []const u8) OOM![]const u8 {
        const slot = try b.families.getOrPut(b.temp, name);
        if (!slot.found_existing) {
            slot.value_ptr.* = try shown.clean(b.a, try b.a.dupe(u8, name), .one);
            slot.key_ptr.* = try b.temp.dupe(u8, name);
        }
        return slot.value_ptr.*;
    }

    fn close(b: *Builder) OOM!void {
        b.space = false;
        var block = b.open orelse return;
        b.open = null;
        // Line breaks at the end say nothing.
        while (b.text.items.len > block.start and b.text.items[b.text.items.len - 1] == '\n') _ = b.text.pop();
        block.end = @intCast(b.text.items.len);
        if (mem.trim(u8, b.text.items[block.start..], " \t\n").len == 0) {
            // Only white space, in preformatted text: no block after all.
            b.text.shrinkRetainingCapacity(block.start -| 1);
            // Offsets only grow, so just the last ones can be past the end.
            var i = b.anchors.items.len - b.waiting;
            while (i > 0 and b.anchors.items[i - 1].offset > b.text.items.len) : (i -= 1) {
                b.anchors.items[i - 1].offset = @intCast(b.text.items.len);
            }
            if (block.style.break_before == .page) b.page_break = true;
            b.runs.clearRetainingCapacity();
            return;
        }
        while (b.runs.items.len != 0 and b.runs.items[b.runs.items.len - 1].start >= block.end) _ = b.runs.pop();
        if (b.runs.items.len != 0) b.runs.items[b.runs.items.len - 1].end = block.end;
        block.runs = try b.a.dupe(Run, b.runs.items);
        b.runs.clearRetainingCapacity();
        try b.blocks.append(b.a, block);
    }

    fn add(b: *Builder, raw: []const u8, in: Context) OOM!void {
        // What is inside may be made visible again.
        if (in.computed.invisible) return;
        const keep = in.computed.preformatted;
        // One call has one style, so it is looked up once.
        var styled = false;
        var i: usize = 0;
        while (i < raw.len) {
            const cp = shown.decode(raw, &i);
            const white = cp == ' ' or cp == '\t' or cp == '\n' or cp == '\r';
            if (white and !keep) {
                b.space = true;
                continue;
            }
            if (shown.isControl(cp) and !(keep and (cp == '\t' or cp == '\n'))) continue;
            if (b.open == null) {
                // Blank lines before preformatted text are not part of it, but
                // the indentation of its first line is.
                if (cp == '\n' or cp == '\r') continue;
                b.open = try b.start(in, in.shape.kind);
                b.space = false;
            }
            try b.placeAnchorsBefore(b.space);
            if (b.space) {
                const last = if (b.text.items.len > b.open.?.start) b.text.items[b.text.items.len - 1] else '\n';
                if (last != '\n' and last != '\t' and last != ' ') {
                    // The space belongs to the run before it, unless that
                    // would stretch a link.
                    if (b.runs.items[b.runs.items.len - 1].link != null) try b.style_(in);
                    try b.text.append(b.a, ' ');
                    b.runs.items[b.runs.items.len - 1].end = @intCast(b.text.items.len);
                }
                b.space = false;
            }
            if (!styled) {
                try b.style_(in);
                styled = true;
            }
            var buffer: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &buffer) catch unreachable;
            try b.text.appendSlice(b.a, buffer[0..n]);
            b.runs.items[b.runs.items.len - 1].end = @intCast(b.text.items.len);
        }
    }

    /// Anchors go after the space that comes before the text they mark.
    fn placeAnchorsBefore(b: *Builder, space: bool) OOM!void {
        if (b.waiting == 0) return;
        const last = if (b.text.items.len > b.open.?.start) b.text.items[b.text.items.len - 1] else '\n';
        const offset: u32 = @intCast(b.text.items.len + @intFromBool(space and last != '\n' and last != '\t' and last != ' '));
        for (b.anchors.items[b.anchors.items.len - b.waiting ..]) |*a| a.offset = offset;
        b.waiting = 0;
    }

    /// Starts a run where the look or the link changes.
    fn style_(b: *Builder, in: Context) OOM!void {
        const c = in.computed;
        const run: Run = .{
            .start = @intCast(b.text.items.len),
            .end = @intCast(b.text.items.len),
            .bold = c.font_weight >= 600,
            .italic = c.italic,
            .code = in.code or std.ascii.findIgnoreCase(c.font_family, "mono") != null,
            .font_size = c.font_size,
            .font_family = try b.family(c.font_family),
            .color = c.color,
            .link = in.link,
        };
        if (b.runs.items.len != 0) {
            const last = b.runs.items[b.runs.items.len - 1];
            if (last.bold == run.bold and last.italic == run.italic and last.code == run.code and last.font_size == run.font_size and
                last.font_family.ptr == run.font_family.ptr and std.meta.eql(last.color, run.color) and sameLink(last.link, run.link)) return;
        }
        try b.runs.append(b.temp, run);
    }

    fn sameLink(a: ?Link, b: ?Link) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        return switch (x) {
            .url => |u| y == .url and y.url.ptr == u.ptr,
            .target => |t| y == .target and y.target.resource == t.resource and y.target.fragment.ptr == t.fragment.ptr,
        };
    }

    fn lineBreak(b: *Builder) OOM!void {
        const block = b.open orelse return;
        if (b.text.items.len == block.start) return;
        try b.text.append(b.a, '\n');
        b.runs.items[b.runs.items.len - 1].end = @intCast(b.text.items.len);
        b.space = false;
    }

    fn cell(b: *Builder) OOM!void {
        const block = b.open orelse return;
        if (b.text.items.len == block.start) return;
        try b.text.append(b.a, '\t');
        b.runs.items[b.runs.items.len - 1].end = @intCast(b.text.items.len);
        b.space = false;
    }

    fn image(b: *Builder, src: ?[]const u8, alt: []const u8, el: *const xmldoc.Element, in: Context) OOM!void {
        if (in.computed.invisible) return;
        const interrupted = b.open != null;
        try b.close();
        var block = try b.start(in, .image);
        block.level = in.list_depth;
        block.ordinal = null;
        block.continued = false;
        // The picture's own margins and breaks, within those of its block.
        if (in.computed.break_before == .page) block.style.break_before = .page;
        try b.placeAnchors();
        const words = try shown.clean(b.temp, alt, .one);
        try b.text.appendSlice(b.a, words);
        block.end = @intCast(b.text.items.len);
        const found = if (src) |s| b.p.resolve(b.resource, s) else null;
        block.image = .{
            .resource = if (found) |t| t.resource else null,
            .alt = b.text.items[block.start..block.end],
            .width = pixels(el.attr("width")),
            .height = pixels(el.attr("height")),
        };
        // `alt` must not move when the text grows.
        block.image.?.alt = try b.a.dupe(u8, block.image.?.alt);
        if (in.link) |l| {
            block.runs = try b.a.dupe(Run, &.{.{ .start = block.start, .end = block.end, .bold = false, .italic = false, .code = false, .font_size = in.computed.font_size, .font_family = "", .color = null, .link = l }});
        }
        try b.blocks.append(b.a, block);
        if (interrupted) if (in.shape.interrupted) |i| {
            i.* = true;
        };
    }

    fn pixels(value: ?[]const u8) ?u32 {
        return std.fmt.parseInt(u32, value orelse return null, 10) catch null;
    }

    fn rule(b: *Builder, in: Context) OOM!void {
        if (in.computed.invisible) return;
        try b.close();
        var block = try b.start(in, .rule);
        block.end = block.start;
        try b.placeAnchors();
        try b.blocks.append(b.a, block);
    }
};
