// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! The part of CSS selectors (Selectors Level 4) that book style sheets mostly
//! use: type, universal, class, id and attribute selectors, `:first-child`, and
//! the four combinators. A selector using anything else is not kept, so it
//! matches nothing.

const std = @import("std");
const mem = std.mem;

const css = @import("../css/parser.zig");
const xmldoc = @import("../xmldoc.zig");

/// More compounds than this and the selector is not kept.
const max_compounds = 16;

pub const Test = union(enum) {
    type: []const u8,
    id: []const u8,
    class: []const u8,
    /// `[name]`, `[name=value]` and `[name~=value]`.
    attribute: struct { name: []const u8, value: ?[]const u8, word: bool },
    first_child,
};

pub const Combinator = enum { descendant, child, next_sibling, later_sibling };

pub const Compound = struct {
    tests: []const Test,
    /// How it relates to the compound before it; unused on the first.
    combinator: Combinator,
};

pub const Selector = struct {
    /// Left to right.
    compounds: []const Compound,
    /// Ids, then classes and attributes, then types (§17).
    specificity: u32,

    pub fn last(s: Selector) []const Test {
        return s.compounds[s.compounds.len - 1].tests;
    }
};

/// An element and how it was reached.
pub const Node = struct {
    element: *const xmldoc.Element,
    parent: ?*const Node,
    /// The sibling elements before it, in order.
    before: []const *const xmldoc.Element,
};

/// Appends the selectors of a rule's prelude. Names borrow from the parse.
pub fn parse(a: mem.Allocator, list: *std.ArrayList(Selector), prelude: []const css.Value) mem.Allocator.Error!void {
    var start: usize = 0;
    for (prelude, 0..) |v, i| {
        if (v == .token and v.token.type == .comma) {
            if (try complex(a, prelude[start..i])) |s| try list.append(a, s);
            start = i + 1;
        }
    }
    if (try complex(a, prelude[start..])) |s| try list.append(a, s);
}

fn complex(a: mem.Allocator, values: []const css.Value) mem.Allocator.Error!?Selector {
    var compounds: std.ArrayList(Compound) = .empty;
    var tests: std.ArrayList(Test) = .empty;
    var counts: [3]u32 = @splat(0);
    var combinator: Combinator = .descendant;
    var next: Combinator = .descendant;
    var gap = false;
    var any = false;
    var i: usize = 0;
    while (i < values.len) : (i += 1) {
        const v = values[i];
        var found: ?Test = null;
        var universal = false;
        if (v == .token) {
            const t = v.token;
            switch (t.type) {
                .whitespace => {
                    gap = any;
                    continue;
                },
                .ident => found = .{ .type = t.value },
                .hash => found = .{ .id = t.value },
                .colon => {
                    i += 1;
                    if (i >= values.len or values[i] != .token or values[i].token.type != .ident) return null;
                    if (!std.ascii.eqlIgnoreCase(values[i].token.value, "first-child")) return null;
                    found = .first_child;
                },
                .delim => if (mem.eql(u8, t.value, ".")) {
                    i += 1;
                    if (i >= values.len or values[i] != .token or values[i].token.type != .ident) return null;
                    found = .{ .class = values[i].token.value };
                } else if (mem.eql(u8, t.value, "*")) {
                    universal = true;
                } else {
                    const wanted: Combinator = if (mem.eql(u8, t.value, ">")) .child else if (mem.eql(u8, t.value, "+")) .next_sibling else if (mem.eql(u8, t.value, "~")) .later_sibling else return null;
                    if (!any or next != .descendant) return null;
                    next = wanted;
                    gap = true;
                    continue;
                },
                else => return null,
            }
        } else {
            if (v.group.open != .open_square) return null;
            found = attributeTest(v.group.values) orelse return null;
        }
        if (gap) {
            if (compounds.items.len + 1 >= max_compounds) return null;
            try compounds.append(a, .{ .tests = try tests.toOwnedSlice(a), .combinator = combinator });
            combinator = next;
            next = .descendant;
            gap = false;
        }
        any = true;
        if (universal) continue;
        const f = found.?;
        counts[
            switch (f) {
                .id => 0,
                .class, .attribute, .first_child => 1,
                .type => 2,
            }
        ] += 1;
        try tests.append(a, f);
    }
    // A combinator with nothing after it.
    if (!any or next != .descendant) return null;
    try compounds.append(a, .{ .tests = try tests.toOwnedSlice(a), .combinator = combinator });
    return .{
        .compounds = try compounds.toOwnedSlice(a),
        .specificity = @as(u32, @min(counts[0], 255)) << 16 | @as(u32, @min(counts[1], 255)) << 8 | @min(counts[2], 255),
    };
}

