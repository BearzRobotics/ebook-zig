// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Computed styles for a small set of properties (decision 0007): the cascade
//! and inheritance of CSS Cascading and Inheritance Level 4, with a default
//! sheet simplified from the HTML Standard's "Rendering" section. No layout.
//!
//! Lengths are in ems of the reader's base font size (16px = 1em), or
//! percentages of the width laid out into.

const std = @import("std");
const mem = std.mem;

const css = @import("../css/parser.zig");
const Limits = @import("../limits.zig").Limits;
const xmldoc = @import("../xmldoc.zig");
pub const selector = @import("selector.zig");
pub const media = @import("media.zig");
pub const Viewport = media.Viewport;

pub const Length = union(enum) {
    em: f32,
    percent: f32,
};

pub const Display = enum { @"inline", block, list_item, none };
pub const Align = enum { start, left, right, center, justify };
pub const Break = enum { auto, page, avoid };
pub const Transform = enum { none, uppercase, lowercase, capitalize };
/// `auto` is HTML's `dir="auto"`: the first strong character decides.
pub const Direction = enum { ltr, rtl, auto };
pub const Color = struct { r: u8, g: u8, b: u8, a: u8 = 255 };

/// `text-decoration-style`.
pub const LineStyle = enum { solid, double, dotted, dashed, wavy };
/// The lines of `text-decoration-line`; `blink` is not kept.
pub const Lines = struct { underline: bool = false, overline: bool = false, line_through: bool = false };

/// One line drawn along text.
pub const Line = struct {
    style: LineStyle = .solid,
    /// Null for the reader's own colour.
    color: ?Color = null,
    /// Null for the font's own.
    thickness: ?Length = null,
};

/// The lines to draw along some text, from the element and those around it
/// (CSS Text Decoration 3 §2): an element cannot take away a line an outer one
/// draws.
pub const Decorations = struct {
    underline: ?Line = null,
    overline: ?Line = null,
    line_through: ?Line = null,

    /// With the lines `computed` draws itself. Of two of a kind the inner one
    /// is kept.
    pub fn with(outer: Decorations, computed: Computed) Decorations {
        // The line's colour is that of the element that draws it.
        const line: Line = .{ .style = computed.decoration_style, .color = computed.decoration_color orelse computed.color, .thickness = computed.decoration_thickness };
        var out = outer;
        if (computed.decoration_line.underline) out.underline = line;
        if (computed.decoration_line.overline) out.overline = line;
        if (computed.decoration_line.line_through) out.line_through = line;
        return out;
    }
};

/// `vertical-align`. A `shift` raises by that much, or lowers if negative; a
/// percentage is of the line height.
pub const VerticalAlign = union(enum) {
    baseline,
    sub,
    super,
    text_top,
    text_bottom,
    middle,
    top,
    bottom,
    shift: Length,
};

pub const Computed = struct {
    // Inherited.
    /// As written, for example `"Times New Roman", serif`; "" for the reader's.
    font_family: []const u8 = "",
    font_size: f32 = 1,
    /// 100 to 900.
    font_weight: u16 = 400,
    italic: bool = false,
    /// Null for the reader's own colour.
    color: ?Color = null,
    text_align: Align = .start,
    text_indent: Length = .{ .em = 0 },
    /// `white-space: pre` or `pre-wrap`.
    preformatted: bool = false,
    /// `visibility: hidden` or `collapse`.
    invisible: bool = false,
    text_transform: Transform = .none,
    direction: Direction = .ltr,

    // Not inherited.
    display: Display = .@"inline",
    margin_top: Length = .{ .em = 0 },
    margin_right: Length = .{ .em = 0 },
    margin_bottom: Length = .{ .em = 0 },
    margin_left: Length = .{ .em = 0 },
    break_before: Break = .auto,
    break_after: Break = .auto,
    /// What this element draws itself; see `Decorations` for what its text
    /// gets.
    decoration_line: Lines = .{},
    decoration_style: LineStyle = .solid,
    /// Null for the colour of the text.
    decoration_color: ?Color = null,
    decoration_thickness: ?Length = null,
    vertical_align: VerticalAlign = .baseline,
    /// `inline-block` and the like: lines drawn around it stop here.
    atomic: bool = false,

    /// What a child starts from.
    pub fn inherit(parent: Computed) Computed {
        return .{
            .font_family = parent.font_family,
            .font_size = parent.font_size,
            .font_weight = parent.font_weight,
            .italic = parent.italic,
            .color = parent.color,
            .text_align = parent.text_align,
            .text_indent = parent.text_indent,
            .preformatted = parent.preformatted,
            .invisible = parent.invisible,
            .text_transform = parent.text_transform,
            .direction = parent.direction,
        };
    }
};

const Property = enum {
    display,
    font_family,
    font_size,
    font_weight,
    font_style,
    color,
    text_align,
    text_indent,
    white_space,
    visibility,
    text_transform,
    direction,
    margin_top,
    margin_right,
    margin_bottom,
    margin_left,
    break_before,
    break_after,
    decoration_line,
    decoration_style,
    decoration_color,
    decoration_thickness,
    vertical_align,
};

const Declaration = struct {
    property: Property,
    /// Without white space around it.
    value: []const css.Value,
    important: bool,
};

const Rule = struct {
    selector: selector.Selector,
    declarations: []const Declaration,
    /// 0 for the default sheet, 1 for the book's.
    origin: u1,
    order: u32,
};

pub const Slant = enum { normal, italic, oblique };

