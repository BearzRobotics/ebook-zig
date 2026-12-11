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

const jpeg = "\xff\xd8 picture";

test "a CBR comic: page order, pictures and ComicInfo" {
    const gpa = testing.allocator;
    if (!ebook.rar.enabled) return error.SkipZigTest;
    const file = try ebook.rar.testArchive(gpa, &.{
        .{ "p10.png", "ten" },
        .{ "p2.jpg", "two" },
        .{ "../p1.jpg", "one" },
        .{ "ComicInfo.xml", info },
        .{ "Thumbs.db", "junk" },
    });
    defer gpa.free(file);
    try testing.expectEqual(.cbr, try ebook.detect.detect(gpa, file, .{}));
    var p = try Publication.open(gpa, file, .{}, null);
    defer p.deinit();
    try testing.expectEqual(.cbr, p.format);
    try testing.expectEqual(3, p.sections.len);
    try testing.expectEqualStrings("Tales #3", p.metadata.titles[0]);
    try testing.expect(p.problem == null);
    // The unsafe name was replaced, so it sorts as `entry2.jpg`.
    for ([_][]const u8{ "one", "two", "ten" }, 0..) |expected, i| {
        const picture = try p.read(gpa, p.pageImage(@intCast(i)).?, null);
        defer gpa.free(picture);
        try testing.expectEqualStrings(expected, picture);
        var blocks = try p.blocks(gpa, p.sections[i].document.?, null);
        defer blocks.deinit();
        try testing.expectEqual(p.pageImage(@intCast(i)).?, blocks.blocks[0].image.?.resource.?);
    }
    try testing.expectEqualStrings("entry2.jpg", p.resources[0].path);
}

test "a damaged or truncated CBR gives what it can" {
    const gpa = testing.allocator;
    if (!ebook.rar.enabled) return error.SkipZigTest;
    const file = try ebook.rar.testArchive(gpa, &.{ .{ "1.jpg", jpeg }, .{ "2.jpg", jpeg } });
    defer gpa.free(file);

    // A changed byte in the first picture fails its checksum; the other reads.
    const damaged = try gpa.dupe(u8, file);
    defer gpa.free(damaged);
    damaged[mem.indexOf(u8, damaged, "picture").?] = 'P';
    var p = try Publication.open(gpa, damaged, .{}, null);
    defer p.deinit();
    var diag: ebook.Diagnostic = .{};
    try testing.expectError(error.CorruptEntry, p.read(gpa, 0, &diag));
    try testing.expectEqual(.rar_invalid, diag.code);
    const second = try p.read(gpa, 1, null);
    defer gpa.free(second);
    try testing.expectEqualStrings(jpeg, second);

    // Every cut either opens or fails cleanly.
    for (0..file.len) |n| {
        var cut = Publication.open(gpa, file[0..n], .{}, null) catch continue;
        defer cut.deinit();
        for (0..cut.sections.len) |i| {
            const picture = cut.read(gpa, @intCast(i), null) catch continue;
            gpa.free(picture);
        }
    }

    try testing.expectError(error.LimitExceeded, Publication.open(gpa, file, .{ .max_archive_entries = 1 }, null));
    var small = try Publication.open(gpa, file, .{ .max_entry_bytes = 4 }, null);
    defer small.deinit();
    try testing.expectError(error.LimitExceeded, small.read(gpa, 0, null));
}

