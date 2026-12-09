// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Counter styles (CSS Counter Styles 3): the ones the standard names, the
//! ones `@counter-style` defines, and `symbols()`.
//!
//! The styles of the standard that need rules this file does not have (the
//! Armenian, Georgian, Hebrew, Ethiopic, Chinese and Korean ones) are not
//! here; a name that no style defines is written in decimal.

const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

const css = @import("../css/parser.zig");

pub const System = enum { cyclic, numeric, alphabetic, symbolic, additive, fixed, extends };
pub const Tuple = struct { weight: u32, symbol: []const u8 };
/// A null bound is infinite.
pub const Bound = struct { lo: ?i64, hi: ?i64 };
pub const Pad = struct { length: u32, symbol: []const u8 };

/// A counter style. A descriptor that is null was not given.
pub const Style = struct {
    system: System = .symbolic,
    /// The first counter value of a `fixed` style.
    first: i64 = 1,
    extends: []const u8 = "",
    symbols: []const []const u8 = &.{},
    additive: []const Tuple = &.{},
    negative: ?[2][]const u8 = null,
    prefix: ?[]const u8 = null,
    suffix: ?[]const u8 = null,
    /// Null for `auto`.
    range: ?[]const Bound = null,
    pad: ?Pad = null,
    fallback: ?[]const u8 = null,
};

pub const Named = struct { name: []const u8, style: Style };

const max_symbols = 512;
const max_symbol = 64;
const max_output = 512;
const max_depth = 8;

// ------------------------------------------------------------- the standard

fn digitsFrom(comptime zero: u21) []const []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        var out: [10][]const u8 = undefined;
        for (&out, 0..) |*o, i| o.* = std.fmt.comptimePrint("{u}", .{@as(u21, zero + i)});
        const done = out;
        return &done;
    }
}

fn listOf(comptime chars: []const u21) []const []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        var out: [chars.len][]const u8 = undefined;
        for (&out, chars) |*o, c| o.* = std.fmt.comptimePrint("{u}", .{c});
        const done = out;
        return &done;
    }
}

fn numeric(comptime zero: u21) Style {
    return .{ .system = .numeric, .symbols = digitsFrom(zero), .suffix = "." };
}

fn alphabetic(comptime chars: []const u21, comptime suffix: []const u8) Style {
    return .{ .system = .alphabetic, .symbols = listOf(chars), .suffix = suffix };
}

fn letters(comptime first: u8) []const u21 {
    comptime {
        var out: [26]u21 = undefined;
        for (&out, 0..) |*c, i| c.* = first + i;
        const done = out;
        return &done;
    }
}

const roman_lower = [_]Tuple{
    .{ .weight = 1000, .symbol = "m" }, .{ .weight = 900, .symbol = "cm" }, .{ .weight = 500, .symbol = "d" }, .{ .weight = 400, .symbol = "cd" },
    .{ .weight = 100, .symbol = "c" },  .{ .weight = 90, .symbol = "xc" },  .{ .weight = 50, .symbol = "l" },  .{ .weight = 40, .symbol = "xl" },
    .{ .weight = 10, .symbol = "x" },   .{ .weight = 9, .symbol = "ix" },   .{ .weight = 5, .symbol = "v" },   .{ .weight = 4, .symbol = "iv" },
    .{ .weight = 1, .symbol = "i" },
};
const roman_upper = [_]Tuple{
    .{ .weight = 1000, .symbol = "M" }, .{ .weight = 900, .symbol = "CM" }, .{ .weight = 500, .symbol = "D" }, .{ .weight = 400, .symbol = "CD" },
    .{ .weight = 100, .symbol = "C" },  .{ .weight = 90, .symbol = "XC" },  .{ .weight = 50, .symbol = "L" },  .{ .weight = 40, .symbol = "XL" },
    .{ .weight = 10, .symbol = "X" },   .{ .weight = 9, .symbol = "IX" },   .{ .weight = 5, .symbol = "V" },   .{ .weight = 4, .symbol = "IV" },
    .{ .weight = 1, .symbol = "I" },
};
const roman_range = [_]Bound{.{ .lo = 1, .hi = 3999 }};