/// An `@font-face` rule (CSS Fonts 4 §4), as far as it is read: the family,
/// where the font is, and the weights and slant it is for. `unicode-range`,
/// `font-stretch` and `local()` sources are not read.
pub const Face = struct {
    family: []const u8,
    weight_min: u16,
    weight_max: u16,
    slant: Slant,
    /// The `url()` sources, best first, as written.
    sources: []const []const u8,
    /// What the URLs are relative to: `Sheets.base` when the sheet was added.
    base: u32,
};

const max_faces = 256;
const max_sources = 8;

/// A family name from the start of `values`, up to a comma: one string, or
/// identifiers joined by single spaces (§2.1.1). Null if it is neither.
fn familyName(a: mem.Allocator, values: []const css.Value) error{OutOfMemory}!?[]const u8 {
    var name: std.ArrayList(u8) = .empty;
    var words: usize = 0;
    var only: []const u8 = "";
    for (values) |v| {
        if (isSpace(v)) continue;
        if (v != .token) return null;
        switch (v.token.type) {
            .comma => break,
            .string => return if (words == 0 and v.token.value.len != 0 and v.token.value.len <= max_family) v.token.value else null,
            .ident => {},
            else => return null,
        }
        words += 1;
        if (words == 1) {
            only = v.token.value;
            continue;
        }
        if (words == 2) try name.appendSlice(a, only);
        if (name.items.len + 1 + v.token.value.len > max_family) return null;
        try name.append(a, ' ');
        try name.appendSlice(a, v.token.value);
    }
    if (words == 0 or only.len > max_family) return null;
    return if (words == 1) only else name.items;
}

/// A `format()` hint that names a kind of font a reader may well load.
fn usableFormat(v: css.Value) bool {
    if (v != .group or v.group.open != .function or !std.ascii.eqlIgnoreCase(v.group.name, "format")) return true;
    for (v.group.values) |inner| {
        if (isSpace(inner) or inner != .token) continue;
        var name = inner.token.value;
        if (std.ascii.endsWithIgnoreCase(name, "-variations")) name = name[0 .. name.len - "-variations".len];
        return eqlAny(name, &.{ "opentype", "truetype", "woff", "woff2", "collection" });
    }
    return false;
}

fn sourceUrl(v: css.Value) ?[]const u8 {
    switch (v) {
        .token => |t| return if (t.type == .url) t.value else null,
        .group => |g| {
            if (g.open != .function or !std.ascii.eqlIgnoreCase(g.name, "url")) return null;
            for (g.values) |inner| {
                if (isSpace(inner)) continue;
                return if (inner == .token and inner.token.type == .string) inner.token.value else null;
            }
            return null;
        },
    }
}

/// `normal`, `bold` or a number from 1 to 1000.
fn faceWeight(v: css.Value) ?u16 {
    if (v != .token) return null;
    if (v.token.type == .ident) {
        if (std.ascii.eqlIgnoreCase(v.token.value, "normal")) return 400;
        if (std.ascii.eqlIgnoreCase(v.token.value, "bold")) return 700;
        return null;
    }
    if (v.token.type != .number or !(v.token.number >= 1 and v.token.number <= 1000)) return null;
    return @intFromFloat(v.token.number);
}

/// Selectors beyond these are not kept.
const max_rules = 20_000;
/// Work allowed for matching in one document.
pub const max_match_steps = 20_000_000;
const max_family = 256;

const default_sheet =
    \\html,body,div,p,h1,h2,h3,h4,h5,h6,ul,ol,dl,dt,dd,blockquote,pre,table,caption,thead,tbody,tfoot,tr,
    \\section,article,aside,nav,header,footer,main,figure,figcaption,hr,address,center,details,summary,form,fieldset {display:block}
    \\li {display:list-item}
    \\head,script,style,template,title,meta,link,[hidden] {display:none}
    \\p,ul,ol,dl,pre,figure,blockquote {margin-top:1em;margin-bottom:1em}
    \\blockquote,figure {margin-left:40px;margin-right:40px}
    \\ul,ol,dd {margin-left:40px}
    \\h1 {font-size:2em;margin:.67em 0} h2 {font-size:1.5em;margin:.83em 0} h3 {font-size:1.17em;margin:1em 0}
    \\h4 {margin:1.33em 0} h5 {font-size:.83em;margin:1.67em 0} h6 {font-size:.67em;margin:2.33em 0}
    \\h1,h2,h3,h4,h5,h6,b,strong,th {font-weight:bold}
    \\i,em,cite,var,dfn,address {font-style:italic}
    \\code,kbd,samp,tt,pre {font-family:monospace}
    \\pre {white-space:pre}
    \\small,sub,sup {font-size:smaller} big {font-size:larger}
    \\center,th,caption {text-align:center}
    \\.mbp-pagebreak {display:block;page-break-before:always}
    \\u,ins,a:link {text-decoration:underline} s,strike,del {text-decoration:line-through}
    \\abbr[title],acronym[title] {text-decoration:underline dotted}
    \\sub {vertical-align:sub} sup {vertical-align:super}
    \\thead,tbody,tfoot,table>tr {vertical-align:middle} tr,td,th {vertical-align:inherit}
;

