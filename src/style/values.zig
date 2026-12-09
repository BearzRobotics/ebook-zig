// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Lengths, numbers and colours: CSS Values and Units Level 4, including
//! `calc()`, `min()`, `max()`, `clamp()` and `abs()`, and CSS Color Level 4.
//!
//! Lengths come out in ems of the reader's base size (16px = 1em). Units that
//! depend on a font's own measurements are estimated: `ex` and `ch` as half an
//! em, `cap` as 0.7, `ic` as 1.

const std = @import("std");

const css = @import("../css/parser.zig");
const named = @import("colors.zig").table;
const Viewport = @import("media.zig").Viewport;

pub const Length = union(enum) {
    em: f32,
    percent: f32,
    /// From `calc()`: a percentage of the width laid out into, plus ems.
    mixed: struct { percent: f32, em: f32 },

    pub fn isZero(l: Length) bool {
        return switch (l) {
            .em, .percent => |n| n == 0,
            .mixed => |m| m.percent == 0 and m.em == 0,
        };
    }
};

pub const Color = struct { r: u8, g: u8, b: u8, a: u8 = 255 };

/// What relative units are worth.
pub const Units = struct {
    /// The font size `em` refers to, and the root's for `rem`.
    em: f32 = 1,
    rem: f32 = 1,
    /// For `vw` and the like, which mean nothing without it.
    viewport: ?Viewport = null,
};

/// Math functions nested deeper than this are not read.
const max_depth = 16;

fn ems(unit: []const u8, units: Units) ?f64 {
    const absolute = [_]struct { []const u8, f64 }{
        .{ "px", 1.0 / 16.0 }, .{ "pt", 1.0 / 12.0 }, .{ "pc", 1 },          .{ "in", 6 },
        .{ "cm", 6.0 / 2.54 }, .{ "mm", 0.6 / 2.54 }, .{ "q", 0.15 / 2.54 },
    };
    for (absolute) |u| if (std.ascii.eqlIgnoreCase(unit, u[0])) return u[1];
    const relative = [_]struct { []const u8, f64 }{
        .{ "em", 1 }, .{ "ex", 0.5 }, .{ "ch", 0.5 }, .{ "cap", 0.7 }, .{ "ic", 1 },
    };
    for (relative) |u| {
        if (std.ascii.eqlIgnoreCase(unit, u[0])) return u[1] * units.em;
        if (unit.len == u[0].len + 1 and std.ascii.toLower(unit[0]) == 'r' and std.ascii.eqlIgnoreCase(unit[1..], u[0])) return u[1] * units.rem;
    }
    const view = units.viewport orelse return null;
    // The small, large and dynamic viewports are all the one there is.
    var name = unit;
    if (name.len > 2 and std.mem.indexOfScalar(u8, "sld", std.ascii.toLower(name[0])) != null and std.ascii.toLower(name[1]) == 'v') name = name[1..];
    const parts = [_]struct { []const u8, f32 }{
        .{ "vw", view.width },                      .{ "vh", view.height },                     .{ "vi", view.width }, .{ "vb", view.height },
        .{ "vmin", @min(view.width, view.height) }, .{ "vmax", @max(view.width, view.height) },
    };
    for (parts) |p| if (std.ascii.eqlIgnoreCase(name, p[0])) return @as(f64, p[1]) / 100 / 16;
    return null;
}

/// What a math expression comes to: a plain number, or ems and a percentage.
const Quantity = struct {
    number: ?f64 = null,
    /// `number` is degrees.
    angle: bool = false,
    em: f64 = 0,
    percent: f64 = 0,
    has_em: bool = false,
    has_percent: bool = false,

    fn add(a: Quantity, b: Quantity, sign: f64) ?Quantity {
        if ((a.number == null) != (b.number == null) or a.angle != b.angle) return null;
        if (a.number) |n| return .{ .number = n + sign * b.number.?, .angle = a.angle };
        return .{
            .em = a.em + sign * b.em,
            .percent = a.percent + sign * b.percent,
            .has_em = a.has_em or b.has_em,
            .has_percent = a.has_percent or b.has_percent,
        };
    }

    fn scale(a: Quantity, by: f64) Quantity {
        var out = a;
        if (out.number) |*n| n.* *= by else {
            out.em *= by;
            out.percent *= by;
        }
        return out;
    }

    /// The one measure of a quantity that has only one, so that two can be
    /// compared.
    fn single(a: Quantity) ?f64 {
        if (a.number) |n| return n;
        if (a.has_em and a.has_percent) return null;
        return if (a.has_percent) a.percent else a.em;
    }

    /// `a` with its one measure `v`.
    fn with(a: Quantity, v: f64) Quantity {
        var out = a;
        if (out.number != null) out.number = v else if (out.has_percent) out.percent = v else out.em = v;
        return out;
    }

    fn comparable(a: Quantity, b: Quantity) bool {
        return (a.number == null) == (b.number == null) and a.angle == b.angle and a.has_em == b.has_em and a.has_percent == b.has_percent and a.single() != null;
    }
};

