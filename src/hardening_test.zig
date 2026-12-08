// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Inputs built to waste memory or time (security review of 2026-12-07).

const std = @import("std");
const testing = std.testing;

const zip = @import("zip.zig");
const package = @import("formats/epub/package.zig");
const Diagnostic = @import("diagnostics.zig").Diagnostic;

test "a failed read is charged against the inflation limit" {
    const file = try zip.testArchive(&.{.{ .name = "a", .data = "0123456789", .crc = 1 }});
    defer testing.allocator.free(file);
    var archive = try zip.Archive.open(testing.allocator, file, .{ .max_inflated_bytes = 25 }, null);
    defer archive.deinit();
    for (0..2) |_| try testing.expectError(error.CorruptEntry, archive.readByName(testing.allocator, "a", null));
    try testing.expectError(error.LimitExceeded, archive.readByName(testing.allocator, "a", null));
}

test "resolved paths are bounded" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var deep: [1200]u8 = @splat('a');
    for (&deep, 0..) |*c, i| if (i % 2 == 1) {
        c.* = '/';
    };
    const long: [5000]u8 = @splat('x');
    try testing.expect(try package.resolveHref(a, &deep, "x") == .invalid);
    try testing.expect(try package.resolveHref(a, "", &long) == .invalid);
    try testing.expectEqualStrings("a/x", (try package.resolveHref(a, "a/b", "../x")).archive);
}

test "a package with too many entries is refused" {
    var diag: Diagnostic = .{};
    try testing.expectError(error.LimitExceeded, package.Package.parse(testing.allocator,
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><manifest><item/><item/><item/></manifest><spine/></package>
    , "p.opf", .{ .max_package_entries = 2 }, &diag));
    try testing.expectEqual(.limit_package_entries, diag.code.?);
}
