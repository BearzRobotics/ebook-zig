// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! The properties a reader needs to lay text out: typography, which is
//! inherited, and the box of an element, which is not. Nothing here does the
//! laying out.
//!
//! Each field is named for its CSS property, with `_` for `-`.

const std = @import("std");

const css = @import("../css/parser.zig");
const values = @import("values.zig");
const Length = values.Length;
const Color = values.Color;
const Units = values.Units;

const zero: Length = .{ .em = 0 };
/// `medium`, the width of a border that names none: 3px.
const medium: Length = .{ .em = 3.0 / 16.0 };

/// `normal` is the font's own; a `number` is times the font size of whatever
/// text it applies to.
pub const LineHeight = union(enum) { normal, number: f32, em: f32 };

pub const Caps = enum { normal, small_caps, all_small_caps, petite_caps, all_petite_caps, unicase, titling_caps };
pub const Hyphens = enum { manual, none, auto };
pub const AlignLast = enum { auto, start, end, left, right, center, justify };
pub const WordBreak = enum { normal, break_all, keep_all, break_word };
pub const OverflowWrap = enum { normal, break_word, anywhere };
pub const LineBreak = enum { auto, loose, normal, strict, anywhere };
pub const WritingMode = enum { horizontal_tb, vertical_rl, vertical_lr, sideways_rl, sideways_lr };
pub const TextOrientation = enum { mixed, upright, sideways };
/// The marker of a list item; see `marker`.
pub const ListType = enum {
    disc,
    circle,
    square,
    disclosure_open,
    disclosure_closed,
    decimal,
    decimal_leading_zero,
    lower_roman,
    upper_roman,
    lower_alpha,
    upper_alpha,
    lower_latin,
    upper_latin,
    lower_greek,
    /// `Typography.list_style_string`, as written in the sheet.
    string,
    none,
};
pub const ListPosition = enum { outside, inside };
pub const BorderCollapse = enum { separate, collapse };
pub const CaptionSide = enum { top, bottom };
/// `text-emphasis-style`: the mark set over or beside each character.
pub const Emphasis = struct {
    mark: enum { none, dot, circle, double_circle, triangle, sesame } = .none,
    open: bool = false,
};

/// Inherited.
pub const Typography = struct {
    line_height: LineHeight = .normal,
    letter_spacing: Length = zero,
    word_spacing: Length = zero,
    font_variant_caps: Caps = .normal,
    /// A percentage of the font's normal width.
    font_stretch: f32 = 100,
    hyphens: Hyphens = .manual,
    text_align_last: AlignLast = .auto,
    word_break: WordBreak = .normal,
    overflow_wrap: OverflowWrap = .normal,
    line_break: LineBreak = .auto,
    writing_mode: WritingMode = .horizontal_tb,
    text_orientation: TextOrientation = .mixed,
    text_emphasis_style: Emphasis = .{},
    /// Null for the colour of the text.
    text_emphasis_color: ?Color = null,
    list_style_type: ListType = .disc,
    list_style_string: []const u8 = "",
    list_style_position: ListPosition = .outside,
    widows: u16 = 2,
    orphans: u16 = 2,
    tab_size: u16 = 8,
    border_collapse: BorderCollapse = .separate,
    border_spacing: Length = zero,
    caption_side: CaptionSide = .top,
};

pub const BorderStyle = enum { none, hidden, dotted, dashed, solid, double, groove, ridge, inset, outset };
pub const Float = enum { none, left, right, inline_start, inline_end };
pub const Clear = enum { none, left, right, both, inline_start, inline_end };
pub const BreakInside = enum { auto, avoid, avoid_page, avoid_column };
pub const UnicodeBidi = enum { normal, embed, isolate, bidi_override, isolate_override, plaintext };
pub const BoxSizing = enum { content_box, border_box };