const Math = struct {
    values: []const css.Value,
    at: usize = 0,
    units: Units,
    depth: u32,

    /// The next value that is not white space.
    fn peek(m: *Math) ?css.Value {
        while (m.at < m.values.len) : (m.at += 1) {
            const v = m.values[m.at];
            if (v != .token or v.token.type != .whitespace) return v;
        }
        return null;
    }

    fn operator(m: *Math, marks: []const u8) ?u8 {
        const v = m.peek() orelse return null;
        if (v != .token or v.token.type != .delim or v.token.value.len != 1) return null;
        const c = v.token.value[0];
        if (std.mem.indexOfScalar(u8, marks, c) == null) return null;
        m.at += 1;
        return c;
    }

    fn sum(m: *Math) ?Quantity {
        var total = m.product() orelse return null;
        while (m.operator("+-")) |c| {
            const next = m.product() orelse return null;
            total = total.add(next, if (c == '+') 1 else -1) orelse return null;
        }
        return total;
    }

    fn product(m: *Math) ?Quantity {
        var total = m.term() orelse return null;
        while (m.operator("*/")) |c| {
            const next = m.term() orelse return null;
            if (c == '/') {
                const by = next.number orelse return null;
                if (next.angle) return null;
                total = total.scale(1 / by);
            } else if (next.number) |by| {
                // Only a plain number scales an angle.
                if (next.angle and (total.number == null or total.angle)) return null;
                total = total.scale(by);
                total.angle = total.angle or next.angle;
            } else {
                const by = total.number orelse return null;
                if (total.angle) return null;
                total = next.scale(by);
            }
        }
        return total;
    }

    fn term(m: *Math) ?Quantity {
        const v = m.peek() orelse return null;
        m.at += 1;
        return quantity(v, m.units, m.depth);
    }

    /// All of `values` as one expression.
    fn whole(values: []const css.Value, units: Units, depth: u32) ?Quantity {
        var m: Math = .{ .values = values, .units = units, .depth = depth };
        const out = m.sum() orelse return null;
        return if (m.peek() == null) out else null;
    }
};

fn quantity(v: css.Value, units: Units, depth: u32) ?Quantity {
    switch (v) {
        .token => |t| switch (t.type) {
            .number => return .{ .number = t.number },
            .percentage => return .{ .percent = t.number, .has_percent = true },
            .dimension => {
                const turns = [_]struct { []const u8, f64 }{ .{ "deg", 1 }, .{ "grad", 0.9 }, .{ "rad", 180.0 / std.math.pi }, .{ "turn", 360 } };
                for (turns) |u| {
                    if (std.ascii.eqlIgnoreCase(t.value, u[0])) return .{ .number = t.number * u[1], .angle = true };
                }
                const each = ems(t.value, units) orelse return null;
                return .{ .em = t.number * each, .has_em = true };
            },
            .ident => {
                if (std.ascii.eqlIgnoreCase(t.value, "pi")) return .{ .number = std.math.pi };
                if (std.ascii.eqlIgnoreCase(t.value, "e")) return .{ .number = std.math.e };
                if (std.ascii.eqlIgnoreCase(t.value, "nan")) return .{ .number = std.math.nan(f64) };
                if (std.ascii.eqlIgnoreCase(t.value, "infinity")) return .{ .number = std.math.inf(f64) };
                if (std.ascii.eqlIgnoreCase(t.value, "-infinity")) return .{ .number = -std.math.inf(f64) };
                return null;
            },
            else => return null,
        },
        .group => |g| {
            if (depth >= max_depth) return null;
            if (g.open == .open_paren or std.ascii.eqlIgnoreCase(g.name, "calc")) return Math.whole(g.values, units, depth + 1);
            return function(g, units, depth + 1);
        },
    }
}

