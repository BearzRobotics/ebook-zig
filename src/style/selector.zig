// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! The part of CSS selectors (Selectors Level 4) that book style sheets mostly
//! use: type, universal, class, id and attribute selectors; `:link`,
//! `:any-link`, `:root`, `:first-child`, `:first-of-type` and `:not()` of
//! compound selectors; and the four combinators. A selector using anything else
//! is not kept, so it matches nothing. That is the right answer for `:visited`,
//! `:hover` and the like.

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
    /// `[name]`, or with a value and one of `Operator`.
    attribute: struct { name: []const u8, value: ?[]const u8, operator: Operator },
    first_child,
    first_of_type,
    /// `:link` and `:any-link`: no link has been visited.
    link,
    root,
    /// `:not()`: none of these compounds, which hold no `:not()`.
    not: []const []const Test,
};

/// `=`, `~=`, `|=`, `^=`, `$=` and `*=`.
pub const Operator = enum { equals, word, dash, prefix, suffix, substring };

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
            if (try complex(a, prelude[start..i], false)) |s| try list.append(a, s);
            start = i + 1;
        }
    }
    if (try complex(a, prelude[start..], false)) |s| try list.append(a, s);
}

fn pseudoClass(name: []const u8) ?Test {
    if (std.ascii.eqlIgnoreCase(name, "first-child")) return .first_child;
    if (std.ascii.eqlIgnoreCase(name, "first-of-type")) return .first_of_type;
    if (std.ascii.eqlIgnoreCase(name, "link") or std.ascii.eqlIgnoreCase(name, "any-link")) return .link;
    if (std.ascii.eqlIgnoreCase(name, "root")) return .root;
    return null;
}

const Negation = struct { compounds: []const []const Test, specificity: u32 };

/// The argument of `:not()`: a list of compound selectors. It counts as the
/// most specific of them.
fn negation(a: mem.Allocator, values: []const css.Value) mem.Allocator.Error!?Negation {
    var compounds: std.ArrayList([]const Test) = .empty;
    var specificity: u32 = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= values.len) : (i += 1) {
        if (i < values.len and !(values[i] == .token and values[i].token.type == .comma)) continue;
        const one = try complex(a, values[start..i], true) orelse return null;
        start = i + 1;
        if (one.compounds.len != 1) return null;
        try compounds.append(a, one.compounds[0].tests);
        specificity = @max(specificity, one.specificity);
    }
    return .{ .compounds = compounds.items, .specificity = specificity };
}