test "a RAR 5 comic: stored pictures are checked against their CRC-32" {
    const gpa = testing.allocator;
    if (!ebook.rar.enabled) return error.SkipZigTest;
    const file = try ebook.rar.testArchive5(gpa, &.{ .{ "ch/", "" }, .{ "ch/2.jpg", jpeg }, .{ "1.jpg", jpeg }, .{ "ComicInfo.xml", info } });
    defer gpa.free(file);
    try testing.expectEqual(.cbr, try ebook.detect.detect(gpa, file, .{}));
    {
        var p = try Publication.open(gpa, file, .{}, null);
        defer p.deinit();
        try testing.expectEqual(2, p.sections.len);
        try testing.expectEqualStrings("1.jpg", p.resources[0].path);
        try testing.expectEqualStrings("ch/2.jpg", p.resources[1].path);
        for (0..2) |i| {
            const picture = try p.read(gpa, p.pageImage(@intCast(i)).?, null);
            defer gpa.free(picture);
            try testing.expectEqualStrings(jpeg, picture);
        }
    }
    // libarchive hands a stored RAR 5 file over without looking at its CRC.
    // A changed byte of the first picture fails here; the other one reads.
    const damaged = try gpa.dupe(u8, file);
    defer gpa.free(damaged);
    damaged[mem.indexOf(u8, damaged, "picture").?] = 'P';
    var p = try Publication.open(gpa, damaged, .{}, null);
    defer p.deinit();
    var diag: ebook.Diagnostic = .{};
    var failed: usize = 0;
    var kept: usize = 0;
    for (0..p.sections.len) |i| {
        const picture = p.read(gpa, p.pageImage(@intCast(i)).?, &diag) catch |err| {
            try testing.expectEqual(error.CorruptEntry, err);
            try testing.expectEqual(.rar_invalid, diag.code);
            failed += 1;
            continue;
        };
        defer gpa.free(picture);
        try testing.expectEqualStrings(jpeg, picture);
        kept += 1;
    }
    try testing.expectEqual(1, failed);
    try testing.expectEqual(1, kept);
}

test "a RAR 4 comic with names beyond ASCII, whatever the locale" {
    const gpa = testing.allocator;
    if (!ebook.rar.enabled) return error.SkipZigTest;
    // The name in WinRAR's Unicode form; libarchive needs a locale with these
    // letters to give it, and the process here has the "C" locale.
    const file = try ebook.rar.testArchiveUnicode(gpa, &.{ .{ "página2.jpg", "two" }, .{ "p\u{e1}gina1.jpg", "one" }, .{ "日本/3.jpg", "three" }, .{ "plain.txt", "x" } });
    defer gpa.free(file);
    var p = try Publication.open(gpa, file, .{}, null);
    defer p.deinit();
    try testing.expectEqual(3, p.sections.len);
    try testing.expect(p.problem == null);
    for ([_][]const u8{ "página1.jpg", "página2.jpg", "日本/3.jpg" }, [_][]const u8{ "one", "two", "three" }, 0..) |path, data, i| {
        try testing.expectEqualStrings(path, p.resources[i].path);
        const picture = try p.read(gpa, @intCast(i), null);
        defer gpa.free(picture);
        try testing.expectEqualStrings(data, picture);
    }
}

test "a CBR under allocation failure" {
    if (!ebook.rar.enabled) return error.SkipZigTest;
    const file = try ebook.rar.testArchive(testing.allocator, &.{ .{ "1.jpg", jpeg }, .{ "ComicInfo.xml", info } });
    defer testing.allocator.free(file);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: mem.Allocator, bytes: []const u8) !void {
            var p = try Publication.open(gpa, bytes, .{}, null);
            defer p.deinit();
            const picture = try p.read(gpa, 0, null);
            gpa.free(picture);
        }
    }.run, .{file});
}

const pages = [_][]const u8{
    @embedFile("../../testdata/p1.png"),
    @embedFile("../../testdata/p2.png"),
    @embedFile("../../testdata/p10.png"),
};

/// Opens `file` and expects the three test pages and the metadata.
fn expectPages(file: []const u8, format: ebook.Format) !void {
    const gpa = testing.allocator;
    var p = try Publication.open(gpa, file, .{}, null);
    defer p.deinit();
    try testing.expectEqual(format, p.format);
    try testing.expectEqualStrings("Tales #3", p.metadata.titles[0]);
    try testing.expect(p.problem == null);
    try testing.expectEqual(pages.len, p.sections.len);
    // Backwards, so that no read leans on the one before.
    var i: usize = pages.len;
    while (i > 0) {
        i -= 1;
        const picture = try p.read(gpa, p.pageImage(@intCast(i)).?, null);
        defer gpa.free(picture);
        try testing.expectEqualStrings(pages[i], picture);
    }
}

// Written by 7-Zip 26.00: solid LZMA2 and LZMA with a 4 KiB dictionary,
// which the files are longer than, Deflate, and Delta before LZMA2.
test "CB7 comics from 7-Zip" {
    try expectPages(@embedFile("../../testdata/lzma2.cb7"), .cb7);
    try expectPages(@embedFile("../../testdata/lzma.cb7"), .cb7);
    try expectPages(@embedFile("../../testdata/deflate.cb7"), .cb7);
    try expectPages(@embedFile("../../testdata/delta.cb7"), .cb7);
    try expectPages(@embedFile("../../testdata/ppmd.cb7"), .cb7);
}