const max_arguments = 8;

fn rounded(strategy: []const u8, a: f64, b: f64) f64 {
    if (b == 0 or std.math.isNan(a) or std.math.isNan(b) or std.math.isInf(a)) return std.math.nan(f64);
    if (std.math.isInf(b)) {
        // Which side of zero it falls on.
        if (std.ascii.eqlIgnoreCase(strategy, "up")) return if (a > 0) std.math.inf(f64) else if (a == 0) a else 0;
        if (std.ascii.eqlIgnoreCase(strategy, "down")) return if (a < 0) -std.math.inf(f64) else if (a == 0) a else 0;
        return 0;
    }
    const q = a / @abs(b);
    const n: f64 = if (std.ascii.eqlIgnoreCase(strategy, "up")) @ceil(q) else if (std.ascii.eqlIgnoreCase(strategy, "down")) @floor(q) else if (std.ascii.eqlIgnoreCase(strategy, "to-zero")) @trunc(q) else @floor(q + 0.5);
    return n * @abs(b);
}

fn function(g: *const css.Group, units: Units, depth: u32) ?Quantity {
    if (g.open != .function) return null;
    const names = [_][]const u8{ "min", "max", "clamp", "abs", "sign", "round", "mod", "rem", "sin", "cos", "tan", "asin", "acos", "atan", "atan2", "pow", "sqrt", "hypot", "log", "exp" };
    const which = for (names, 0..) |n, i| {
        if (std.ascii.eqlIgnoreCase(g.name, n)) break i;
    } else return null;
    const name = names[which];
    const is = struct {
        fn f(a: []const u8, b: []const u8) bool {
            return std.mem.eql(u8, a, b);
        }
    }.f;

    var strategy: []const u8 = "nearest";
    var strategy_set = false;
    var args: [max_arguments]Quantity = undefined;
    var count: usize = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= g.values.len) : (i += 1) {
        if (i < g.values.len and !(g.values[i] == .token and g.values[i].token.type == .comma)) continue;
        const slice = g.values[start..i];
        start = i + 1;
        // `round()` may begin with how to round.
        if (is(name, "round") and count == 0 and !strategy_set) {
            var only: ?css.Value = null;
            var several = false;
            for (slice) |v| if (!(v == .token and v.token.type == .whitespace)) {
                several = several or only != null;
                only = v;
            };
            if (!several) if (only) |v| if (v == .token and v.token.type == .ident) {
                const options = [_][]const u8{ "nearest", "up", "down", "to-zero" };
                for (options) |o| if (std.ascii.eqlIgnoreCase(v.token.value, o)) {
                    strategy = o;
                    strategy_set = true;
                };
                if (strategy_set) continue;
            };
        }
        if (count == max_arguments) return null;
        args[count] = Math.whole(slice, units, depth) orelse return null;
        count += 1;
    }
    const a = args[0..count];
    if (count == 0) return null;
    const plain = struct {
        fn f(q: Quantity) ?f64 {
            return if (q.number != null and !q.angle) q.number else null;
        }
    }.f;
    // A number, or an angle taken as the radians it is.
    const radians = struct {
        fn f(q: Quantity) ?f64 {
            const n = q.number orelse return null;
            return if (q.angle) n * std.math.pi / 180.0 else n;
        }
    }.f;
    const plain_number: Quantity = .{ .number = 0 };

    if (is(name, "min") or is(name, "max") or is(name, "hypot")) {
        var best = a[0];
        var sum: f64 = 0;
        for (a) |q| {
            if (!a[0].comparable(q)) return null;
            const v = q.single().?;
            sum += v * v;
            if (is(name, "min") and v < best.single().?) best = q;
            if (is(name, "max") and v > best.single().?) best = q;
        }
        return if (is(name, "hypot")) a[0].with(@sqrt(sum)) else best;
    }
    if (is(name, "clamp")) {
        if (count != 3 or !a[0].comparable(a[1]) or !a[0].comparable(a[2])) return null;
        const capped = if (a[2].single().? < a[1].single().?) a[2] else a[1];
        return if (a[0].single().? > capped.single().?) a[0] else capped;
    }
    if (is(name, "abs") or is(name, "sign")) {
        if (count != 1) return null;
        const v = a[0].single() orelse return null;
        if (is(name, "abs")) return if (v < 0) a[0].scale(-1) else a[0];
        return .{ .number = if (std.math.isNan(v)) v else if (v > 0) 1 else if (v < 0) -1 else v };
    }
    if (is(name, "round") or is(name, "mod") or is(name, "rem")) {
        // `round(1.5)` rounds to a whole number; the others need two.
        if (count == 1 and is(name, "round") and plain(a[0]) != null) return plain_number.with(rounded(strategy, a[0].number.?, 1));
        if (count != 2 or !a[0].comparable(a[1])) return null;
        const x = a[0].single().?;
        const y = a[1].single().?;
        if (is(name, "round")) return a[0].with(rounded(strategy, x, y));
        if (y == 0 or std.math.isInf(x)) return a[0].with(std.math.nan(f64));
        if (std.math.isInf(y)) return a[0].with(if ((x < 0) == (y < 0) or is(name, "rem")) x else y);
        return a[0].with(if (is(name, "mod")) x - y * @floor(x / y) else x - y * @trunc(x / y));
    }
    if (is(name, "sin") or is(name, "cos") or is(name, "tan")) {
        if (count != 1) return null;
        const r = radians(a[0]) orelse return null;
        return .{ .number = if (is(name, "sin")) @sin(r) else if (is(name, "cos")) @cos(r) else @tan(r) };
    }
    if (is(name, "asin") or is(name, "acos") or is(name, "atan")) {
        if (count != 1) return null;
        const v = plain(a[0]) orelse return null;
        const r = if (is(name, "asin")) std.math.asin(v) else if (is(name, "acos")) std.math.acos(v) else std.math.atan(v);
        return .{ .number = r * 180.0 / std.math.pi, .angle = true };
    }
    if (is(name, "atan2")) {
        if (count != 2 or !a[0].comparable(a[1])) return null;
        return .{ .number = std.math.atan2(a[0].single().?, a[1].single().?) * 180.0 / std.math.pi, .angle = true };
    }
    // The rest take plain numbers.
    for (a) |q| if (plain(q) == null) return null;
    const x = a[0].number.?;
    if (is(name, "sqrt") or is(name, "exp")) {
        if (count != 1) return null;
        return .{ .number = if (is(name, "sqrt")) @sqrt(x) else @exp(x) };
    }
    if (is(name, "pow")) {
        if (count != 2) return null;
        return .{ .number = std.math.pow(f64, x, a[1].number.?) };
    }
    if (is(name, "log")) {
        if (count > 2) return null;
        return .{ .number = if (count == 2) @log(x) / @log(a[1].number.?) else @log(x) };
    }
    return null;
}