const greek_lower = [_]u21{ 'α', 'β', 'γ', 'δ', 'ε', 'ζ', 'η', 'θ', 'ι', 'κ', 'λ', 'μ', 'ν', 'ξ', 'ο', 'π', 'ρ', 'σ', 'τ', 'υ', 'φ', 'χ', 'ψ', 'ω' };
const hiragana = [_]u21{
    'あ',
    'い',
    'う',
    'え',
    'お',
    'か',
    'き',
    'く',
    'け',
    'こ',
    'さ',
    'し',
    'す',
    'せ',
    'そ',
    'た',
    'ち',
    'つ',
    'て',
    'と',
    'な',
    'に',
    'ぬ',
    'ね',
    'の',
    'は',
    'ひ',
    'ふ',
    'へ',
    'ほ',
    'ま',
    'み',
    'む',
    'め',
    'も',
    'や',
    'ゆ',
    'よ',
    'ら',
    'り',
    'る',
    'れ',
    'ろ',
    'わ',
    'ゐ',
    'ゑ',
    'を',
    'ん',
};
const katakana = [_]u21{
    'ア',
    'イ',
    'ウ',
    'エ',
    'オ',
    'カ',
    'キ',
    'ク',
    'ケ',
    'コ',
    'サ',
    'シ',
    'ス',
    'セ',
    'ソ',
    'タ',
    'チ',
    'ツ',
    'テ',
    'ト',
    'ナ',
    'ニ',
    'ヌ',
    'ネ',
    'ノ',
    'ハ',
    'ヒ',
    'フ',
    'ヘ',
    'ホ',
    'マ',
    'ミ',
    'ム',
    'メ',
    'モ',
    'ヤ',
    'ユ',
    'ヨ',
    'ラ',
    'リ',
    'ル',
    'レ',
    'ロ',
    'ワ',
    'ヰ',
    'ヱ',
    'ヲ',
    'ン',
};
const hiragana_iroha = [_]u21{
    'い',
    'ろ',
    'は',
    'に',
    'ほ',
    'へ',
    'と',
    'ち',
    'り',
    'ぬ',
    'る',
    'を',
    'わ',
    'か',
    'よ',
    'た',
    'れ',
    'そ',
    'つ',
    'ね',
    'な',
    'ら',
    'む',
    'う',
    'ゐ',
    'の',
    'お',
    'く',
    'や',
    'ま',
    'け',
    'ふ',
    'こ',
    'え',
    'て',
    'あ',
    'さ',
    'き',
    'ゆ',
    'め',
    'み',
    'し',
    'ゑ',
    'ひ',
    'も',
    'せ',
    'す',
};
const katakana_iroha = [_]u21{
    'イ',
    'ロ',
    'ハ',
    'ニ',
    'ホ',
    'ヘ',
    'ト',
    'チ',
    'リ',
    'ヌ',
    'ル',
    'ヲ',
    'ワ',
    'カ',
    'ヨ',
    'タ',
    'レ',
    'ソ',
    'ツ',
    'ネ',
    'ナ',
    'ラ',
    'ム',
    'ウ',
    'ヰ',
    'ノ',
    'オ',
    'ク',
    'ヤ',
    'マ',
    'ケ',
    'フ',
    'コ',
    'エ',
    'テ',
    'ア',
    'サ',
    'キ',
    'ユ',
    'メ',
    'ミ',
    'シ',
    'ヱ',
    'ヒ',
    'モ',
    'セ',
    'ス',
};
const earthly_branch = [_]u21{ '子', '丑', '寅', '卯', '辰', '巳', '午', '未', '申', '酉', '戌', '亥' };
const heavenly_stem = [_]u21{ '甲', '乙', '丙', '丁', '戊', '己', '庚', '辛', '壬', '癸' };
const cjk_digits = [_]u21{ '〇', '一', '二', '三', '四', '五', '六', '七', '八', '九' };

const circle_symbol = [_][]const u8{"\u{25E6}"};
const disc_symbol = [_][]const u8{"\u{2022}"};
const square_symbol = [_][]const u8{"\u{25AA}"};
const open_symbol = [_][]const u8{"\u{25BE}"};
const closed_symbol = [_][]const u8{"\u{25B8}"};