fn attributeTest(values: []const css.Value) ?Test {
    var tokens: [4]css.Token = undefined;
    var n: usize = 0;
    for (values) |v| {
        if (v != .token) return null;
        if (v.token.type == .whitespace) continue;
        if (n == tokens.len) return null;
        tokens[n] = v.token;
        n += 1;
    }
    if (n == 0 or tokens[0].type != .ident) return null;
    var word = false;
    var value_at: usize = 2;
    if (n > 1) {
        if (tokens[1].type != .delim) return null;
        if (mem.eql(u8, tokens[1].value, "~")) {
            if (n < 3 or tokens[2].type != .delim or !mem.eql(u8, tokens[2].value, "=")) return null;
            word = true;
            value_at = 3;
        } else if (!mem.eql(u8, tokens[1].value, "=")) return null;
        if (n != value_at + 1 or (tokens[value_at].type != .ident and tokens[value_at].type != .string)) return null;
    }
    return .{ .attribute = .{ .name = tokens[0].value, .value = if (n > 1) tokens[value_at].value else null, .word = word } };
}

/// Whether `selector` matches `node`. `steps` is the work still allowed; at 0
/// nothing matches.
pub fn matches(selector: Selector, node: *const Node, steps: *u64) bool {
    return matchAt(selector.compounds, node, steps);
}

fn matchAt(compounds: []const Compound, node: *const Node, steps: *u64) bool {
    const c = compounds[compounds.len - 1];
    if (!matchCompound(c.tests, node, steps)) return false;
    const rest = compounds[0 .. compounds.len - 1];
    if (rest.len == 0) return true;
    switch (c.combinator) {
        .child => return if (node.parent) |p| matchAt(rest, p, steps) else false,
        .descendant => {
            var p = node.parent;
            while (p) |ancestor| : (p = ancestor.parent) {
                if (steps.* == 0) return false;
                if (matchAt(rest, ancestor, steps)) return true;
            }
            return false;
        },
        .next_sibling, .later_sibling => {
            var i = node.before.len;
            while (i > 0) {
                i -= 1;
                if (steps.* == 0) return false;
                const sibling: Node = .{ .element = node.before[i], .parent = node.parent, .before = node.before[0..i] };
                if (matchAt(rest, &sibling, steps)) return true;
                if (c.combinator == .next_sibling) break;
            }
            return false;
        },
    }
}

fn matchCompound(tests: []const Test, node: *const Node, steps: *u64) bool {
    if (steps.* == 0) return false;
    steps.* -= 1;
    const el = node.element;
    for (tests) |t| {
        if (steps.* == 0) return false;
        // Finding and reading an attribute costs what it is long.
        steps.* -|= 1 + el.attributes.len / 8 + switch (t) {
            .class => if (el.attr("class")) |v| v.len / 32 else 0,
            .attribute => |wanted| wanted.name.len / 32 + if (el.attr(wanted.name)) |v| v.len / 32 else 0,
            .type => |name| name.len / 32,
            .id => |id| id.len / 32,
            .first_child => 0,
        };
        switch (t) {
            .type => |name| if (!mem.eql(u8, el.name.local, name)) return false,
            .id => |id| if (!mem.eql(u8, el.attr("id") orelse return false, id)) return false,
            .class => |class| if (!hasWord(el.attr("class") orelse return false, class)) return false,
            .attribute => |wanted| {
                const value = el.attr(wanted.name) orelse return false;
                if (wanted.value) |w| {
                    if (!(if (wanted.word) hasWord(value, w) else mem.eql(u8, value, w))) return false;
                }
            },
            .first_child => if (node.before.len != 0) return false,
        }
    }
    return true;
}

fn hasWord(list: []const u8, word: []const u8) bool {
    var it = mem.tokenizeAny(u8, list, " \t\r\n\x0c");
    while (it.next()) |w| if (mem.eql(u8, w, word)) return true;
    return false;
}