/// `negated` is set inside `:not()`, where another is not read.
fn complex(a: mem.Allocator, values: []const css.Value, negated: bool) mem.Allocator.Error!?Selector {
    var compounds: std.ArrayList(Compound) = .empty;
    var tests: std.ArrayList(Test) = .empty;
    var counts: [3]u32 = @splat(0);
    // What the `:not()`s add, each byte of a specificity on its own.
    var extra: [3]u32 = @splat(0);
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
                    if (i >= values.len) return null;
                    switch (values[i]) {
                        .token => |name| {
                            if (name.type != .ident) return null;
                            found = pseudoClass(name.value) orelse return null;
                        },
                        .group => |g| {
                            if (negated or g.open != .function or !std.ascii.eqlIgnoreCase(g.name, "not")) return null;
                            const inner = try negation(a, g.values) orelse return null;
                            for (&extra, [_]u5{ 16, 8, 0 }) |*sum, shift| sum.* +|= inner.specificity >> shift & 255;
                            found = .{ .not = inner.compounds };
                        },
                    }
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
        switch (f) {
            .id => counts[0] += 1,
            .class, .attribute, .first_child, .first_of_type, .link, .root => counts[1] += 1,
            .type => counts[2] += 1,
            // Counted above, by what is inside.
            .not => {},
        }
        try tests.append(a, f);
    }
    // A combinator with nothing after it.
    if (!any or next != .descendant) return null;
    try compounds.append(a, .{ .tests = try tests.toOwnedSlice(a), .combinator = combinator });
    for (&counts, extra) |*count, more| count.* +|= more;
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
    if (n == 1) return .{ .attribute = .{ .name = tokens[0].value, .value = null, .operator = .equals } };
    if (tokens[1].type != .delim) return null;
    var operator: Operator = .equals;
    var value_at: usize = 2;
    if (!mem.eql(u8, tokens[1].value, "=")) {
        const marks = [_]struct { []const u8, Operator }{
            .{ "~", .word }, .{ "|", .dash }, .{ "^", .prefix }, .{ "$", .suffix }, .{ "*", .substring },
        };
        operator = for (marks) |mark| {
            if (mem.eql(u8, tokens[1].value, mark[0])) break mark[1];
        } else return null;
        if (n < 3 or tokens[2].type != .delim or !mem.eql(u8, tokens[2].value, "=")) return null;
        value_at = 3;
    }
    if (n != value_at + 1 or (tokens[value_at].type != .ident and tokens[value_at].type != .string)) return null;
    return .{ .attribute = .{ .name = tokens[0].value, .value = tokens[value_at].value, .operator = operator } };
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
            .attribute => |wanted| wanted.name.len / 32 + if (el.attr(wanted.name)) |v| attributeCost(v, wanted.value orelse "", wanted.operator) else 0,
            .type => |name| name.len / 32,
            .id => |id| id.len / 32,
            .first_of_type => node.before.len / 8,
            .first_child, .link, .root, .not => 0,
        };
        switch (t) {
            .type => |name| if (!mem.eql(u8, el.name.local, name)) return false,
            .id => |id| if (!mem.eql(u8, el.attr("id") orelse return false, id)) return false,
            .class => |class| if (!hasWord(el.attr("class") orelse return false, class)) return false,
            .attribute => |wanted| {
                const value = el.attr(wanted.name) orelse return false;
                if (wanted.value) |w| {
                    if (!compare(value, w, wanted.operator)) return false;
                }
            },
            .first_child => if (node.before.len != 0) return false,
            .first_of_type => for (node.before) |sibling| {
                if (mem.eql(u8, sibling.name.local, el.name.local)) return false;
            },
            .link => {
                if (!mem.eql(u8, el.name.local, "a") and !mem.eql(u8, el.name.local, "area")) return false;
                if (el.attr("href") == null) return false;
            },
            .root => if (node.parent != null) return false,
            .not => |compounds| for (compounds) |inner| {
                if (matchCompound(inner, node, steps)) return false;
                // Out of work is not the same as "does not match".
                if (steps.* == 0) return false;
            },
        }
    }
    return true;
}

/// A search may look at the whole value once for each part of what is wanted.
fn attributeCost(value: []const u8, wanted: []const u8, operator: Operator) u64 {
    const once = value.len / 32;
    return if (operator == .substring) once *| (1 + wanted.len / 8) else once;
}

/// The three that search find nothing when asked for nothing (§6.2).
fn compare(value: []const u8, wanted: []const u8, operator: Operator) bool {
    return switch (operator) {
        .equals => mem.eql(u8, value, wanted),
        .word => hasWord(value, wanted),
        .dash => mem.startsWith(u8, value, wanted) and (value.len == wanted.len or value[wanted.len] == '-'),
        .prefix => wanted.len != 0 and mem.startsWith(u8, value, wanted),
        .suffix => wanted.len != 0 and mem.endsWith(u8, value, wanted),
        .substring => wanted.len != 0 and mem.find(u8, value, wanted) != null,
    };
}

fn hasWord(list: []const u8, word: []const u8) bool {
    var it = mem.tokenizeAny(u8, list, " \t\r\n\x0c");
    while (it.next()) |w| if (mem.eql(u8, w, word)) return true;
    return false;
}