pub const builtins = [_]Named{
    .{ .name = "decimal", .style = numeric('0') },
    .{ .name = "decimal-leading-zero", .style = .{ .system = .numeric, .symbols = digitsFrom('0'), .pad = .{ .length = 2, .symbol = "0" }, .suffix = "." } },
    .{ .name = "lower-roman", .style = .{ .system = .additive, .additive = &roman_lower, .range = &roman_range, .suffix = "." } },
    .{ .name = "upper-roman", .style = .{ .system = .additive, .additive = &roman_upper, .range = &roman_range, .suffix = "." } },
    .{ .name = "lower-alpha", .style = alphabetic(letters('a'), ".") },
    .{ .name = "lower-latin", .style = alphabetic(letters('a'), ".") },
    .{ .name = "upper-alpha", .style = alphabetic(letters('A'), ".") },
    .{ .name = "upper-latin", .style = alphabetic(letters('A'), ".") },
    .{ .name = "lower-greek", .style = alphabetic(&greek_lower, ".") },
    .{ .name = "disc", .style = .{ .system = .cyclic, .symbols = &disc_symbol, .suffix = " " } },
    .{ .name = "circle", .style = .{ .system = .cyclic, .symbols = &circle_symbol, .suffix = " " } },
    .{ .name = "square", .style = .{ .system = .cyclic, .symbols = &square_symbol, .suffix = " " } },
    .{ .name = "disclosure-open", .style = .{ .system = .cyclic, .symbols = &open_symbol, .suffix = " " } },
    .{ .name = "disclosure-closed", .style = .{ .system = .cyclic, .symbols = &closed_symbol, .suffix = " " } },
    .{ .name = "arabic-indic", .style = numeric(0x660) },
    .{ .name = "persian", .style = numeric(0x6F0) },
    .{ .name = "devanagari", .style = numeric(0x966) },
    .{ .name = "bengali", .style = numeric(0x9E6) },
    .{ .name = "gurmukhi", .style = numeric(0xA66) },
    .{ .name = "gujarati", .style = numeric(0xAE6) },
    .{ .name = "oriya", .style = numeric(0xB66) },
    .{ .name = "tamil", .style = numeric(0xBE6) },
    .{ .name = "telugu", .style = numeric(0xC66) },
    .{ .name = "kannada", .style = numeric(0xCE6) },
    .{ .name = "malayalam", .style = numeric(0xD66) },
    .{ .name = "thai", .style = numeric(0xE50) },
    .{ .name = "lao", .style = numeric(0xED0) },
    .{ .name = "tibetan", .style = numeric(0xF20) },
    .{ .name = "myanmar", .style = numeric(0x1040) },
    .{ .name = "khmer", .style = numeric(0x17E0) },
    .{ .name = "cambodian", .style = numeric(0x17E0) },
    .{ .name = "mongolian", .style = numeric(0x1810) },
    .{ .name = "hiragana", .style = alphabetic(&hiragana, "、") },
    .{ .name = "katakana", .style = alphabetic(&katakana, "、") },
    .{ .name = "hiragana-iroha", .style = alphabetic(&hiragana_iroha, "、") },
    .{ .name = "katakana-iroha", .style = alphabetic(&katakana_iroha, "、") },
    .{ .name = "cjk-earthly-branch", .style = .{ .system = .fixed, .symbols = listOf(&earthly_branch), .suffix = "、" } },
    .{ .name = "cjk-heavenly-stem", .style = .{ .system = .fixed, .symbols = listOf(&heavenly_stem), .suffix = "、" } },
    .{ .name = "cjk-decimal", .style = .{ .system = .numeric, .symbols = listOf(&cjk_digits), .suffix = "、" } },
};

/// The standard's style of this name.
pub fn builtin(name: []const u8) ?Style {
    for (builtins) |b| if (std.ascii.eqlIgnoreCase(b.name, name)) return b.style;
    return null;
}

/// The style of this name: the last that a sheet defines, or the standard's.
pub fn find(table: []const Named, name: []const u8) ?Style {
    var i = table.len;
    while (i != 0) {
        i -= 1;
        if (mem.eql(u8, table[i].name, name)) return table[i].style;
    }
    return builtin(name);
}

// ------------------------------------------------------------- the writing

fn resolve(table: []const Named, s: Style, depth: u32) Style {
    if (s.system != .extends) return s;
    var base = if (depth >= max_depth) builtins[0].style else resolve(table, find(table, s.extends) orelse builtins[0].style, depth + 1);
    if (s.negative) |x| base.negative = x;
    if (s.prefix) |x| base.prefix = x;
    if (s.suffix) |x| base.suffix = x;
    if (s.range) |x| base.range = x;
    if (s.pad) |x| base.pad = x;
    if (s.fallback) |x| base.fallback = x;
    return base;
}