/// Not inherited. A border is drawn only where its style is not `none` or
/// `hidden`; a null border colour is the colour of the text.
pub const Box = struct {
    padding_top: Length = zero,
    padding_right: Length = zero,
    padding_bottom: Length = zero,
    padding_left: Length = zero,
    border_top_width: Length = medium,
    border_right_width: Length = medium,
    border_bottom_width: Length = medium,
    border_left_width: Length = medium,
    border_top_style: BorderStyle = .none,
    border_right_style: BorderStyle = .none,
    border_bottom_style: BorderStyle = .none,
    border_left_style: BorderStyle = .none,
    border_top_color: ?Color = null,
    border_right_color: ?Color = null,
    border_bottom_color: ?Color = null,
    border_left_color: ?Color = null,
    /// Null for none.
    background_color: ?Color = null,
    /// Null for `auto` or `none`.
    width: ?Length = null,
    height: ?Length = null,
    min_width: ?Length = null,
    min_height: ?Length = null,
    max_width: ?Length = null,
    max_height: ?Length = null,
    box_sizing: BoxSizing = .content_box,
    float: Float = .none,
    clear: Clear = .none,
    break_inside: BreakInside = .auto,
    unicode_bidi: UnicodeBidi = .normal,

    /// Whether there is anything to draw or leave room for around the content.
    pub fn visible(b: Box) bool {
        if (b.background_color) |c| if (c.a != 0) return true;
        for ([_]BorderStyle{ b.border_top_style, b.border_right_style, b.border_bottom_style, b.border_left_style }) |s| {
            if (s != .none and s != .hidden) return true;
        }
        return !(b.padding_top.isZero() and b.padding_right.isZero() and b.padding_bottom.isZero() and b.padding_left.isZero());
    }
};

/// Whether `value` is the keyword `tag` names, with `-` for `_`.
fn is(k: []const u8, tag: []const u8) bool {
    if (k.len != tag.len) return false;
    for (k, tag) |a, b| {
        if (std.ascii.toLower(a) != if (b == '_') '-' else b) return false;
    }
    return true;
}

fn ident(v: css.Value) ?[]const u8 {
    return if (v == .token and v.token.type == .ident) v.token.value else null;
}

pub fn enumValue(comptime E: type, v: css.Value) ?E {
    const k = ident(v) orelse return null;
    inline for (std.enums.values(E)) |e| {
        if (is(k, @tagName(e))) return e;
    }
    return null;
}

fn word(v: css.Value, words: []const []const u8) bool {
    const k = ident(v) orelse return false;
    for (words) |w| if (std.ascii.eqlIgnoreCase(k, w)) return true;
    return false;
}

/// A length that may not be negative.
fn size(v: css.Value, units: Units) ?Length {
    var l = values.length(v, units) orelse return null;
    switch (l) {
        .em, .percent => |*n| if (n.* < 0) {
            // A calculation is brought into range; a number written so is not.
            if (v == .token) return null;
            n.* = 0;
        },
        .mixed => {},
    }
    return l;
}

fn count(v: css.Value, lowest: u16) ?u16 {
    const n = values.number(v, .{}) orelse return null;
    if (!(n >= @as(f64, @floatFromInt(lowest)) and n <= 1000) or n != @floor(n)) return null;
    return @intFromFloat(n);
}

fn lineHeight(v: css.Value, units: Units) ?LineHeight {
    if (word(v, &.{"normal"})) return .normal;
    if (values.number(v, units)) |n| return if (n >= 0) .{ .number = values.clamp(n) } else null;
    return switch (size(v, units) orelse return null) {
        .em => |e| .{ .em = e },
        // A percentage is of the element's own font size, and then inherited
        // as that length.
        .percent => |p| .{ .em = values.clamp(@as(f64, p) / 100 * units.em) },
        .mixed => |m| .{ .em = values.clamp(@as(f64, m.percent) / 100 * units.em + m.em) },
    };
}

fn stretch(v: css.Value) ?f32 {
    const keywords = [_]struct { []const u8, f32 }{
        .{ "ultra-condensed", 50 }, .{ "extra-condensed", 62.5 }, .{ "condensed", 75 }, .{ "semi-condensed", 87.5 },
        .{ "normal", 100 },         .{ "semi-expanded", 112.5 },  .{ "expanded", 125 }, .{ "extra-expanded", 150 },
        .{ "ultra-expanded", 200 },
    };
    for (keywords) |k| if (word(v, &.{k[0]})) return k[1];
    if (v == .token and v.token.type == .percentage and v.token.number >= 0) return values.clamp(v.token.number);
    return null;
}

