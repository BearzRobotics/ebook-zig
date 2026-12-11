// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Runs the vendored css-parsing-tests (tests/css-parsing-tests/) against
//! `ebook.css`. The suite follows the 2021 draft of CSS Syntax 3; where the
//! current text differs, that is handled here and nowhere in the library:
//!
//! - `~=`, `|=`, `^=`, `$=`, `*=` and `||` are no longer single tokens, so an
//!   expected one is read as two delims.
//! - Unicode-range tokens now exist only inside the `unicode-range`
//!   descriptor, so cases expecting them are run on the tokenizer with them
//!   switched on (none of those cases has a block or function).
//! - A rule's block is now parsed into declarations and rules, so a rule's
//!   expected block is read as declarations (`name : value ;`, an optional
//!   `!important`) and the rules in it, and compared with those (`blockOf`).
//! - U+0080 and U+0081 are no longer ident code points (§4.2), so they are
//!   removed from the one case that uses them as an identifier.
//! - There is no longer a "list of rules" entry point that keeps `<!--` and
//!   `-->`, so that case of `rule_list.json` is skipped.
//! - Expected `["error", "invalid"]` entries are removed: invalid constructs
//!   are dropped, not reported. Each file says how many there are, so that
//!   removing one more cannot go unnoticed.
//!
//! Each file also says how many cases it has: a truncated or empty file fails
//! instead of passing for lack of cases.

const std = @import("std");
const ebook = @import("ebook");
const parser = ebook.css.parser;
const json = std.json;
const testing = std.testing;
const Allocator = std.mem.Allocator;

fn string(s: []const u8) json.Value {
    return .{ .string = s };
}

fn array(a: Allocator, items: []const json.Value) !json.Value {
    var list = json.Array.init(a);
    try list.appendSlice(items);
    return .{ .array = list };
}

fn values(a: Allocator, list: *json.Array, input: []const parser.Value) !void {
    for (input) |v| switch (v) {
        .group => |g| {
            var inner = json.Array.init(a);
            switch (g.open) {
                .function => try inner.appendSlice(&.{ string("function"), string(g.name) }),
                .open_curly => try inner.append(string("{}")),
                .open_square => try inner.append(string("[]")),
                else => try inner.append(string("()")),
            }
            try values(a, &inner, g.values);
            try list.append(.{ .array = inner });
        },
        .token => |t| {
            const number: json.Value = .{ .float = t.number };
            const flag = string(if (t.integer) "integer" else "number");
            switch (t.type) {
                .ident => try list.append(try array(a, &.{ string("ident"), string(t.value) })),
                .at_keyword => try list.append(try array(a, &.{ string("at-keyword"), string(t.value) })),
                .hash => try list.append(try array(a, &.{ string("hash"), string(t.value), string(if (t.id) "id" else "unrestricted") })),
                .string, .url => {
                    const is_url = t.type == .url;
                    try list.append(try array(a, &.{ string(if (is_url) "url" else "string"), string(t.value) }));
                    if (t.unterminated) try list.append(try array(a, &.{ string("error"), string(if (is_url) "eof-in-url" else "eof-in-string") }));
                },
                .bad_string => try list.append(try array(a, &.{ string("error"), string("bad-string") })),
                .bad_url => try list.append(try array(a, &.{ string("error"), string("bad-url") })),
                .close_curly => try list.append(try array(a, &.{ string("error"), string("}") })),
                .close_square => try list.append(try array(a, &.{ string("error"), string("]") })),
                .close_paren => try list.append(try array(a, &.{ string("error"), string(")") })),
                .delim => try list.append(string(t.value)),
                .number => try list.append(try array(a, &.{ string("number"), string(t.repr), number, flag })),
                .percentage => try list.append(try array(a, &.{ string("percentage"), string(t.repr), number, flag })),
                .dimension => try list.append(try array(a, &.{ string("dimension"), string(t.repr), number, flag, string(t.value) })),
                .unicode_range => try list.append(try array(a, &.{ string("unicode-range"), .{ .integer = t.range_start }, .{ .integer = t.range_end } })),
                .whitespace => try list.append(string(" ")),
                .cdo => try list.append(string("<!--")),
                .cdc => try list.append(string("-->")),
                .colon => try list.append(string(":")),
                .semicolon => try list.append(string(";")),
                .comma => try list.append(string(",")),
                .function, .open_curly, .open_square, .open_paren => unreachable, // always in a group
            }
        },
    };
}