fn inRange(s: Style, n: i64) bool {
    if (s.range) |bounds| {
        for (bounds) |b| {
            if ((b.lo == null or n >= b.lo.?) and (b.hi == null or n <= b.hi.?)) return true;
        }
        return false;
    }
    return switch (s.system) {
        .alphabetic, .symbolic => n >= 1,
        .additive => n >= 0,
        else => true,
    };
}

fn codePoints(bytes: []const u8) usize {
    var n: usize = 0;
    for (bytes) |c| {
        if (c & 0xc0 != 0x80) n += 1;
    }
    return n;
}

/// The representation of `n` before any sign or padding, without falling back;
/// false for what the style cannot write.
fn initial(a: Allocator, out: *std.ArrayList(u8), s: Style, n: i64) Allocator.Error!bool {
    const len: u64 = s.symbols.len;
    const magnitude: u64 = @abs(n);
    switch (s.system) {
        .cyclic => {
            if (len == 0) return false;
            try out.appendSlice(a, s.symbols[@intCast(@mod(n - 1, @as(i64, @intCast(len))))]);
        },
        .fixed => {
            const d = n -% s.first;
            if (d < 0 or d >= len) return false;
            try out.appendSlice(a, s.symbols[@intCast(d)]);
        },
        .numeric => {
            if (len < 2) return false;
            if (magnitude == 0) {
                try out.appendSlice(a, s.symbols[0]);
                return true;
            }
            var digits: [70]u64 = undefined;
            var count: usize = 0;
            var m = magnitude;
            while (m != 0) : (count += 1) {
                if (count == digits.len) return false;
                digits[count] = m % len;
                m /= len;
            }
            while (count != 0) {
                count -= 1;
                try out.appendSlice(a, s.symbols[@intCast(digits[count])]);
            }
        },
        .alphabetic => {
            if (len < 2 or magnitude == 0) return false;
            var digits: [70]u64 = undefined;
            var count: usize = 0;
            var m = magnitude;
            while (m != 0) : (count += 1) {
                if (count == digits.len) return false;
                m -= 1;
                digits[count] = m % len;
                m /= len;
            }
            while (count != 0) {
                count -= 1;
                try out.appendSlice(a, s.symbols[@intCast(digits[count])]);
            }
        },
        .symbolic => {
            if (len == 0 or magnitude == 0) return false;
            const symbol = s.symbols[@intCast((magnitude - 1) % len)];
            const repeats = (magnitude - 1) / len + 1;
            if (repeats * @max(symbol.len, 1) > max_output) return false;
            for (0..@intCast(repeats)) |_| try out.appendSlice(a, symbol);
        },
        .additive => {
            var m = magnitude;
            if (m == 0) {
                for (s.additive) |t| if (t.weight == 0) {
                    try out.appendSlice(a, t.symbol);
                    return true;
                };
                return false;
            }
            for (s.additive) |t| {
                if (t.weight == 0 or m < t.weight) continue;
                const repeats = m / t.weight;
                if (out.items.len + repeats * @max(t.symbol.len, 1) > max_output) return false;
                for (0..@intCast(repeats)) |_| try out.appendSlice(a, t.symbol);
                m %= t.weight;
            }
            if (m != 0) return false;
        },
        .extends => return false,
    }
    return true;
}

/// `n` in the style, as a counter shows it: signed, padded, and in the
/// fallback style if this one cannot write it.
pub fn write(a: Allocator, out: *std.ArrayList(u8), table: []const Named, style: Style, n: i64, depth: u32) Allocator.Error!void {
    const s = resolve(table, style, 0);
    var rep: std.ArrayList(u8) = .empty;
    defer rep.deinit(a);
    var written = false;
    if (inRange(s, n)) {
        const signed = n < 0 and s.system != .cyclic and s.system != .fixed;
        if (signed) {
            const neg: [2][]const u8 = s.negative orelse .{ "-", "" };
            try rep.appendSlice(a, neg[0]);
        }
        const start = rep.items.len;
        if (try initial(a, &rep, s, n)) {
            written = true;
            if (signed) {
                const neg: [2][]const u8 = s.negative orelse .{ "-", "" };
                try rep.appendSlice(a, neg[1]);
            }
            if (s.pad) |pad| {
                var have = codePoints(rep.items);
                const symbol_length = codePoints(pad.symbol);
                var fill: std.ArrayList(u8) = .empty;
                defer fill.deinit(a);
                while (have < pad.length and symbol_length != 0 and fill.items.len < max_output) {
                    try fill.appendSlice(a, pad.symbol);
                    have += symbol_length;
                }
                try rep.insertSlice(a, 0, fill.items);
            }
        } else rep.shrinkRetainingCapacity(start);
    }
    if (written) return out.appendSlice(a, rep.items);
    // What a style cannot write is written in another (§2.2).
    if (depth >= max_depth) return out.print(a, "{d}", .{n});
    const next = find(table, s.fallback orelse "decimal") orelse builtins[0].style;
    return write(a, out, table, next, n, depth + 1);
}