/// `filled || open` and one of the marks.
fn emphasis(list: []const css.Value) ?Emphasis {
    var out: Emphasis = .{};
    var seen = false;
    var named = false;
    for (list) |v| {
        const k = ident(v) orelse continue;
        if (std.ascii.eqlIgnoreCase(k, "none")) return .{};
        if (std.ascii.eqlIgnoreCase(k, "open")) out.open = true else if (std.ascii.eqlIgnoreCase(k, "filled")) out.open = false else {
            out.mark = enumValue(@TypeOf(out.mark), v) orelse return null;
            named = true;
        }
        seen = true;
    }
    if (!seen) return null;
    if (!named) out.mark = .circle;
    return out;
}

/// Sets one field of `Typography` or `Box` from a value; a value that does not
/// fit leaves it alone. `current` is the element's text colour.
pub fn set(comptime name: []const u8, out: anytype, list: []const css.Value, units: Units) void {
    if (list.len == 0) return;
    const v = list[0];
    const field = &@field(out, name);
    const T = @TypeOf(field.*);
    if (comptime std.mem.eql(u8, name, "line_height")) {
        if (lineHeight(v, units)) |x| field.* = x;
    } else if (comptime std.mem.eql(u8, name, "font_stretch")) {
        if (stretch(v)) |x| field.* = x;
    } else if (comptime std.mem.eql(u8, name, "list_style_type")) {
        if (v == .token and v.token.type == .string) {
            out.list_style_type = .string;
            out.list_style_string = v.token.value;
        } else if (enumValue(ListType, v)) |x| {
            if (x != .string) field.* = x;
        }
    } else if (comptime std.mem.eql(u8, name, "list_style_string")) {
        // Set together with the type.
    } else if (comptime std.mem.eql(u8, name, "text_emphasis_style")) {
        if (emphasis(list)) |x| field.* = x;
    } else if (comptime std.mem.eql(u8, name, "letter_spacing") or std.mem.eql(u8, name, "word_spacing")) {
        if (word(v, &.{"normal"})) field.* = zero else if (values.length(v, units)) |x| field.* = x;
    } else if (T == Length) {
        // The width of a border has names.
        if (comptime std.mem.endsWith(u8, name, "_width")) {
            if (word(v, &.{"thin"})) field.* = .{ .em = 1.0 / 16.0 };
            if (word(v, &.{"medium"})) field.* = medium;
            if (word(v, &.{"thick"})) field.* = .{ .em = 5.0 / 16.0 };
        }
        if (size(v, units)) |x| field.* = x;
    } else if (T == ?Length) {
        // Sizes that follow the content are left to the layout, as `auto`.
        if (size(v, units)) |x| field.* = x else field.* = null;
    } else if (T == ?Color) {
        if (word(v, &.{"currentcolor"})) {
            field.* = null;
        } else if (values.color(v)) |x| field.* = x;
    } else if (T == u16) {
        const lowest: u16 = if (comptime std.mem.eql(u8, name, "tab_size")) 0 else 1;
        if (count(v, lowest)) |x| field.* = x;
    } else if (enumValue(T, v)) |x| field.* = x;
}

/// The marker of a list item: a symbol, or `ordinal` written in the list's
/// style with a full stop. "" for none, or where a number is needed and there
/// is none. `string` is `Typography.list_style_string`.
pub fn marker(buffer: *[32]u8, list_type: ListType, string: []const u8, ordinal: ?u32) []const u8 {
    switch (list_type) {
        .disc => return "\u{2022}",
        .circle => return "\u{25E6}",
        .square => return "\u{25AA}",
        .disclosure_open => return "\u{25BE}",
        .disclosure_closed => return "\u{25B8}",
        .string => return string,
        .none => return "",
        else => {},
    }
    const n = ordinal orelse return "";
    const written = number(buffer[0 .. buffer.len - 1], list_type, n);
    buffer[written.len] = '.';
    return buffer[0 .. written.len + 1];
}

/// `n` in a counter style, or the symbol of one that is a symbol.
pub fn counter(buffer: *[32]u8, list_type: ListType, n: i64) []const u8 {
    switch (list_type) {
        .disc, .circle, .square, .disclosure_open, .disclosure_closed => return marker(buffer, list_type, "", null),
        .string, .none => return "",
        else => {},
    }
    const value = std.math.cast(u32, n) orelse return std.fmt.bufPrint(buffer, "{d}", .{n}) catch unreachable;
    return number(buffer[0 .. buffer.len - 1], list_type, value);
}