pub fn clamp(v: f64) f32 {
    if (std.math.isNan(v)) return 0;
    return @floatCast(std.math.clamp(v, -1000, 1000));
}

/// A length or percentage.
pub fn length(v: css.Value, units: Units) ?Length {
    const q = quantity(v, units, 0) orelse return null;
    if (q.number) |n| {
        // Only zero needs no unit, and only when written plainly.
        return if (n == 0 and v == .token and !q.angle) .{ .em = 0 } else null;
    }
    if (q.has_em and q.has_percent) return .{ .mixed = .{ .percent = clamp(q.percent), .em = clamp(q.em) } };
    return if (q.has_percent) .{ .percent = clamp(q.percent) } else .{ .em = clamp(q.em) };
}

/// A plain number, written out or calculated.
pub fn number(v: css.Value, units: Units) ?f64 {
    const q = quantity(v, units, 0) orelse return null;
    return if (q.angle) null else q.number;
}

/// An angle in degrees, or a plain number taken as degrees.
pub fn angle(v: css.Value) ?f64 {
    return (quantity(v, .{}, 0) orelse return null).number;
}

// ---------------------------------------------------------------- colour

/// A colour; null for what is not one. `currentcolor` is left to the caller.
pub fn color(v: css.Value) ?Color {
    switch (v) {
        .group => |g| return colorFunction(g),
        .token => |t| {
            if (t.type == .hash) return hex(t.value);
            if (t.type != .ident or t.value.len > 32) return null;
            if (std.ascii.eqlIgnoreCase(t.value, "transparent")) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
            var buffer: [32]u8 = undefined;
            const name = std.ascii.lowerString(&buffer, t.value);
            const found = std.sort.binarySearch(@TypeOf(named[0]), &named, name, struct {
                fn order(key: []const u8, entry: @TypeOf(named[0])) std.math.Order {
                    return std.mem.order(u8, key, entry[0]);
                }
            }.order) orelse return null;
            const rgb = named[found][1];
            return .{ .r = @intCast(rgb >> 16), .g = @intCast(rgb >> 8 & 0xff), .b = @intCast(rgb & 0xff) };
        },
    }
}