/// What a list item shows: the counter between the style's prefix and suffix.
pub fn marker(a: Allocator, out: *std.ArrayList(u8), table: []const Named, style: Style, n: i64) Allocator.Error!void {
    const s = resolve(table, style, 0);
    try out.appendSlice(a, s.prefix orelse "");
    try write(a, out, table, style, n, 0);
    try out.appendSlice(a, s.suffix orelse ". ");
}

// ------------------------------------------------------------- the parsing

fn blank(v: css.Value) bool {
    return v == .token and v.token.type == .whitespace;
}

fn isIdent(v: css.Value, name: []const u8) bool {
    return v == .token and v.token.type == .ident and std.ascii.eqlIgnoreCase(v.token.value, name);
}

fn symbolOf(a: Allocator, v: css.Value) Allocator.Error!?[]const u8 {
    if (v != .token) return null;
    if (v.token.type != .string and v.token.type != .ident) return null;
    if (v.token.value.len > max_symbol) return null;
    return try a.dupe(u8, v.token.value);
}

fn integerOf(v: css.Value) ?i64 {
    if (v != .token or v.token.type != .number or !v.token.integer) return null;
    return @intFromFloat(std.math.clamp(v.token.number, -1e12, 1e12));
}

/// The values of a descriptor without white space, split at commas.
const Parts = struct {
    values: []const css.Value,
    at: usize = 0,

    fn next(p: *Parts) ?[]const css.Value {
        if (p.at > p.values.len) return null;
        const from = p.at;
        var i = from;
        while (i < p.values.len and !(p.values[i] == .token and p.values[i].token.type == .comma)) i += 1;
        p.at = i + 1;
        return p.values[from..i];
    }
};

fn compact(a: Allocator, values: []const css.Value) Allocator.Error![]const css.Value {
    var out: std.ArrayList(css.Value) = .empty;
    for (values) |v| if (!blank(v)) try out.append(a, v);
    return out.items;
}

fn symbolList(a: Allocator, values: []const css.Value) Allocator.Error!?[]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (values) |v| {
        if (out.items.len == max_symbols) return null;
        try out.append(a, try symbolOf(a, v) orelse return null);
    }
    return out.items;
}