fn number(buffer: []u8, list_type: ListType, n: u32) []const u8 {
    switch (list_type) {
        .lower_alpha, .lower_latin => if (alphabetic(buffer, n, &latin_lower)) |out| return out,
        .upper_alpha, .upper_latin => if (alphabetic(buffer, n, &latin_upper)) |out| return out,
        .lower_greek => if (alphabetic(buffer, n, &greek)) |out| return out,
        .lower_roman => if (roman(buffer, n, false)) |out| return out,
        .upper_roman => if (roman(buffer, n, true)) |out| return out,
        .decimal_leading_zero => return std.fmt.bufPrint(buffer, "{d:0>2}", .{n}) catch unreachable,
        else => {},
    }
    // What a style cannot write is written in decimal (Counter Styles §2).
    return std.fmt.bufPrint(buffer, "{d}", .{n}) catch unreachable;
}

const latin_lower = letters('a');
const latin_upper = letters('A');
const greek = [_]u21{ 'α', 'β', 'γ', 'δ', 'ε', 'ζ', 'η', 'θ', 'ι', 'κ', 'λ', 'μ', 'ν', 'ξ', 'ο', 'π', 'ρ', 'σ', 'τ', 'υ', 'φ', 'χ', 'ψ', 'ω' };

fn letters(first: u21) [26]u21 {
    var out: [26]u21 = undefined;
    for (&out, 0..) |*c, i| c.* = first + @as(u21, @intCast(i));
    return out;
}

/// a, b ... z, aa, ab ...
fn alphabetic(buffer: []u8, ordinal: u32, symbols: []const u21) ?[]const u8 {
    if (ordinal == 0) return null;
    var digits: [8]u21 = undefined;
    var n = ordinal;
    var count_: usize = 0;
    while (n != 0) : (count_ += 1) {
        if (count_ == digits.len) return null;
        n -= 1;
        digits[count_] = symbols[n % symbols.len];
        n /= @intCast(symbols.len);
    }
    var at: usize = 0;
    while (count_ != 0) {
        count_ -= 1;
        at += std.unicode.utf8Encode(digits[count_], buffer[at..]) catch unreachable;
    }
    return buffer[0..at];
}

fn roman(buffer: []u8, ordinal: u32, upper: bool) ?[]const u8 {
    if (ordinal == 0 or ordinal > 3999) return null;
    const parts = [_]struct { u32, []const u8 }{
        .{ 1000, "m" }, .{ 900, "cm" }, .{ 500, "d" }, .{ 400, "cd" }, .{ 100, "c" }, .{ 90, "xc" }, .{ 50, "l" },
        .{ 40, "xl" },  .{ 10, "x" },   .{ 9, "ix" },  .{ 5, "v" },    .{ 4, "iv" },  .{ 1, "i" },
    };
    var n = ordinal;
    var at: usize = 0;
    for (parts) |p| while (n >= p[0]) {
        n -= p[0];
        @memcpy(buffer[at..][0..p[1].len], p[1]);
        at += p[1].len;
    };
    if (upper) {
        for (buffer[0..at]) |*c| c.* = std.ascii.toUpper(c.*);
    }
    return buffer[0..at];
}

test "list markers" {
    const testing = std.testing;
    var buffer: [32]u8 = undefined;
    const cases = [_]struct { ListType, ?u32, []const u8 }{
        .{ .decimal, 7, "7." },              .{ .decimal_leading_zero, 7, "07." },        .{ .lower_alpha, 1, "a." },
        .{ .lower_alpha, 26, "z." },         .{ .upper_alpha, 27, "AA." },                .{ .lower_latin, 28, "ab." },
        .{ .lower_greek, 25, "αα." },
        .{ .lower_roman, 1999, "mcmxcix." }, .{ .upper_roman, 3888, "MMMDCCCLXXXVIII." }, .{ .upper_roman, 4000, "4000." },
        .{ .lower_alpha, 0, "0." },          .{ .decimal, null, "" },                     .{ .disc, null, "\u{2022}" },
        .{ .none, 3, "" },                   .{ .lower_greek, std.math.maxInt(u32), "" },
    };
    for (cases) |case| {
        const got = marker(&buffer, case[0], "", case[1]);
        if (case[1] == std.math.maxInt(u32)) {
            try testing.expect(got.len != 0);
        } else try testing.expectEqualStrings(case[2], got);
    }
}