/// The rules that apply to one document. Everything is in the arena it was
/// given.
pub const Sheets = struct {
    a: mem.Allocator,
    limits: Limits,
    rules: std.ArrayList(Rule) = .empty,
    by_id: std.StringHashMapUnmanaged(std.ArrayList(u32)) = .empty,
    by_class: std.StringHashMapUnmanaged(std.ArrayList(u32)) = .empty,
    /// The element that last applied each class's rules, so that a class
    /// written many times is looked at once.
    class_seen: std.StringHashMapUnmanaged(u64) = .empty,
    element: u64 = 0,
    faces: std.ArrayList(Face) = .empty,
    /// Recorded in the faces of the next sheet added.
    base: u32 = 0,
    /// For `@media` conditions on size; set before adding the book's sheets.
    viewport: ?Viewport = null,
    /// One copy of each font family name computed.
    families: std.StringHashMapUnmanaged(void) = .empty,
    /// Memory the book's sheets have taken to parse.
    parsed_bytes: u64 = 0,
    by_type: std.StringHashMapUnmanaged(std.ArrayList(u32)) = .empty,
    other: std.ArrayList(u32) = .empty,
    steps: u64 = max_match_steps,

    pub fn init(a: mem.Allocator, limits: Limits) error{OutOfMemory}!Sheets {
        var s: Sheets = .{ .a = a, .limits = limits };
        try s.add(default_sheet, 0);
        return s;
    }

    /// Adds a style sheet of the book, after the ones already added. One that
    /// cannot be parsed within the limits is ignored.
    pub fn addAuthor(s: *Sheets, bytes: []const u8) error{OutOfMemory}!void {
        return s.add(bytes, 1);
    }

    fn add(s: *Sheets, bytes: []const u8, origin: u1) error{OutOfMemory}!void {
        // The parse results live as long as the arena, so together they may
        // take twice what one may.
        if (s.parsed_bytes >= s.limits.max_css_memory) return;
        const sheet = css.parse(.stylesheet, s.a, bytes, "", s.limits, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return,
        };
        s.parsed_bytes += sheet.used;
        try s.addRules(sheet.value, origin);
    }

    /// A rule without both a family and a source it can use is ignored. Of a
    /// descriptor written twice, the last one counts.
    fn addFace(s: *Sheets, declarations: []const css.Declaration) error{OutOfMemory}!void {
        if (s.faces.items.len >= max_faces) return;
        var face: Face = .{ .family = "", .weight_min = 400, .weight_max = 400, .slant = .normal, .sources = &.{}, .base = s.base };
        for (declarations) |d| {
            const value = trim(d.value);
            if (value.len == 0) continue;
            if (std.ascii.eqlIgnoreCase(d.name, "font-family")) {
                face.family = try familyName(s.a, value) orelse "";
            } else if (std.ascii.eqlIgnoreCase(d.name, "font-style")) {
                const k = keyword(value[0]) orelse continue;
                if (std.ascii.eqlIgnoreCase(k, "normal")) face.slant = .normal;
                if (std.ascii.eqlIgnoreCase(k, "italic")) face.slant = .italic;
                if (std.ascii.eqlIgnoreCase(k, "oblique")) face.slant = .oblique;
            } else if (std.ascii.eqlIgnoreCase(d.name, "font-weight")) {
                var weights: [2]u16 = undefined;
                var n: usize = 0;
                for (value) |v| {
                    if (isSpace(v)) continue;
                    const w = faceWeight(v) orelse break;
                    if (n == 2) break;
                    weights[n] = w;
                    n += 1;
                } else if (n != 0) {
                    face.weight_min = @min(weights[0], weights[n - 1]);
                    face.weight_max = @max(weights[0], weights[n - 1]);
                }
            } else if (std.ascii.eqlIgnoreCase(d.name, "src")) {
                var sources: std.ArrayList([]const u8) = .empty;
                var url: ?[]const u8 = null;
                var usable = true;
                for (value, 0..) |v, i| {
                    const comma = v == .token and v.token.type == .comma;
                    if (!comma) {
                        if (sourceUrl(v)) |found| url = found;
                        if (!usableFormat(v)) usable = false;
                    }
                    if (comma or i == value.len - 1) {
                        if (url) |u| if (usable and sources.items.len < max_sources) try sources.append(s.a, u);
                        url = null;
                        usable = true;
                    }
                }
                face.sources = sources.items;
            }
        }
        if (face.family.len != 0 and face.sources.len != 0) try s.faces.append(s.a, face);
    }

    fn addRules(s: *Sheets, rules: []const css.Rule, origin: u1) error{OutOfMemory}!void {
        for (rules) |rule| {
            if (rule.kind == .at) {
                if (std.ascii.eqlIgnoreCase(rule.name, "font-face")) try s.addFace(rule.declarations);
                if (std.ascii.eqlIgnoreCase(rule.name, "media") and media.matches(rule.prelude, s.viewport)) try s.addRules(rule.rules, origin);
                continue;
            }
            if (rule.kind != .qualified or rule.declarations.len == 0) continue;
            var selectors: std.ArrayList(selector.Selector) = .empty;
            try selector.parse(s.a, &selectors, rule.prelude);
            if (selectors.items.len == 0) continue;
            var declarations: std.ArrayList(Declaration) = .empty;
            for (rule.declarations) |d| try expand(s.a, &declarations, d);
            if (declarations.items.len == 0) continue;
            for (selectors.items) |sel| {
                if (s.rules.items.len >= max_rules) return;
                const n: u32 = @intCast(s.rules.items.len);
                try s.rules.append(s.a, .{ .selector = sel, .declarations = declarations.items, .origin = origin, .order = n });
                try s.file(sel, n);
            }
        }
    }

    /// Indexed by the rarest thing the last compound asks for.
    fn file(s: *Sheets, sel: selector.Selector, n: u32) error{OutOfMemory}!void {
        var key: []const u8 = "";
        var map: ?*std.StringHashMapUnmanaged(std.ArrayList(u32)) = null;
        var rank: u8 = 0;
        for (sel.last()) |t| switch (t) {
            .id => |v| {
                key = v;
                map = &s.by_id;
                rank = 3;
            },
            .class => |v| if (rank < 2) {
                key = v;
                map = &s.by_class;
                rank = 2;
            },
            .type => |v| if (rank < 1) {
                key = v;
                map = &s.by_type;
                rank = 1;
            },
            else => {},
        };
        const list = if (map) |m| blk: {
            const slot = try m.getOrPut(s.a, key);
            if (!slot.found_existing) slot.value_ptr.* = .empty;
            break :blk slot.value_ptr;
        } else &s.other;
        try list.append(s.a, n);
    }

    const Winner = struct {
        /// Importance, origin, style attribute, specificity and order.
        weight: u128 = 0,
        value: ?[]const css.Value = null,
    };

    /// The computed style of `node`. `root_size` is the font size of the root
    /// element, for `rem`. `hints` are what presentation attributes ask for,
    /// below anything a sheet says. `gpa` is for parsing those and the `style`
    /// attribute, and gets it all back.
    pub fn compute(s: *Sheets, gpa: mem.Allocator, node: *const selector.Node, parent: Computed, root_size: f32, hints: []const u8) error{OutOfMemory}!Computed {
        var winners: [std.enums.values(Property).len]Winner = @splat(.{});

        var hinted = if (hints.len != 0) try s.inline_(gpa, hints, 1, &winners) else null;
        defer if (hinted) |*parsed| parsed.deinit();
        s.element += 1;

        const el = node.element;
        if (el.attr("id")) |id| try s.apply(s.by_id.get(id), node, &winners);
        if (el.attr("class")) |classes| {
            var it = mem.tokenizeAny(u8, classes, " \t\r\n\x0c");
            while (it.next()) |class| {
                const list = s.by_class.get(class) orelse continue;
                const seen = try s.class_seen.getOrPut(s.a, class);
                if (!seen.found_existing) {
                    seen.key_ptr.* = try s.a.dupe(u8, class);
                } else if (seen.value_ptr.* == s.element) continue;
                seen.value_ptr.* = s.element;
                try s.apply(list, node, &winners);
            }
        }
        try s.apply(s.by_type.get(el.name.local), node, &winners);
        try s.apply(s.other, node, &winners);
        var styled = if (el.attr("style")) |style| try s.inline_(gpa, style, 3, &winners) else null;
        defer if (styled) |*parsed| parsed.deinit();

        var out = parent.inherit();
        // Other lengths in ems are measured in this.
        if (winners[@backingInt(Property.font_size)].value) |v| fontSize(v, parent.font_size, root_size, &out.font_size);
        for (std.enums.values(Property)) |property| {
            if (property == .font_size) continue;
            const v = winners[@backingInt(property)].value orelse continue;
            set(&out, property, v, parent, root_size);
        }
        // The name may point into a parse that ends with this call.
        if (out.font_family.ptr != parent.font_family.ptr) {
            const slot = try s.families.getOrPut(s.a, out.font_family);
            if (!slot.found_existing) slot.key_ptr.* = try s.a.dupe(u8, out.font_family);
            out.font_family = slot.key_ptr.*;
        }
        return out;
    }

    fn apply(s: *Sheets, list: ?std.ArrayList(u32), node: *const selector.Node, winners: []Winner) error{OutOfMemory}!void {
        const found = list orelse return;
        for (found.items) |n| {
            // The default sheet is small and always applies.
            const rule = &s.rules.items[n];
            // Its rules come first in every list.
            if (rule.origin == 1 and s.steps == 0) return;
            var unlimited: u64 = 1 << 20;
            const steps = if (rule.origin == 0) &unlimited else &s.steps;
            if (!selector.matches(rule.selector, node, steps)) continue;
            steps.* -|= rule.declarations.len;
            for (rule.declarations) |d| {
                take(&winners[@backingInt(d.property)], weight(d.important, rule.origin, rule.selector.specificity, rule.order), d.value);
            }
        }
    }

    /// Declarations without a selector: presentation hints (level 1, below
    /// every sheet of the book) and `style` attributes (level 3, above).
    /// The winners point into what is returned.
    fn inline_(s: *Sheets, gpa: mem.Allocator, text: []const u8, level: u2, winners: []Winner) error{OutOfMemory}!?css.Parsed([]const css.Item) {
        var block = css.parse(.block_contents, gpa, text, "", s.limits, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        errdefer block.deinit();
        const temp = block.arena.allocator();
        var declarations: std.ArrayList(Declaration) = .empty;
        for (block.value) |item| if (item == .declaration) try expand(temp, &declarations, item.declaration);
        for (declarations.items, 0..) |d, i| {
            const w = if (level == 1) weight(false, 1, 0, 0) else weight(d.important, 2, 0, @intCast(@min(i, std.math.maxInt(u32))));
            take(&winners[@backingInt(d.property)], w, d.value);
        }
        return block;
    }

    /// `level` is 0 for the default sheet, 1 for the book's, 2 for a `style`
    /// attribute.
    fn weight(important: bool, level: u2, specificity: u32, order: u32) u128 {
        return @as(u128, @intFromBool(important)) << 100 | @as(u128, level) << 90 | @as(u128, specificity) << 40 | @as(u128, order) + 1;
    }

    fn take(winner: *Winner, w: u128, value: []const css.Value) void {
        // A later declaration of equal weight wins.
        if (w >= winner.weight) winner.* = .{ .weight = w, .value = value };
    }
};

fn isSpace(v: css.Value) bool {
    return v == .token and v.token.type == .whitespace;
}

fn trim(values: []const css.Value) []const css.Value {
    var from: usize = 0;
    var to = values.len;
    while (from < to and isSpace(values[from])) from += 1;
    while (to > from and isSpace(values[to - 1])) to -= 1;
    return values[from..to];
}

/// `Times New Roman` without quotes is one name: made into one string here.
fn joinFamily(a: mem.Allocator, value: []const css.Value) error{OutOfMemory}![]const css.Value {
    const name = try familyName(a, value) orelse return value;
    if (value[0] != .token or value[0].token.type != .ident or name.ptr == value[0].token.value.ptr) return value;
    var token = value[0].token;
    token.type = .string;
    token.value = name;
    const one = try a.alloc(css.Value, 1);
    one[0] = .{ .token = token };
    return one;
}

/// Turns a declaration into the properties it sets.
fn expand(a: mem.Allocator, list: *std.ArrayList(Declaration), d: css.Declaration) error{OutOfMemory}!void {
    const value = trim(d.value);
    if (value.len == 0) return;
    const names = [_]struct { []const u8, Property }{
        .{ "display", .display },                                .{ "font-family", .font_family },
        .{ "font-size", .font_size },                            .{ "font-weight", .font_weight },
        .{ "font-style", .font_style },                          .{ "color", .color },
        .{ "text-align", .text_align },                          .{ "text-indent", .text_indent },
        .{ "white-space", .white_space },                        .{ "margin-top", .margin_top },
        .{ "visibility", .visibility },                          .{ "text-transform", .text_transform },
        .{ "direction", .direction },                            .{ "margin-right", .margin_right },
        .{ "margin-bottom", .margin_bottom },                    .{ "margin-left", .margin_left },
        .{ "break-before", .break_before },                      .{ "break-after", .break_after },
        .{ "page-break-before", .break_before },                 .{ "page-break-after", .break_after },
        .{ "vertical-align", .vertical_align },                  .{ "text-decoration-line", .decoration_line },
        .{ "text-decoration-style", .decoration_style },         .{ "text-decoration-color", .decoration_color },
        .{ "text-decoration-thickness", .decoration_thickness },
    };
    for (names) |n| if (std.ascii.eqlIgnoreCase(d.name, n[0])) {
        const kept = if (n[1] == .font_family) try joinFamily(a, value) else value;
        return list.append(a, .{ .property = n[1], .value = kept, .important = d.important });
    };

    // The shorthands. Each part is one component value.
    var parts: std.ArrayList(usize) = .empty;
    for (value, 0..) |v, i| if (!isSpace(v)) try parts.append(a, i);
    if (std.ascii.eqlIgnoreCase(d.name, "text-decoration")) return decorationShorthand(a, list, value, parts.items, d.important);
    if (std.ascii.eqlIgnoreCase(d.name, "margin")) {
        const n = parts.items.len;
        if (n > 4) return;
        const pick = [4][4]usize{ .{ 0, 0, 0, 0 }, .{ 0, 1, 0, 1 }, .{ 0, 1, 2, 1 }, .{ 0, 1, 2, 3 } };
        for ([_]Property{ .margin_top, .margin_right, .margin_bottom, .margin_left }, pick[n - 1]) |property, which| {
            const at = parts.items[which];
            try list.append(a, .{ .property = property, .value = value[at .. at + 1], .important = d.important });
        }
    } else if (std.ascii.eqlIgnoreCase(d.name, "font")) {
        // `[style || weight]* size [/ line-height] family`.
        var style: ?usize = null;
        var heavy: ?usize = null;
        var size: ?usize = null;
        var i: usize = 0;
        while (i < parts.items.len) : (i += 1) {
            const v = value[parts.items[i]];
            if (keyword(v)) |k| {
                if (eqlAny(k, &.{ "italic", "oblique" })) style = parts.items[i];
                if (eqlAny(k, &.{ "bold", "bolder", "lighter" })) heavy = parts.items[i];
                if (fontKeyword(k) == null) continue;
            } else if (v == .token and v.token.type == .number and v.token.number >= 100) {
                heavy = parts.items[i];
                continue;
            }
            size = i;
            break;
        }
        var family = (size orelse return) + 1;
        if (family < parts.items.len and delim(value[parts.items[family]], "/")) family += 2;
        if (family >= parts.items.len) return;
        const at = parts.items[size.?];
        const normal = initial_value;
        try list.append(a, .{ .property = .font_style, .value = if (style) |s| value[s .. s + 1] else normal, .important = d.important });
        try list.append(a, .{ .property = .font_weight, .value = if (heavy) |h| value[h .. h + 1] else normal, .important = d.important });
        try list.append(a, .{ .property = .font_size, .value = value[at .. at + 1], .important = d.important });
        try list.append(a, .{ .property = .font_family, .value = try joinFamily(a, value[parts.items[family]..]), .important = d.important });
    }
}

const initial_value: []const css.Value = &.{.{ .token = .{ .type = .ident, .start = 0, .end = 0, .value = "initial" } }};

fn isWide(k: []const u8) bool {
    return eqlAny(k, &.{ "inherit", "initial", "unset" });
}

/// `line || style || colour || thickness`. One part that is none of these, and
/// the whole declaration is ignored.
fn decorationShorthand(a: mem.Allocator, list: *std.ArrayList(Declaration), value: []const css.Value, parts: []const usize, important: bool) error{OutOfMemory}!void {
    const longhands = [_]Property{ .decoration_line, .decoration_style, .decoration_color, .decoration_thickness };
    var each: [longhands.len][]const css.Value = @splat(initial_value);
    if (parts.len == 1 and keyword(value[parts[0]]) != null and isWide(keyword(value[parts[0]]).?)) {
        each = @splat(value);
    } else for (parts) |at| {
        const v = value[at];
        const one = value[at .. at + 1];
        if (keyword(v)) |k| {
            if (eqlAny(k, &.{ "none", "underline", "overline", "line-through", "blink" })) {
                // The parser of the lines looks only at these words.
                each[0] = value;
                continue;
            }
            if (lineStyle(k) != null) {
                each[1] = one;
                continue;
            }
            if (eqlAny(k, &.{ "auto", "from-font" })) {
                each[3] = one;
                continue;
            }
        }
        if (color(v) != null or (keyword(v) != null and std.ascii.eqlIgnoreCase(keyword(v).?, "currentcolor"))) {
            each[2] = one;
        } else if (length(v, 1, 1) != null) {
            each[3] = one;
        } else return;
    }
    for (longhands, each) |property, part| try list.append(a, .{ .property = property, .value = part, .important = important });
}

fn lineStyle(k: []const u8) ?LineStyle {
    inline for (std.enums.values(LineStyle)) |s| {
        if (std.ascii.eqlIgnoreCase(k, @tagName(s))) return s;
    }
    return null;
}

fn decorationLines(value: []const css.Value) ?Lines {
    var out: Lines = .{};
    var found = false;
    for (value) |v| {
        const k = keyword(v) orelse continue;
        if (std.ascii.eqlIgnoreCase(k, "underline")) out.underline = true;
        if (std.ascii.eqlIgnoreCase(k, "overline")) out.overline = true;
        if (std.ascii.eqlIgnoreCase(k, "line-through")) out.line_through = true;
        if (eqlAny(k, &.{ "none", "underline", "overline", "line-through", "blink" })) found = true;
    }
    return if (found) out else null;
}

fn verticalAlign(v: css.Value, em: f32, root_size: f32) ?VerticalAlign {
    if (keyword(v)) |k| {
        const words = [_]struct { []const u8, VerticalAlign }{
            .{ "baseline", .baseline },       .{ "sub", .sub },       .{ "super", .super }, .{ "text-top", .text_top },
            .{ "text-bottom", .text_bottom }, .{ "middle", .middle }, .{ "top", .top },     .{ "bottom", .bottom },
        };
        for (words) |w| if (std.ascii.eqlIgnoreCase(k, w[0])) return w[1];
        return null;
    }
    const l = length(v, em, root_size) orelse return null;
    const zero = switch (l) {
        .em, .percent => |n| n == 0,
    };
    return if (zero) .baseline else .{ .shift = l };
}

fn keyword(v: css.Value) ?[]const u8 {
    return if (v == .token and v.token.type == .ident) v.token.value else null;
}

fn delim(v: css.Value, c: []const u8) bool {
    return v == .token and v.token.type == .delim and mem.eql(u8, v.token.value, c);
}

fn eqlAny(text: []const u8, options: []const []const u8) bool {
    for (options) |o| if (std.ascii.eqlIgnoreCase(text, o)) return true;
    return false;
}

/// CSS Fonts 4: the absolute size keywords relative to `medium`.
fn fontKeyword(k: []const u8) ?f32 {
    const sizes = [_]struct { []const u8, f32 }{
        .{ "xx-small", 0.5625 }, .{ "x-small", 0.625 }, .{ "small", 0.8125 }, .{ "medium", 1 },
        .{ "large", 1.125 },     .{ "x-large", 1.5 },   .{ "xx-large", 2 },   .{ "xxx-large", 3 },
    };
    for (sizes) |s| if (std.ascii.eqlIgnoreCase(k, s[0])) return s[1];
    return null;
}

fn clamp(v: f64) f32 {
    if (std.math.isNan(v)) return 0;
    return @floatCast(std.math.clamp(v, -1000, 1000));
}

/// A length or percentage; `em` is what an `em` unit is worth.
fn length(v: css.Value, em: f32, root_size: f32) ?Length {
    if (v != .token) return null;
    const t = v.token;
    switch (t.type) {
        .percentage => return .{ .percent = clamp(t.number) },
        .number => return if (t.number == 0) .{ .em = 0 } else null,
        .dimension => {
            const units = [_]struct { []const u8, f64 }{
                .{ "px", 1.0 / 16.0 }, .{ "pt", 1.0 / 12.0 }, .{ "pc", 1 },
                .{ "in", 6 },          .{ "cm", 6.0 / 2.54 }, .{ "mm", 0.6 / 2.54 },
            };
            for (units) |u| if (std.ascii.eqlIgnoreCase(t.value, u[0])) return .{ .em = clamp(t.number * u[1]) };
            if (std.ascii.eqlIgnoreCase(t.value, "em")) return .{ .em = clamp(t.number * em) };
            if (std.ascii.eqlIgnoreCase(t.value, "ex")) return .{ .em = clamp(t.number * em * 0.5) };
            if (std.ascii.eqlIgnoreCase(t.value, "rem")) return .{ .em = clamp(t.number * root_size) };
            return null;
        },
        else => return null,
    }
}

fn fontSize(value: []const css.Value, parent: f32, root_size: f32, out: *f32) void {
    const v = value[0];
    var size: ?f32 = null;
    if (keyword(v)) |k| {
        if (eqlAny(k, &.{ "inherit", "unset" })) size = parent;
        if (std.ascii.eqlIgnoreCase(k, "initial")) size = 1;
        if (std.ascii.eqlIgnoreCase(k, "smaller")) size = parent / 1.2;
        if (std.ascii.eqlIgnoreCase(k, "larger")) size = parent * 1.2;
        if (fontKeyword(k)) |f| size = f;
    } else if (length(v, parent, root_size)) |l| {
        size = switch (l) {
            .em => |e| e,
            .percent => |p| parent * p / 100,
        };
    }
    if (size) |s| if (s >= 0) {
        out.* = @min(s, 100);
    };
}

fn set(out: *Computed, property: Property, value: []const css.Value, parent: Computed, root_size: f32) void {
    const v = value[0];
    const initial: Computed = .{};
    if (keyword(v)) |k| {
        const inherited = switch (property) {
            .display, .margin_top, .margin_right, .margin_bottom, .margin_left, .break_before, .break_after => false,
            .decoration_line, .decoration_style, .decoration_color, .decoration_thickness, .vertical_align => false,
            else => true,
        };
        const from: ?Computed = if (std.ascii.eqlIgnoreCase(k, "inherit")) parent else if (std.ascii.eqlIgnoreCase(k, "initial")) initial else if (std.ascii.eqlIgnoreCase(k, "unset")) (if (inherited) parent else initial) else null;
        if (from) |f| {
            switch (property) {
                .display => {
                    out.display = f.display;
                    out.atomic = f.atomic;
                },
                .decoration_line => out.decoration_line = f.decoration_line,
                .decoration_style => out.decoration_style = f.decoration_style,
                .decoration_color => out.decoration_color = f.decoration_color,
                .decoration_thickness => out.decoration_thickness = f.decoration_thickness,
                .vertical_align => out.vertical_align = f.vertical_align,
                .font_family => out.font_family = f.font_family,
                .font_size => {},
                .font_weight => out.font_weight = f.font_weight,
                .font_style => out.italic = f.italic,
                .color => out.color = f.color,
                .text_align => out.text_align = f.text_align,
                .text_indent => out.text_indent = f.text_indent,
                .white_space => out.preformatted = f.preformatted,
                .visibility => out.invisible = f.invisible,
                .text_transform => out.text_transform = f.text_transform,
                .direction => out.direction = f.direction,
                .margin_top => out.margin_top = f.margin_top,
                .margin_right => out.margin_right = f.margin_right,
                .margin_bottom => out.margin_bottom = f.margin_bottom,
                .margin_left => out.margin_left = f.margin_left,
                .break_before => out.break_before = f.break_before,
                .break_after => out.break_after = f.break_after,
            }
            return;
        }
    }
    switch (property) {
        .decoration_line => if (decorationLines(value)) |lines| {
            out.decoration_line = lines;
        },
        .decoration_style => if (keyword(v)) |k| {
            if (lineStyle(k)) |s| out.decoration_style = s;
        },
        .decoration_color => if (keyword(v) != null and std.ascii.eqlIgnoreCase(keyword(v).?, "currentcolor")) {
            out.decoration_color = null;
        } else if (color(v)) |c| {
            out.decoration_color = c;
        },
        .decoration_thickness => if (keyword(v)) |k| {
            if (eqlAny(k, &.{ "auto", "from-font" })) out.decoration_thickness = null;
        } else if (length(v, out.font_size, root_size)) |l| {
            out.decoration_thickness = l;
        },
        .vertical_align => if (verticalAlign(v, out.font_size, root_size)) |x| {
            out.vertical_align = x;
        },
        .display => if (keyword(v)) |k| {
            out.atomic = eqlAny(k, &.{ "inline-block", "inline-table", "inline-flex", "inline-grid" });
            out.display = if (std.ascii.eqlIgnoreCase(k, "none")) .none else if (std.ascii.eqlIgnoreCase(k, "list-item")) .list_item else if (out.atomic or eqlAny(k, &.{ "inline", "contents", "table-cell", "ruby" })) .@"inline" else .block;
        },
        .font_family => {
            // Kept as text; the first name is enough to choose a face.
            // No real name is long, and every run looks at it.
            if (v == .token and (v.token.type == .string or v.token.type == .ident) and v.token.value.len <= max_family) out.font_family = v.token.value;
        },
        .font_size => {},
        .font_weight => if (keyword(v)) |k| {
            if (std.ascii.eqlIgnoreCase(k, "normal")) out.font_weight = 400;
            if (std.ascii.eqlIgnoreCase(k, "bold")) out.font_weight = 700;
            if (std.ascii.eqlIgnoreCase(k, "bolder")) out.font_weight = if (parent.font_weight < 600) 700 else 900;
            if (std.ascii.eqlIgnoreCase(k, "lighter")) out.font_weight = if (parent.font_weight > 500) 400 else 100;
        } else if (v == .token and v.token.type == .number and v.token.number >= 1 and v.token.number <= 1000) {
            out.font_weight = @intFromFloat(v.token.number);
        },
        .font_style => if (keyword(v)) |k| {
            if (std.ascii.eqlIgnoreCase(k, "normal")) out.italic = false;
            if (eqlAny(k, &.{ "italic", "oblique" })) out.italic = true;
        },
        .color => if (color(v)) |c| {
            out.color = c;
        },
        .text_align => if (keyword(v)) |k| {
            if (eqlAny(k, &.{ "start", "left", "right", "center", "justify" })) {
                inline for (.{ Align.start, Align.left, Align.right, Align.center, Align.justify }) |a| {
                    if (std.ascii.eqlIgnoreCase(k, @tagName(a))) out.text_align = a;
                }
            }
            if (std.ascii.eqlIgnoreCase(k, "end")) out.text_align = .right;
        },
        .text_indent => if (length(v, out.font_size, root_size)) |l| {
            out.text_indent = l;
        },
        .white_space => if (keyword(v)) |k| {
            out.preformatted = eqlAny(k, &.{ "pre", "pre-wrap", "break-spaces" });
        },
        .visibility => if (keyword(v)) |k| {
            if (std.ascii.eqlIgnoreCase(k, "visible")) out.invisible = false;
            if (eqlAny(k, &.{ "hidden", "collapse" })) out.invisible = true;
        },
        .text_transform => if (keyword(v)) |k| {
            inline for (std.enums.values(Transform)) |t| {
                if (std.ascii.eqlIgnoreCase(k, @tagName(t))) out.text_transform = t;
            }
        },
        // `auto` is not a CSS value; it comes from the `dir` hint.
        .direction => if (keyword(v)) |k| {
            inline for (std.enums.values(Direction)) |d| {
                if (std.ascii.eqlIgnoreCase(k, @tagName(d))) out.direction = d;
            }
        },
        inline .margin_top, .margin_right, .margin_bottom, .margin_left => |p| {
            if (length(v, out.font_size, root_size)) |l| @field(out, @tagName(p)) = l;
        },
        inline .break_before, .break_after => |p| if (keyword(v)) |k| {
            if (eqlAny(k, &.{ "page", "always", "left", "right", "recto", "verso" })) @field(out, @tagName(p)) = .page;
            if (eqlAny(k, &.{ "avoid", "avoid-page" })) @field(out, @tagName(p)) = .avoid;
            if (std.ascii.eqlIgnoreCase(k, "auto")) @field(out, @tagName(p)) = .auto;
        },
    }
}

/// CSS Color 4: hex, `rgb()`, and the basic named colours.
fn color(v: css.Value) ?Color {
    if (v == .group) {
        const g = v.group;
        if (g.open != .function or !eqlAny(g.name, &.{ "rgb", "rgba" })) return null;
        var channels = [4]f64{ 0, 0, 0, 1 };
        var n: usize = 0;
        for (g.values) |c| {
            if (c != .token) return null;
            const t = c.token;
            if (t.type == .whitespace or t.type == .comma or delim(c, "/")) continue;
            if (n == 4 or (t.type != .number and t.type != .percentage)) return null;
            channels[n] = if (t.type == .percentage) t.number / 100 * @as(f64, if (n == 3) 1 else 255) else t.number;
            n += 1;
        }
        if (n < 3) return null;
        const byte = struct {
            fn of(x: f64) u8 {
                if (std.math.isNan(x)) return 0;
                return @intFromFloat(std.math.clamp(@round(x), 0, 255));
            }
        }.of;
        return .{ .r = byte(channels[0]), .g = byte(channels[1]), .b = byte(channels[2]), .a = byte(channels[3] * 255) };
    }
    const t = v.token;
    if (t.type == .hash) {
        const h = t.value;
        if (h.len != 3 and h.len != 4 and h.len != 6 and h.len != 8) return null;
        var out = [4]u8{ 0, 0, 0, 255 };
        const wide = h.len > 4;
        const count = if (wide) h.len / 2 else h.len;
        for (0..count) |i| {
            const digits = if (wide) h[i * 2 ..][0..2] else h[i..][0..1];
            var x: u8 = 0;
            for (digits) |c| x = x * 16 + (std.fmt.charToDigit(c, 16) catch return null);
            out[i] = if (wide) x else x * 17;
        }
        return .{ .r = out[0], .g = out[1], .b = out[2], .a = out[3] };
    }
    if (t.type != .ident) return null;
    const named = [_]struct { []const u8, u24 }{
        .{ "black", 0x000000 },   .{ "silver", 0xc0c0c0 }, .{ "gray", 0x808080 }, .{ "grey", 0x808080 },
        .{ "white", 0xffffff },   .{ "maroon", 0x800000 }, .{ "red", 0xff0000 },  .{ "purple", 0x800080 },
        .{ "fuchsia", 0xff00ff }, .{ "green", 0x008000 },  .{ "lime", 0x00ff00 }, .{ "olive", 0x808000 },
        .{ "yellow", 0xffff00 },  .{ "navy", 0x000080 },   .{ "blue", 0x0000ff }, .{ "teal", 0x008080 },
        .{ "aqua", 0x00ffff },    .{ "orange", 0xffa500 },
    };
    for (named) |n| if (std.ascii.eqlIgnoreCase(t.value, n[0])) {
        return .{ .r = @intCast(n[1] >> 16), .g = @intCast(n[1] >> 8 & 0xff), .b = @intCast(n[1] & 0xff) };
    };
    return null;
}