fn valueArray(a: Allocator, input: []const parser.Value) !json.Value {
    var list = json.Array.init(a);
    try values(a, &list, input);
    return .{ .array = list };
}

fn declaration(a: Allocator, d: parser.Declaration) !json.Value {
    return array(a, &.{ string("declaration"), string(d.name), try valueArray(a, d.value), .{ .bool = d.important } });
}

/// A rule as the expected entries have it: its block is the declarations and
/// the number of rules in it, as `blockOf` reads them from the expected block.
fn rule(a: Allocator, r: parser.Rule) !json.Value {
    var block = json.Array.init(a);
    for (r.declarations) |d| {
        const value = try trimmed(a, try valueArray(a, d.value));
        try block.append(try array(a, &.{ string("declaration"), string(d.name), value, .{ .bool = d.important } }));
    }
    try block.append(.{ .integer = @intCast(r.rules.len) });
    if (r.kind == .at) return array(a, &.{ string("at-rule"), string(r.name), try valueArray(a, r.prelude), if (r.block) .{ .array = block } else .null });
    return array(a, &.{ string("qualified rule"), try valueArray(a, r.prelude), .{ .array = block } });
}

fn isString(v: json.Value, s: []const u8) bool {
    return v == .string and std.mem.eql(u8, v.string, s);
}

fn isSpace(v: json.Value) bool {
    return isString(v, " ");
}

/// The declarations an expected block holds, and the number of rules (a
/// segment with a `{}` block or an at-keyword). A segment is what lies
/// between top-level semicolons; one that is not `ident : value` and not a
/// rule is not kept (the parser drops it).
fn blockOf(a: Allocator, expected: json.Value) !json.Value {
    var out = json.Array.init(a);
    var rules: i64 = 0;
    var segment: std.ArrayList(json.Value) = .empty;
    const items = expected.array.items;
    for (items, 0..) |item, i| {
        const end = isString(item, ";");
        if (!end) try segment.append(a, item);
        if (!end and i + 1 != items.len) continue;
        defer segment.clearRetainingCapacity();
        var part = segment.items;
        while (part.len != 0 and isSpace(part[0])) part = part[1..];
        while (part.len != 0 and isSpace(part[part.len - 1])) part = part[0 .. part.len - 1];
        if (part.len == 0) continue;
        var has_rule = false;
        for (part) |v| if (v == .array and v.array.items.len != 0 and v.array.items[0] == .string and
            (isString(v.array.items[0], "{}") or isString(v.array.items[0], "at-keyword")))
        {
            has_rule = true;
        };
        const first = part[0];
        const named = first == .array and first.array.items.len == 2 and isString(first.array.items[0], "ident");
        var colon: usize = 1;
        while (colon < part.len and isSpace(part[colon])) colon += 1;
        if (named and colon < part.len and isString(part[colon], ":")) {
            var value = part[colon + 1 ..];
            var important = false;
            // `!` and `important` at the end, white space aside.
            var n = value.len;
            while (n != 0 and isSpace(value[n - 1])) n -= 1;
            if (n >= 2 and value[n - 1] == .array and isString(value[n - 1].array.items[0], "ident") and
                std.ascii.eqlIgnoreCase(value[n - 1].array.items[1].string, "important"))
            {
                var m = n - 1;
                while (m != 0 and isSpace(value[m - 1])) m -= 1;
                if (m != 0 and isString(value[m - 1], "!")) {
                    important = true;
                    value = value[0 .. m - 1];
                }
            }
            var list = json.Array.init(a);
            try list.appendSlice(value);
            try out.append(try array(a, &.{ string("declaration"), first.array.items[1], try trimmed(a, .{ .array = list }), .{ .bool = important } }));
        } else if (has_rule) rules += 1;
    }
    try out.append(.{ .integer = rules });
    return .{ .array = out };
}