test "CB7 entries that are not read" {
    const gpa = testing.allocator;
    var diag: ebook.Diagnostic = .{};
    // Encryption: the archive lists, the pages do not read.
    {
        var p = try Publication.open(gpa, @embedFile("../../testdata/encrypted.cb7"), .{}, null);
        defer p.deinit();
        try testing.expectEqual(3, p.sections.len);
        try testing.expectError(error.Unsupported, p.read(gpa, 0, &diag));
        try testing.expectEqual(.sevenz_encrypted, diag.code);
    }
    // With the names encrypted too there is nothing to list.
    try testing.expectError(error.Unsupported, Publication.open(gpa, @embedFile("../../testdata/hidden.cb7"), .{}, &diag));
    try testing.expectEqual(.sevenz_encrypted, diag.code);
}

/// Opens every cut and many changed bytes of `file`, and reads what lists.
fn damage(file: []const u8) !void {
    const gpa = testing.allocator;
    const copy = try gpa.dupe(u8, file);
    defer gpa.free(copy);
    var prng = std.Random.DefaultPrng.init(0xc0);
    const random = prng.random();
    for (0..600) |round| {
        @memcpy(copy, file);
        var cut = copy;
        if (round < 200) cut = copy[0 .. copy.len * round / 200] else for (0..random.intRangeAtMost(usize, 1, 4)) |_| {
            copy[random.uintLessThan(usize, copy.len)] ^= random.int(u8);
        }
        var p = Publication.open(gpa, cut, .{ .max_entry_bytes = 1 << 20 }, null) catch continue;
        defer p.deinit();
        for (0..p.sections.len) |i| {
            const picture = p.read(gpa, @intCast(i), null) catch continue;
            gpa.free(picture);
        }
    }
}

// `gnu.cbt` through `gzip -9`, `bzip2 -9`, `xz -9` and `zstd -19`.
const compressed_tars = [_][]const u8{
    @embedFile("../../testdata/gz.cbt"),
    @embedFile("../../testdata/bz2.cbt"),
    @embedFile("../../testdata/xz.cbt"),
    @embedFile("../../testdata/zst.cbt"),
};

test "compressed tar comics" {
    const gpa = testing.allocator;
    var diag: ebook.Diagnostic = .{};
    for (compressed_tars) |file| {
        try testing.expectEqual(.cbt, try ebook.detect.detect(gpa, file, .{}));
        try expectPages(file, .cbt);
        try testing.expectError(error.LimitExceeded, Publication.open(gpa, file, .{ .max_unpacked_tar = 1000 }, &diag));
        try testing.expectEqual(.limit_inflated_bytes, diag.code);
        try damage(file);
        try testing.checkAllAllocationFailures(testing.allocator, struct {
            fn run(a: mem.Allocator, bytes: []const u8) !void {
                var p = try Publication.open(a, bytes, .{}, null);
                defer p.deinit();
                const picture = try p.read(a, 0, null);
                a.free(picture);
            }
        }.run, .{file});
    }
}

test "damaged CB7 and CBT comics are errors, never crashes" {
    try damage(@embedFile("../../testdata/lzma2.cb7"));
    try damage(@embedFile("../../testdata/lzma.cb7"));
    try damage(@embedFile("../../testdata/delta.cb7"));
    try damage(@embedFile("../../testdata/pax.cbt"));
    try damage(@embedFile("../../testdata/gnu.cbt"));
}

// Changed headers with their checksum put right, so that the parser and not
// the checksum meets them.
test "a 7z header with changes and a right checksum" {
    const gpa = testing.allocator;
    const file = try ebook.sevenz.testArchive(gpa, &.{ .{ "1.jpg", jpeg }, .{ "a/2.jpg", jpeg }, .{ "ComicInfo.xml", info } });
    defer gpa.free(file);
    const header = 32 + mem.readInt(u64, file[12..20], .little);
    const copy = try gpa.dupe(u8, file);
    defer gpa.free(copy);
    var prng = std.Random.DefaultPrng.init(0x72);
    const random = prng.random();
    for (0..4000) |_| {
        @memcpy(copy, file);
        for (0..random.intRangeAtMost(usize, 1, 5)) |_| {
            copy[random.intRangeLessThan(usize, @intCast(header), copy.len)] = random.int(u8);
        }
        mem.writeInt(u32, copy[28..32], std.hash.Crc32.hash(copy[@intCast(header)..]), .little);
        mem.writeInt(u32, copy[8..12], std.hash.Crc32.hash(copy[12..32]), .little);
        var p = Publication.open(gpa, copy, .{ .max_entry_bytes = 1 << 20 }, null) catch continue;
        defer p.deinit();
        for (0..p.sections.len) |i| {
            const picture = p.read(gpa, @intCast(i), null) catch continue;
            gpa.free(picture);
        }
    }
}