fn hex(h: []const u8) ?Color {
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

const Channel = struct {
    value: f64,
    percent: bool,

    /// The number it is, with 100% standing for `whole`.
    fn of(c: Channel, whole: f64) f64 {
        return if (c.percent) c.value / 100 * whole else c.value;
    }
};

/// Three channels and an optional alpha. `hue` says which one is an angle.
/// The old syntax has commas, no `none`, and for `hsl` percentages; the new has
/// spaces and a slash before the alpha. The two do not mix (Color 4 §4).
fn channels(g: *const css.Group, hue: ?usize, legacy_allowed: bool) ?[4]Channel {
    var out = [4]Channel{ .{ .value = 0, .percent = false }, .{ .value = 0, .percent = false }, .{ .value = 0, .percent = false }, .{ .value = 100, .percent = true } };
    var legacy = false;
    for (g.values) |v| if (v == .token and v.token.type == .comma) {
        legacy = true;
    };
    if (legacy and !legacy_allowed) return null;
    var n: usize = 0;
    var slash = false;
    // After a value, what may come next.
    var expect_value = true;
    var percents: u8 = 0;
    var numbers: u8 = 0;
    for (g.values) |v| {
        if (v == .token) {
            const t = v.token;
            if (t.type == .whitespace) continue;
            if (t.type == .comma) {
                if (expect_value or n == 4) return null;
                expect_value = true;
                continue;
            }
            if (t.type == .delim and std.mem.eql(u8, t.value, "/")) {
                if (legacy or n != 3 or expect_value or slash) return null;
                slash = true;
                expect_value = true;
                continue;
            }
        }
        // In the old syntax every value follows a comma.
        if (legacy and !expect_value) return null;
        if (n == 4 or (n == 3 and !legacy and !slash)) return null;
        if (v == .token and v.token.type == .ident and std.ascii.eqlIgnoreCase(v.token.value, "none")) {
            if (legacy) return null;
            if (n == 3) out[3] = .{ .value = 0, .percent = false };
        } else {
            const q = quantity(v, .{}, 0) orelse return null;
            // Only a hue is an angle.
            if (q.angle and (hue == null or hue.? != n)) return null;
            if (q.number) |value| {
                out[n] = .{ .value = value, .percent = false };
                if (n < 3) numbers += 1;
            } else if (q.has_percent and !q.has_em) {
                out[n] = .{ .value = q.percent, .percent = true };
                if (n < 3) percents += 1;
            } else return null;
        }
        if (hue != null and hue.? == n and out[n].percent) return null;
        n += 1;
        expect_value = false;
    }
    if (n < 3 or expect_value) return null;
    if (legacy) {
        // `rgb()` takes three numbers or three percentages; `hsl()` two percentages.
        if (hue == null and numbers != 0 and percents != 0) return null;
        if (hue != null and (out[1].percent == false or out[2].percent == false)) return null;
    }
    return out;
}

fn byte(x: f64) u8 {
    if (std.math.isNan(x)) return 0;
    return @intFromFloat(std.math.clamp(@round(x), 0, 255));
}

fn fromUnit(rgb: [3]f64, alpha: f64) Color {
    return .{ .r = byte(rgb[0] * 255), .g = byte(rgb[1] * 255), .b = byte(rgb[2] * 255), .a = byte(alpha * 255) };
}

fn finite(x: f64) f64 {
    return if (std.math.isFinite(x)) x else 0;
}

/// CSS Color 4 §7.1.
fn hslToRgb(hue: f64, saturation: f64, lightness: f64) [3]f64 {
    var out: [3]f64 = undefined;
    for (&out, [_]f64{ 0, 8, 4 }) |*c, n| {
        const k = @mod(n + hue / 30, 12);
        const a = saturation * @min(lightness, 1 - lightness);
        c.* = lightness - a * @max(-1, @min(k - 3, 9 - k, 1));
    }
    return out;
}

const Matrix = [3][3]f64;

fn multiply(m: Matrix, v: [3]f64) [3]f64 {
    var out: [3]f64 = undefined;
    for (&out, m) |*x, row| x.* = row[0] * v[0] + row[1] * v[1] + row[2] * v[2];
    return out;
}

// The matrices of the sample code in CSS Color 4 §18.
const d50 = [3]f64{ 0.3457 / 0.3585, 1.0, (1.0 - 0.3457 - 0.3585) / 0.3585 };
const d50_to_d65: Matrix = .{
    .{ 0.955473421488075, -0.02309845494876471, 0.06325924320057072 },
    .{ -0.0283697093338637, 1.0099953980813041, 0.021041441191917323 },
    .{ 0.012314014864481998, -0.020507649298898964, 1.330365926242124 },
};
const xyz_to_linear: Matrix = .{
    .{ 12831.0 / 3959.0, -329.0 / 214.0, -1974.0 / 3959.0 },
    .{ -851781.0 / 878810.0, 1648619.0 / 878810.0, 36519.0 / 878810.0 },
    .{ 705.0 / 12673.0, -2585.0 / 12673.0, 705.0 / 667.0 },
};
const lms_to_xyz: Matrix = .{
    .{ 1.2268798758459243, -0.5578149944602171, 0.2813910456659647 },
    .{ -0.0405757452148008, 1.1122868032803170, -0.0717110580655164 },
    .{ -0.0763729366746601, -0.4214933324022432, 1.5869240198367816 },
};
const oklab_to_lms: Matrix = .{
    .{ 1.0, 0.3963377773761749, 0.2158037573099136 },
    .{ 1.0, -0.1055613458156586, -0.0638541728258133 },
    .{ 1.0, -0.0894841775298119, -1.2914855480194092 },
};

/// Gamma encoded sRGB. Colours outside its gamut are clipped, not mapped.
fn fromXyz(xyz: [3]f64, alpha: f64) Color {
    var rgb = multiply(xyz_to_linear, xyz);
    for (&rgb) |*c| {
        const magnitude = @abs(finite(c.*));
        const encoded = if (magnitude > 0.0031308) 1.055 * std.math.pow(f64, magnitude, 1.0 / 2.4) - 0.055 else 12.92 * magnitude;
        c.* = if (c.* < 0) -encoded else encoded;
    }
    return fromUnit(rgb, alpha);
}

fn fromLab(lab: [3]f64, alpha: f64) Color {
    const kappa = 24389.0 / 27.0;
    const epsilon = 216.0 / 24389.0;
    const f1 = lab[0] / 116 + 16.0 / 116.0;
    const f0 = f1 + lab[1] / 500;
    const f2 = f1 - lab[2] / 200;
    const x = if (f0 * f0 * f0 > epsilon) f0 * f0 * f0 else (lab[0] / 116 + lab[1] / 500) * (116.0 / kappa);
    const y = if (lab[0] > kappa * epsilon) std.math.pow(f64, (lab[0] + 16) / 116, 3) else lab[0] / kappa;
    const z = if (f2 * f2 * f2 > epsilon) f2 * f2 * f2 else (lab[0] / 116 - lab[2] / 200) * (116.0 / kappa);
    return fromXyz(multiply(d50_to_d65, .{ x * d50[0], y * d50[1], z * d50[2] }), alpha);
}

fn fromOklab(lab: [3]f64, alpha: f64) Color {
    var lms = multiply(oklab_to_lms, lab);
    for (&lms) |*c| c.* = c.* * c.* * c.*;
    return fromXyz(multiply(lms_to_xyz, lms), alpha);
}

fn colorFunction(g: *const css.Group) ?Color {
    if (g.open != .function) return null;
    const Kind = enum { rgb, rgba, hsl, hsla, hwb, lab, lch, oklab, oklch };
    const kind: Kind = for (std.enums.values(Kind)) |k| {
        if (std.ascii.eqlIgnoreCase(g.name, @tagName(k))) break k;
    } else return null;
    const c = channels(g, switch (kind) {
        .hsl, .hsla, .hwb => 0,
        .lch, .oklch => 2,
        else => null,
    }, kind == .rgb or kind == .rgba or kind == .hsl or kind == .hsla) orelse return null;
    const alpha = std.math.clamp(finite(c[3].of(1)), 0, 1);
    switch (kind) {
        .rgb, .rgba => return fromUnit(.{ c[0].of(255) / 255, c[1].of(255) / 255, c[2].of(255) / 255 }, alpha),
        .hsl, .hsla => return fromUnit(hslToRgb(finite(c[0].value), std.math.clamp(finite(c[1].value) / 100, 0, 1), std.math.clamp(finite(c[2].value) / 100, 0, 1)), alpha),
        .hwb => {
            const white = std.math.clamp(finite(c[1].value) / 100, 0, 1);
            const black = std.math.clamp(finite(c[2].value) / 100, 0, 1);
            if (white + black >= 1) {
                const grey = white / (white + black);
                return fromUnit(.{ grey, grey, grey }, alpha);
            }
            var rgb = hslToRgb(finite(c[0].value), 1, 0.5);
            for (&rgb) |*x| x.* = x.* * (1 - white - black) + white;
            return fromUnit(rgb, alpha);
        },
        .lab => return fromLab(.{ std.math.clamp(finite(c[0].of(100)), 0, 100), finite(c[1].of(125)), finite(c[2].of(125)) }, alpha),
        .oklab => return fromOklab(.{ std.math.clamp(finite(c[0].of(1)), 0, 1), finite(c[1].of(0.4)), finite(c[2].of(0.4)) }, alpha),
        .lch, .oklch => {
            const ok = kind == .oklch;
            const whole: f64 = if (ok) 1 else 100;
            const light = std.math.clamp(finite(c[0].of(whole)), 0, whole);
            const chroma = @max(0, finite(c[1].of(if (ok) 0.4 else 150)));
            const turn = finite(c[2].value) * std.math.pi / 180.0;
            const lab = [3]f64{ light, chroma * @cos(turn), chroma * @sin(turn) };
            return if (ok) fromOklab(lab, alpha) else fromLab(lab, alpha);
        },
    }
}

const testing = std.testing;

/// The first value of `text`, as a declaration's.
fn testValue(arena: *std.heap.ArenaAllocator, text: []const u8) !css.Value {
    const wrapped = try std.fmt.allocPrint(arena.allocator(), "a:{s}", .{text});
    const parsed = try css.parse(.block_contents, arena.allocator(), wrapped, "", .{}, null);
    return parsed.value[0].declaration.value[0];
}

test "lengths and math functions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const units: Units = .{ .em = 2, .rem = 1.5, .viewport = .{ .width = 320, .height = 480 } };
    const cases = [_]struct { []const u8, ?Length }{
        .{ "0", .{ .em = 0 } },
        .{ "5", null },
        .{ "32px", .{ .em = 2 } },
        .{ "2em", .{ .em = 4 } },
        .{ "2rem", .{ .em = 3 } },
        .{ "10vw", .{ .em = 2 } },
        .{ "10dvh", .{ .em = 3 } },
        .{ "10vmin", .{ .em = 2 } },
        .{ "50%", .{ .percent = 50 } },
        .{ "calc(1em + 16px * 2)", .{ .em = 4 } },
        .{ "calc((1em + 1em) / 4)", .{ .em = 1 } },
        .{ "calc(100% - 1em)", .{ .mixed = .{ .percent = 100, .em = -2 } } },
        .{ "calc(1em + 2)", null },
        .{ "calc(1em / 0)", .{ .em = 1000 } },
        .{ "round(up, 1.2em, 1em)", .{ .em = 2 * 2 } },
        .{ "round(1.5px, 1px)", .{ .em = 2.0 / 16.0 } },
        .{ "mod(-7px, 3px)", .{ .em = 2.0 / 16.0 } },
        .{ "rem(-7px, 3px)", .{ .em = -1.0 / 16.0 } },
        .{ "calc(10px * sin(90deg))", .{ .em = 10.0 / 16.0 } },
        .{ "calc(1px * pow(2, 3) + sqrt(16) * 1px + hypot(3px, 4px))", .{ .em = 17.0 / 16.0 } },
        .{ "calc(1px * sign(-3em))", .{ .em = -1.0 / 16.0 } },
        .{ "calc(NaN * 1px)", .{ .em = 0 } },
        .{ "round(1px, 2s)", null },
        .{ "calc(1px * 1deg)", null },
        .{ "calc(1em * 1em)", null },
        .{ "calc(1em -1em)", null },
        .{ "calc()", null },
        .{ "calc(0)", null },
        .{ "min(3em, 16px, 2em)", .{ .em = 1 } },
        .{ "max(10%, 20%)", .{ .percent = 20 } },
        .{ "max(10%, 1em)", null },
        .{ "clamp(1em, 3em, 2em)", .{ .em = 4 } },
        .{ "clamp(1em, 0.1em, 2em)", .{ .em = 2 } },
        .{ "clamp(1em, 1.5em, 2em)", .{ .em = 3 } },
        .{ "clamp(3em, 1em, 2em)", .{ .em = 6 } },
        .{ "abs(0em - 1em)", .{ .em = 2 } },
        .{ "calc(((((((((((((((((((1em)))))))))))))))))))", null },
        .{ "3parsec", null },
    };
    for (cases) |case| {
        testing.expectEqualDeep(case[1], length(try testValue(&arena, case[0]), units)) catch |err| {
            std.debug.print("length: {s}\n", .{case[0]});
            return err;
        };
    }
    try testing.expectEqual(null, length(try testValue(&arena, "10vw"), .{}));
}