/// An array without the white space at either end.
fn trimmed(a: Allocator, v: json.Value) !json.Value {
    var items = v.array.items;
    while (items.len != 0 and isSpace(items[0])) items = items[1..];
    while (items.len != 0 and isSpace(items[items.len - 1])) items = items[0 .. items.len - 1];
    var out = json.Array.init(a);
    try out.appendSlice(items);
    return .{ .array = out };
}

/// Brings an expected value to the current specification's shape.
fn adapt(a: Allocator, v: json.Value) !json.Value {
    if (v != .array) return v;
    const items = v.array.items;
    var out = json.Array.init(a);
    if (items.len != 0 and items[0] == .string) {
        if (std.mem.eql(u8, items[0].string, "at-rule") and items.len == 4)
            return array(a, &.{ items[0], items[1], try adapt(a, items[2]), if (items[3] == .null) .null else try blockOf(a, try adapt(a, items[3])) });
        if (std.mem.eql(u8, items[0].string, "qualified rule") and items.len == 3)
            return array(a, &.{ items[0], try adapt(a, items[1]), try blockOf(a, try adapt(a, items[2])) });
    }
    for (items) |item| {
        if (item == .array and item.array.items.len == 2 and item.array.items[0] == .string and item.array.items[1] == .string and
            std.mem.eql(u8, item.array.items[0].string, "error") and std.mem.eql(u8, item.array.items[1].string, "invalid")) continue;
        if (item == .string and item.string.len == 2 and std.mem.indexOfScalar(u8, "~|^$*", item.string[0]) != null and
            (item.string[1] == '=' or item.string[1] == '|'))
        {
            try out.append(string(item.string[0..1]));
            try out.append(string(item.string[1..2]));
            continue;
        }
        try out.append(try adapt(a, item));
    }
    return .{ .array = out };
}

/// How many `["error", "invalid"]` entries `v` has, which `adapt` removes.
fn invalidIn(v: json.Value) usize {
    if (v != .array) return 0;
    const items = v.array.items;
    if (items.len == 2 and isString(items[0], "error") and isString(items[1], "invalid")) return 1;
    var n: usize = 0;
    for (items) |item| n += invalidIn(item);
    return n;
}

fn equal(x: json.Value, y: json.Value) bool {
    const nx: ?f64 = switch (x) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => null,
    };
    const ny: ?f64 = switch (y) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => null,
    };
    if (nx != null or ny != null) return nx != null and ny != null and nx.? == ny.?;
    if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
    return switch (x) {
        .string => |s| std.mem.eql(u8, s, y.string),
        .bool => |b| b == y.bool,
        .null => true,
        .array => |list| list.items.len == y.array.items.len and for (list.items, y.array.items) |i, j| {
            if (!equal(i, j)) break false;
        } else true,
        else => false,
    };
}

const Suite = enum { values, one_value, block_contents, stylesheet, rule_list };

