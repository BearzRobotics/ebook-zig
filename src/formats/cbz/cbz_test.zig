// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
const std = @import("std");
const mem = std.mem;
const testing = std.testing;

const ebook = @import("../../root.zig");
const Publication = ebook.Publication;

const info =
    \\<ComicInfo><Series>Tales</Series><Number>3</Number><Year>1999</Year><Month>4</Month>
    \\<Writer>A One, B Two</Writer><Genre>x, y</Genre><Manga>YesAndRightToLeft</Manga>
    \\<Pages><Page Image="1" Type="FrontCover"/><Page Image="2" Bookmark="Story"/><Page Image="9"/></Pages></ComicInfo>
;

test "a comic: page order, pictures and ComicInfo" {
    const gpa = testing.allocator;
    const file = try ebook.zip.testArchive(&.{
        .{ .name = "p10.png", .data = "ten" },
        .{ .name = "p2 #1.jpg", .data = "two" },
        .{ .name = "p1.jpg", .data = "one" },
        .{ .name = "ComicInfo.xml", .data = info },
        .{ .name = "__MACOSX/p1.jpg", .data = "junk" },
        .{ .name = "Thumbs.db", .data = "junk" },
    });
    defer gpa.free(file);
    var p = try Publication.open(gpa, file, .{}, null);
    defer p.deinit();
    try testing.expectEqual(.cbz, p.format);
    try testing.expectEqual(3, p.sections.len);
    try testing.expectEqualStrings("Tales #3", p.metadata.titles[0]);
    try testing.expectEqualStrings("1999-04", p.metadata.date);
    try testing.expectEqualStrings("B Two", p.metadata.contributors[1].name);
    try testing.expect(p.metadata.right_to_left);
    try testing.expectEqual(1, p.cover.?);
    try testing.expectEqualStrings("Story", p.toc[0].label);
    try testing.expectEqual(2, p.toc[0].target.?.section.?);
    try testing.expectEqualStrings("3", p.page_list[2].label);

    for ([_][]const u8{ "one", "two", "ten" }, 0..) |expected, i| {
        const picture = try p.read(gpa, p.pageImage(@intCast(i)).?, null);
        defer gpa.free(picture);
        try testing.expectEqualStrings(expected, picture);
        // The page's document leads to the same picture.
        const document = p.sections[i].document.?;
        var blocks = try p.blocks(gpa, document, null);
        defer blocks.deinit();
        try testing.expectEqual(1, blocks.blocks.len);
        try testing.expectEqual(p.pageImage(@intCast(i)).?, blocks.blocks[0].image.?.resource.?);
    }
    try testing.expect(p.pageImage(3) == null);
}

test "folders as contents, and what is not a comic" {
    const gpa = testing.allocator;
    const folders = try ebook.zip.testArchive(&.{
        .{ .name = "ch2/a.png", .data = "x" },
        .{ .name = "ch10/a.png", .data = "x" },
        .{ .name = "ComicInfo.xml", .data = "<broken" },
    });
    defer gpa.free(folders);
    var p = try Publication.open(gpa, folders, .{}, null);
    defer p.deinit();
    try testing.expectEqualStrings("ch2", p.toc[0].label);
    try testing.expectEqualStrings("ch10", p.toc[1].label);
    try testing.expect(p.problem != null);

    const other = try ebook.zip.testArchive(&.{ .{ .name = "a.png", .data = "x" }, .{ .name = "index.html", .data = "x" } });
    defer gpa.free(other);
    try testing.expectEqual(.zip, try ebook.detectFormat(gpa, other, .{}));
    try testing.expectError(error.Unsupported, Publication.open(gpa, other, .{}, null));
}

test "a comic under allocation failure" {
    const file = try ebook.zip.testArchive(&.{ .{ .name = "1.png", .data = "x" }, .{ .name = "ComicInfo.xml", .data = info } });
    defer testing.allocator.free(file);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: mem.Allocator, bytes: []const u8) !void {
            var p = try Publication.open(gpa, bytes, .{}, null);
            p.deinit();
        }
    }.run, .{file});
}