test "a stored 7z and a CBT built here" {
    const gpa = testing.allocator;
    const seven = try ebook.sevenz.testArchive(gpa, &.{ .{ "p10.png", "ten" }, .{ "../p1.jpg", "one" }, .{ "p2.jpg", "two" }, .{ "ComicInfo.xml", info } });
    defer gpa.free(seven);
    const tarred = try ebook.tar.testArchive(gpa, &.{
        .{ .name = "dir/", .data = "", .kind = '5' },
        .{ .name = "./p10.png", .data = "ten" },
        .{ .name = "link.png", .data = "", .kind = '2' },
        .{ .name = "../p1.jpg", .data = "one" },
        .{ .name = "p2.jpg", .data = "two" },
        .{ .name = "ComicInfo.xml", .data = info },
    });
    defer gpa.free(tarred);
    for ([_][]const u8{ seven, tarred }, [_]ebook.Format{ .cb7, .cbt }) |file, format| {
        try testing.expectEqual(format, try ebook.detect.detect(gpa, file, .{}));
        var p = try Publication.open(gpa, file, .{}, null);
        defer p.deinit();
        try testing.expectEqual(3, p.sections.len);
        // The unsafe name was replaced, so it sorts as `entry<n>.jpg`.
        for ([_][]const u8{ "one", "two", "ten" }, 0..) |expected, i| {
            const picture = try p.read(gpa, p.pageImage(@intCast(i)).?, null);
            defer gpa.free(picture);
            try testing.expectEqualStrings(expected, picture);
        }
        try testing.expectError(error.LimitExceeded, Publication.open(gpa, file, .{ .max_archive_entries = 1 }, null));
        var small = try Publication.open(gpa, file, .{ .max_entry_bytes = 2 }, null);
        defer small.deinit();
        try testing.expectError(error.LimitExceeded, small.read(gpa, 0, null));
    }
    // A tar cut inside its second file keeps the first and says so.
    var cut = try Publication.open(gpa, tarred[0 .. 4 * 512 + 100], .{}, null);
    defer cut.deinit();
    try testing.expectEqual(1, cut.sections.len);
    try testing.expectEqual(.tar_invalid, cut.problem.?.code);
}

test "CB7 and CBT under allocation failure" {
    for ([_][]const u8{ @embedFile("../../testdata/lzma2.cb7"), @embedFile("../../testdata/lzma.cb7"), @embedFile("../../testdata/gnu.cbt") }) |file| {
        try testing.checkAllAllocationFailures(testing.allocator, struct {
            fn run(gpa: mem.Allocator, bytes: []const u8) !void {
                var p = try Publication.open(gpa, bytes, .{}, null);
                defer p.deinit();
                const picture = try p.read(gpa, 0, null);
                gpa.free(picture);
            }
        }.run, .{file});
    }
}

// Real CBZ files name their pages `/001.jpg`; Windows tools write `a\\1.jpg`.
test "page names that are not safe paths" {
    const gpa = testing.allocator;
    const file = try ebook.zip.testArchive(&.{
        .{ .name = "/002.jpg", .data = "two" },
        .{ .name = "dir\\010.jpg", .data = "three" },
        .{ .name = "/001.jpg", .data = "one" },
        .{ .name = "../zz.jpg", .data = "four" },
    });
    defer gpa.free(file);
    var p = try Publication.open(gpa, file, .{}, null);
    defer p.deinit();
    for ([_][]const u8{ "001.jpg", "002.jpg", "dir/010.jpg", "entry3.jpg" }, [_][]const u8{ "one", "two", "three", "four" }, 0..) |path, data, i| {
        try testing.expectEqualStrings(path, p.resources[i].path);
        const picture = try p.read(gpa, @intCast(i), null);
        defer gpa.free(picture);
        try testing.expectEqualStrings(data, picture);
    }
}