test "colours" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { []const u8, ?Color }{
        .{ "RebeccaPurple", .{ .r = 102, .g = 51, .b = 153 } },
        .{ "aliceblue", .{ .r = 240, .g = 248, .b = 255 } },
        .{ "yellowgreen", .{ .r = 154, .g = 205, .b = 50 } },
        .{ "transparent", .{ .r = 0, .g = 0, .b = 0, .a = 0 } },
        .{ "rgb(255 0 0 / 50%)", .{ .r = 255, .g = 0, .b = 0, .a = 128 } },
        .{ "rgba(100%, 0%, calc(2 * 50 * 100% / 255), 1)", .{ .r = 255, .g = 0, .b = 100 } },
        .{ "hsl(120 100% 25%)", .{ .r = 0, .g = 128, .b = 0 } },
        .{ "hsla(0.5turn, 100%, 50%, 1)", .{ .r = 0, .g = 255, .b = 255 } },
        .{ "hwb(0 0% 0%)", .{ .r = 255, .g = 0, .b = 0 } },
        .{ "hwb(90 60% 60%)", .{ .r = 128, .g = 128, .b = 128 } },
        .{ "lab(100 0 0)", .{ .r = 255, .g = 255, .b = 255 } },
        .{ "lab(54.29 80.8 69.89)", .{ .r = 255, .g = 0, .b = 0 } },
        .{ "lch(54.29 106.84 40.85)", .{ .r = 255, .g = 0, .b = 0 } },
        .{ "oklab(1 0 0)", .{ .r = 255, .g = 255, .b = 255 } },
        .{ "oklch(62.8% 0.25768 29.23)", .{ .r = 255, .g = 0, .b = 0 } },
        .{ "currentcolor", null },
        .{ "bogus", null },
        .{ "rgb(1 2)", null },
        .{ "rgb(1 2 3 4 5)", null },
        .{ "hsl(1em 2% 3%)", null },
    };
    for (cases) |case| {
        testing.expectEqual(case[1], color(try testValue(&arena, case[0]))) catch |err| {
            std.debug.print("colour: {s}\n", .{case[0]});
            return err;
        };
    }
}
