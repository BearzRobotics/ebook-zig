// SPDX-License-Identifier: GPL-2.0-or-later
const std = @import("std");
const testing = std.testing;

const validate = @import("validate.zig");
const zip = @import("zip.zig");

const container = "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles><rootfile full-path='p.opf' media-type='application/oebps-package+xml'/></rootfiles></container>";

const good_opf =
    \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u">
    \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title>T</dc:title><dc:language>en</dc:language>
    \\<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata>
    \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest>
    \\<spine><itemref idref="n"/></spine></package>
;
const good_nav = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head><title>T</title></head><body><nav epub:type='toc'><ol><li><a href='nav.xhtml#h'>One</a></li></ol></nav><h1 id='h'>One</h1></body></html>";

fn report(opf: []const u8, nav: []const u8, extra: []const zip.TestZip.Spec) !validate.Report {
    var specs: std.ArrayList(zip.TestZip.Spec) = .empty;
    defer specs.deinit(testing.allocator);
    try specs.appendSlice(testing.allocator, &.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = container },
        .{ .name = "p.opf", .data = opf },
        .{ .name = "nav.xhtml", .data = nav },
    });
    try specs.appendSlice(testing.allocator, extra);
    const file = try zip.testArchive(specs.items);
    defer testing.allocator.free(file);
    return validate.validate(testing.allocator, file, .{});
}

test "a conforming publication has no findings" {
    var r = try report(good_opf, good_nav, &.{});
    defer r.deinit();
    for (r.findings) |f| std.debug.print("{f}\n", .{f});
    try testing.expectEqual(0, r.findings.len);
}

test "faults are found" {
    const opf =
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="none">
        \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title></dc:title>
        \\<meta property="x:y">1</meta><meta property="rendition:layout">sideways</meta></metadata>
        \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav mathml"/>
        \\<item id="a" href="a.xhtml" media-type="application/xhtml+xml" fallback="a"/>
        \\<item id="n" href="gone.png" media-type="image/png" properties="cover-image"/>
        \\<item id="r" href="http://x/y.png" media-type="image/png"/></manifest>
        \\<spine><itemref idref="n"/><itemref idref="zz"/></spine></package>
    ;
    const nav = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><body><nav epub:type='toc'><ol><li><a href='a.xhtml#nowhere'>One</a></li></ol></nav><img src='http://x/z.png'/><script/><p id='d'/><p id='d'/></body></html>";
    var r = try report(opf, nav, &.{
        .{ .name = "a.xhtml", .data = "<html" },
        .{ .name = "A.XHTML", .data = "x" },
        .{ .name = "bad:name", .data = "x" },
    });
    defer r.deinit();
    for ([_]validate.Rule{
        .required_metadata, .unique_identifier,  .modified_date,    .unknown_prefix,
        .property_value,    .fallback,           .duplicate_id,     .missing_resource,
        .remote_resource,   .spine,              .file_name,        .file_name_collision,
        .unlisted_file,     .document_malformed, .hyperlink_target, .property_undeclared,
        .property_unused,
    }) |rule| {
        testing.expect(r.has(rule)) catch |err| {
            std.debug.print("not found: {t}\n", .{rule});
            return err;
        };
    }
    try testing.expect(r.count(.@"error") > r.count(.warning));
}

test "unreadable input is a finding; findings are capped" {
    var r = try validate.validate(testing.allocator, "not a book", .{});
    defer r.deinit();
    try testing.expect(r.has(.unreadable));

    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(testing.allocator);
    try body.appendSlice(testing.allocator, "<html xmlns='http://www.w3.org/1999/xhtml'><body>");
    for (0..validate.max_findings + 5) |_| try body.appendSlice(testing.allocator, "<p id='x'/>");
    try body.appendSlice(testing.allocator, "</body></html>");
    var many = try report(good_opf, body.items, &.{});
    defer many.deinit();
    try testing.expectEqual(validate.max_findings, many.findings.len);
    try testing.expect(many.truncated);
}

fn run(gpa: std.mem.Allocator, file: []const u8) !void {
    var r = try validate.validate(gpa, file, .{});
    r.deinit();
}

test "every allocation failure is clean" {
    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = container },
        .{ .name = "p.opf", .data = good_opf },
        .{ .name = "nav.xhtml", .data = good_nav },
    });
    defer testing.allocator.free(file);
    try testing.checkAllAllocationFailures(testing.allocator, run, .{file});
}