/// The counter style a `@counter-style` rule's descriptors define; null if it
/// defines none.
pub fn parse(a: Allocator, declarations: []const css.Declaration) Allocator.Error!?Style {
    var s: Style = .{};
    var have_symbols = false;
    var have_additive = false;
    for (declarations) |d| {
        const values = try compact(a, d.value);
        if (values.len == 0) continue;
        const name = d.name;
        const eql = std.ascii.eqlIgnoreCase;
        if (eql(name, "system")) {
            const kind = values[0];
            if (kind != .token or kind.token.type != .ident) continue;
            const word = std.meta.stringToEnum(System, std.ascii.lowerString(try a.alloc(u8, kind.token.value.len), kind.token.value)) orelse continue;
            switch (word) {
                .fixed => {
                    if (values.len > 2) continue;
                    s.first = if (values.len == 2) (integerOf(values[1]) orelse continue) else 1;
                    s.system = .fixed;
                },
                .extends => {
                    if (values.len != 2 or values[1] != .token or values[1].token.type != .ident) continue;
                    if (isIdent(values[1], "none") or std.ascii.eqlIgnoreCase(values[1].token.value, "inherit")) continue;
                    s.system = .extends;
                    s.extends = try a.dupe(u8, values[1].token.value);
                },
                else => {
                    if (values.len != 1) continue;
                    s.system = word;
                },
            }
        } else if (eql(name, "symbols")) {
            s.symbols = try symbolList(a, values) orelse continue;
            have_symbols = true;
        } else if (eql(name, "additive-symbols")) {
            var tuples: std.ArrayList(Tuple) = .empty;
            var parts: Parts = .{ .values = values };
            var ok = true;
            while (parts.next()) |pair| {
                if (pair.len != 2 or tuples.items.len == max_symbols) {
                    ok = false;
                    break;
                }
                const weight_first = integerOf(pair[0]) != null;
                const weight = integerOf(pair[if (weight_first) 0 else 1]) orelse {
                    ok = false;
                    break;
                };
                const symbol = try symbolOf(a, pair[if (weight_first) 1 else 0]) orelse {
                    ok = false;
                    break;
                };
                if (weight < 0 or weight > std.math.maxInt(u32) or (tuples.items.len != 0 and weight >= tuples.items[tuples.items.len - 1].weight)) {
                    ok = false;
                    break;
                }
                try tuples.append(a, .{ .weight = @intCast(weight), .symbol = symbol });
            }
            if (!ok or tuples.items.len == 0) continue;
            s.additive = tuples.items;
            have_additive = true;
        } else if (eql(name, "negative")) {
            if (values.len > 2) continue;
            const first = try symbolOf(a, values[0]) orelse continue;
            const second = if (values.len == 2) (try symbolOf(a, values[1]) orelse continue) else "";
            s.negative = .{ first, second };
        } else if (eql(name, "prefix")) {
            if (values.len == 1) s.prefix = try symbolOf(a, values[0]) orelse continue;
        } else if (eql(name, "suffix")) {
            if (values.len == 1) s.suffix = try symbolOf(a, values[0]) orelse continue;
        } else if (eql(name, "range")) {
            if (values.len == 1 and isIdent(values[0], "auto")) {
                s.range = null;
                continue;
            }
            var bounds: std.ArrayList(Bound) = .empty;
            var parts: Parts = .{ .values = values };
            var ok = true;
            while (parts.next()) |pair| {
                if (pair.len != 2 or bounds.items.len == 64) {
                    ok = false;
                    break;
                }
                var limits: [2]?i64 = undefined;
                for (pair, &limits) |v, *o| {
                    if (isIdent(v, "infinite")) {
                        o.* = null;
                    } else o.* = integerOf(v) orelse {
                        ok = false;
                        break;
                    };
                }
                if (!ok) break;
                if (limits[0] != null and limits[1] != null and limits[0].? > limits[1].?) {
                    ok = false;
                    break;
                }
                try bounds.append(a, .{ .lo = limits[0], .hi = limits[1] });
            }
            if (ok and bounds.items.len != 0) s.range = bounds.items;
        } else if (eql(name, "pad")) {
            if (values.len != 2) continue;
            const length_first = integerOf(values[0]) != null;
            const length = integerOf(values[if (length_first) 0 else 1]) orelse continue;
            const symbol = try symbolOf(a, values[if (length_first) 1 else 0]) orelse continue;
            if (length < 0 or length > 64) continue;
            s.pad = .{ .length = @intCast(length), .symbol = symbol };
        } else if (eql(name, "fallback")) {
            if (values.len == 1 and values[0] == .token and values[0].token.type == .ident and !isIdent(values[0], "none")) {
                s.fallback = try a.dupe(u8, values[0].token.value);
            }
        }
    }
    switch (s.system) {
        .cyclic, .symbolic, .fixed => if (!have_symbols or s.symbols.len == 0) return null,
        .numeric, .alphabetic => if (!have_symbols or s.symbols.len < 2) return null,
        .additive => if (!have_additive) return null,
        .extends => {},
    }
    return s;
}

/// `symbols(<type>? <symbol>+)`, as a style; null for one that is not valid.
pub fn fromSymbols(a: Allocator, g: *const css.Group) Allocator.Error!?Style {
    const values = try compact(a, g.values);
    var s: Style = .{ .suffix = " " };
    var from: usize = 0;
    if (values.len != 0 and values[0] == .token and values[0].token.type == .ident) {
        const word = std.meta.stringToEnum(System, std.ascii.lowerString(try a.alloc(u8, values[0].token.value.len), values[0].token.value));
        if (word) |w| {
            if (w == .additive or w == .extends or w == .fixed and false) return null;
            s.system = w;
            from = 1;
        }
    }
    s.symbols = try symbolList(a, values[from..]) orelse return null;
    const least: usize = if (s.system == .numeric or s.system == .alphabetic) 2 else 1;
    if (s.symbols.len < least) return null;
    return s;
}