fn actual(a: Allocator, suite: Suite, input: []const u8) !json.Value {
    const gpa = testing.allocator;
    var out = json.Array.init(a);
    switch (suite) {
        .values, .one_value => {
            var p = try parser.parse(.values, gpa, input, "test", .{}, null);
            defer p.deinit();
            var list: []const parser.Value = p.value;
            if (suite == .one_value) {
                // §5.4.8: surrounding white space aside, exactly one value.
                while (list.len != 0 and list[0] == .token and list[0].token.type == .whitespace) list = list[1..];
                while (list.len != 0 and list[list.len - 1] == .token and list[list.len - 1].token.type == .whitespace) list = list[0 .. list.len - 1];
                if (list.len != 1) return array(a, &.{ string("error"), string(if (list.len == 0) "empty" else "extra-input") });
            }
            try values(a, &out, list);
            // The strings point into the parse arena, which is about to go.
            const text = try json.Stringify.valueAlloc(a, if (suite == .one_value) out.items[0] else json.Value{ .array = out }, .{});
            return json.parseFromSliceLeaky(json.Value, a, text, .{});
        },
        .block_contents => {
            var p = try parser.parse(.block_contents, gpa, input, "test", .{}, null);
            defer p.deinit();
            for (p.value) |item| try out.append(switch (item) {
                .declaration => |d| try declaration(a, d),
                .rule => |r| try rule(a, r),
            });
            const text = try json.Stringify.valueAlloc(a, json.Value{ .array = out }, .{});
            return json.parseFromSliceLeaky(json.Value, a, text, .{});
        },
        .stylesheet, .rule_list => {
            var p = try parser.parse(.stylesheet, gpa, input, "test", .{}, null);
            defer p.deinit();
            for (p.value) |r| try out.append(try rule(a, r));
            const text = try json.Stringify.valueAlloc(a, json.Value{ .array = out }, .{});
            return json.parseFromSliceLeaky(json.Value, a, text, .{});
        },
    }
}

/// The tokens of `input` with unicode ranges allowed (§4.3.14).
fn rangeTokens(a: Allocator, input: []const u8) !json.Value {
    const preprocessed = try ebook.css.tokenizer.preprocess(a, input);
    var t: ebook.css.tokenizer.Tokenizer = .{ .input = preprocessed, .arena = a, .unicode_ranges = true };
    var list: std.ArrayList(parser.Value) = .empty;
    while (try t.next()) |token| try list.append(a, .{ .token = token });
    const text = try json.Stringify.valueAlloc(a, try valueArray(a, list.items), .{});
    return json.parseFromSliceLeaky(json.Value, a, text, .{});
}

/// The value of `unicode-range: <input>` as the parser reads it: the way a
/// style sheet reaches unicode-range tokens (`parser.unicodeRangeValue`).
fn rangeValue(a: Allocator, input: []const u8) !json.Value {
    const text = try std.mem.concat(a, u8, &.{ "unicode-range:", input });
    var p = try parser.parse(.block_contents, testing.allocator, text, "test", .{}, null);
    defer p.deinit();
    if (p.value.len != 1 or p.value[0] != .declaration) return string("no declaration");
    const out = try json.Stringify.valueAlloc(a, try trimmed(a, try valueArray(a, p.value[0].declaration.value)), .{});
    return json.parseFromSliceLeaky(json.Value, a, out, .{});
}

/// Fails if any case differs, printing each, or if the number of cases,
/// skipped cases or removed `invalid` entries is not the expected one.
fn run(suite: Suite, comptime file: []const u8, expect: struct { cases: usize, skipped: usize, invalid: usize, ranges: usize = 0 }) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = (try json.parseFromSliceLeaky(json.Value, a, @embedFile(file), .{})).array.items;
    var failed: usize = 0;
    var skipped: usize = 0;
    var invalid: usize = 0;
    var ranged: usize = 0;
    try testing.expectEqual(expect.cases * 2, cases.len);
    var i: usize = 0;
    while (i + 1 < cases.len) : (i += 2) {
        var input = cases[i].string;
        const raw = try json.Stringify.valueAlloc(a, cases[i + 1], .{});
        const ranges = std.mem.indexOf(u8, raw, "\"unicode-range\"") != null;
        if (suite == .rule_list and std.mem.indexOf(u8, input, "<!--") != null) {
            skipped += 1;
            continue;
        }
        invalid += invalidIn(cases[i + 1]);
        var want = try adapt(a, cases[i + 1]);
        const gone = "\u{80}\u{81}";
        const last: ?json.Value = if (want == .array) want.array.getLastOrNull() else null;
        // Only where they were expected as an identifier of their own.
        if (last != null and equal(last.?, try array(a, &.{ string("ident"), string(gone) }))) {
            const at = std.mem.indexOf(u8, input, gone).?;
            input = try std.mem.concat(a, u8, &.{ input[0..at], input[at + gone.len ..] });
            _ = want.array.pop();
        }
        const got = if (ranges) try rangeTokens(a, input) else try actual(a, suite, input);
        if (ranges) {
            // The tokenizer alone is not the way a sheet gets such tokens.
            const parsed = try rangeValue(a, input);
            if (!equal(try trimmed(a, want), parsed)) {
                failed += 1;
                std.debug.print("{s}: input {f} read as a declaration\n  want {f}\n  got  {f}\n", .{
                    file, json.fmt(cases[i], .{}), json.fmt(want, .{}), json.fmt(parsed, .{}),
                });
            }
            ranged += 1;
        }
        if (equal(want, got)) continue;
        failed += 1;
        std.debug.print("{s}: input {f}\n  want {f}\n  got  {f}\n", .{
            file, json.fmt(cases[i], .{}), json.fmt(want, .{}), json.fmt(got, .{}),
        });
    }
    try testing.expectEqual(@as(usize, 0), failed);
    try testing.expectEqual(expect.skipped, skipped);
    try testing.expectEqual(expect.invalid, invalid);
    try testing.expectEqual(expect.ranges, ranged);
}

test "component value lists" {
    try run(.values, "component_value_list.json", .{ .cases = 50, .skipped = 0, .invalid = 0, .ranges = 9 });
}
test "one component value" {
    try run(.one_value, "one_component_value.json", .{ .cases = 10, .skipped = 0, .invalid = 0 });
}
test "block contents" {
    try run(.block_contents, "blocks_contents.json", .{ .cases = 13, .skipped = 0, .invalid = 2 });
}
test "stylesheets" {
    try run(.stylesheet, "stylesheet.json", .{ .cases = 16, .skipped = 0, .invalid = 3 });
}
test "rule lists" {
    try run(.rule_list, "rule_list.json", .{ .cases = 15, .skipped = 1, .invalid = 4 });
}

test "the harness compares what is in a block" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p = try parser.parse(.stylesheet, testing.allocator, "a { color: red !important; margin: 0; b {} }", "test", .{}, null);
    defer p.deinit();
    const got = try rule(a, p.value[0]);
    const text = try json.Stringify.valueAlloc(a, got, .{});
    const same = try json.parseFromSliceLeaky(json.Value, a, text, .{});
    const same_block = "[\"qualified rule\", [[\"ident\", \"a\"], \" \"], [\" \", [\"ident\", \"color\"], \":\", \" \", [\"ident\", \"red\"], \" \", \"!\", [\"ident\", \"important\"], \";\", \" \", [\"ident\", \"margin\"], \":\", \" \", [\"number\", \"0\", 0, \"integer\"], \";\", \" \", [\"ident\", \"b\"], \" \", [\"{}\"], \" \"]]";
    const want = try json.parseFromSliceLeaky(json.Value, a, same_block, .{});
    const items = want.array.items;
    const expected = try array(a, &.{ items[0], items[1], try blockOf(a, items[2]) });
    try testing.expect(equal(expected, same));
    // A different value, flag, name or number of rules is not equal.
    for ([_][]const u8{ "\"red\"", "\"important\"", "\"margin\"", "\"{}\"" }, [_][]const u8{ "\"blue\"", "\"other\"", "\"padding\"", "\"[]\"" }) |from, to| {
        const changed = try std.mem.replaceOwned(u8, a, same_block, from, to);
        const other = try json.parseFromSliceLeaky(json.Value, a, changed, .{});
        const o = other.array.items;
        try testing.expect(!equal(try array(a, &.{ o[0], o[1], try blockOf(a, o[2]) }), same));
    }
}