/// What starts and divides an encoded `symbols()`: a private use character,
/// which survives the cleaning of text that a computed style's strings get.
pub const separator = "\u{E000}";

/// A `symbols()` value as bytes that a computed style can hold: the
/// separator, the type, and each symbol after a separator.
pub fn encodeSymbols(a: Allocator, g: *const css.Group) Allocator.Error!?[]const u8 {
    const s = try fromSymbols(a, g) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, separator);
    try out.appendSlice(a, @tagName(s.system));
    for (s.symbols) |symbol| {
        if (std.mem.indexOf(u8, symbol, separator) != null) return null;
        try out.appendSlice(a, separator);
        try out.appendSlice(a, symbol);
    }
    return out.items;
}

pub fn decodeSymbols(a: Allocator, bytes: []const u8) Allocator.Error!?Style {
    if (!mem.startsWith(u8, bytes, separator)) return null;
    var it = mem.splitSequence(u8, bytes[separator.len..], separator);
    const system = std.meta.stringToEnum(System, it.first()) orelse return null;
    var symbols: std.ArrayList([]const u8) = .empty;
    while (it.next()) |symbol| try symbols.append(a, symbol);
    return .{ .system = system, .symbols = symbols.items, .suffix = " " };
}

const testing = std.testing;

fn shown(table: []const Named, style: Style, n: i64) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try write(testing.allocator, &out, table, style, n, 0);
    return out.toOwnedSlice(testing.allocator);
}

test "the standard's styles" {
    const cases = [_]struct { []const u8, i64, []const u8 }{
        .{ "decimal", -12, "-12" },
        .{ "decimal-leading-zero", 7, "07" },
        // The sign counts towards the length of two.
        .{ "decimal-leading-zero", -7, "-7" },
        .{ "lower-roman", 1994, "mcmxciv" },
        .{ "upper-roman", 4000, "4000" },
        .{ "lower-alpha", 27, "aa" },
        .{ "lower-alpha", 0, "0" },
        .{ "arabic-indic", 205, "٢٠٥" },
        .{ "thai", 10, "๑๐" },
        .{ "hiragana", 1, "あ" },
        .{ "cjk-earthly-branch", 13, "13" },
        .{ "cjk-decimal", 42, "四二" },
        .{ "disc", 5, "\u{2022}" },
    };
    for (cases) |case| {
        const got = try shown(&.{}, builtin(case[0]).?, case[1]);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(case[2], got);
    }
}

test "systems, ranges, padding and fallbacks of a defined style" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = try css.parse(.block_contents, a, "system: symbolic; symbols: 'a' 'b'; range: 2 6; pad: 3 '.'; negative: '(' ')'; fallback: lower-roman", "", .{}, null);
    var declarations: std.ArrayList(css.Declaration) = .empty;
    for (parsed.value) |item| switch (item) {
        .declaration => |d| try declarations.append(a, d),
        else => {},
    };
    const s = (try parse(a, declarations.items)).?;
    const table = [_]Named{.{ .name = "ab", .style = s }};
    const cases = [_]struct { i64, []const u8 }{ .{ 2, "..b" }, .{ 3, ".aa" }, .{ 5, "aaa" }, .{ 1, "i" }, .{ 9, "ix" }, .{ -3, "-3" } };
    for (cases) |case| {
        const got = try shown(&table, s, case[0]);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(case[1], got);
    }
}

test "extends takes what it does not set" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const base: Style = .{ .system = .numeric, .symbols = &.{ "0", "1" } };
    const own: Style = .{ .system = .extends, .extends = "bin", .suffix = ")" };
    const table = [_]Named{.{ .name = "bin", .style = base }};
    const got = try shown(&table, own, 5);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings("101", got);
    // A cycle ends in decimal.
    const loop = [_]Named{.{ .name = "x", .style = .{ .system = .extends, .extends = "x" } }};
    const again = try shown(&loop, loop[0].style, 12);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings("12", again);
}

test "hostile styles are bounded" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const huge: Style = .{ .system = .symbolic, .symbols = &.{"x"} };
    const got = try shown(&.{}, huge, 1_000_000_000);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings("1000000000", got);
    const add: Style = .{ .system = .additive, .additive = &.{.{ .weight = 1, .symbol = "|" }} };
    const bars = try shown(&.{}, add, 100_000);
    defer testing.allocator.free(bars);
    try testing.expectEqualStrings("100000", bars);
}
