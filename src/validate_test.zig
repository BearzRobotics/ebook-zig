// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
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

test "collections follow their content model" {
    const good = good_opf[0..std.mem.indexOf(u8, good_opf, "</package>").?];
    const fine = try std.fmt.allocPrint(testing.allocator, "{s}<collection role='shelf http://example.org/r#x'><metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>I</dc:title></metadata><collection role='shelf'><link href='nav.xhtml'/></collection><link href='nav.xhtml'/></collection></package>", .{good});
    defer testing.allocator.free(fine);
    var ok = try report(fine, good_nav, &.{});
    defer ok.deinit();
    try testing.expectEqual(0, ok.findings.len);
    for ([_][]const u8{
        "<collection><link href='nav.xhtml'/></collection>",
        "<collection role='a b!'><link href='nav.xhtml'/></collection>",
        "<collection role='index'/>",
        "<collection role='index'><link href='nav.xhtml'/><collection role='x'><link href='nav.xhtml'/></collection></collection>",
        "<collection role='index'><link href=''/></collection>",
        "<collection role='index'><metadata/><metadata/><link href='nav.xhtml'/></collection>",
        "<collection role='index'><link href='nav.xhtml'/><metadata/></collection>",
    }) |bad| {
        const opf = try std.fmt.allocPrint(testing.allocator, "{s}{s}</package>", .{ good, bad });
        defer testing.allocator.free(opf);
        var r = try report(opf, good_nav, &.{});
        defer r.deinit();
        testing.expect(r.has(.collection)) catch |err| {
            std.debug.print("not found: {s}\n", .{bad});
            return err;
        };
    }
}

test "the collection roles of the extension specifications" {
    const good = good_opf[0..std.mem.indexOf(u8, good_opf, "</package>").?];
    const fine = try std.fmt.allocPrint(testing.allocator, "{s}" ++
        "<collection role='index'><collection role='index-group'><link href='nav.xhtml#a'/></collection><link href='nav.xhtml'/></collection>" ++
        "<collection role='preview'><collection role='manifest'><link href='nav.xhtml'/></collection><link href='nav.xhtml#h'/></collection></package>", .{good});
    defer testing.allocator.free(fine);
    // An index collection leads to an index (Indexes 1.0 §3.1).
    const indexed = try std.mem.replaceOwned(u8, testing.allocator, good_nav, "</body>", "<section epub:type=\"index\"><ul><li>a</li></ul></section></body>");
    defer testing.allocator.free(indexed);
    var ok = try report(fine, indexed, &.{});
    defer ok.deinit();
    for (ok.findings) |f| std.debug.print("{f}\n", .{f});
    try testing.expectEqual(0, ok.findings.len);
    for ([_][]const u8{
        "<collection role='index'><collection role='other'><link href='nav.xhtml'/></collection></collection>",
        "<collection role='index-group'><link href='nav.xhtml'/></collection>",
        "<collection role='index'><collection role='index-group'><collection role='index-group'><link href='nav.xhtml'/></collection></collection></collection>",
        "<collection role='manifest'><link href='nav.xhtml'/></collection>",
        "<collection role='x'><collection role='manifest'><link href='nav.xhtml'/></collection><collection role='manifest'><link href='nav.xhtml'/></collection></collection>",
        "<collection role='x'><collection role='manifest'><link href='gone.css'/></collection></collection>",
        "<collection role='preview'><link href='nav.xhtml'/></collection>",
        "<collection role='preview'><collection role='manifest'><link href='nav.xhtml'/></collection><link href='nav.xhtml#epubcfi(/6/2)'/></collection>",
        "<collection role='preview'><collection role='manifest'><link href='nav.xhtml'/></collection><link href='elsewhere.xhtml'/></collection>",
        "<collection role='dictionary'><link href='nav.xhtml'/></collection>",
        "<collection role='dictionary'><collection role='x'><link href='nav.xhtml'/></collection><link href='nav.xhtml'/></collection>",
    }) |bad| {
        const opf = try std.fmt.allocPrint(testing.allocator, "{s}{s}</package>", .{ good, bad });
        defer testing.allocator.free(opf);
        var r = try report(opf, good_nav, &.{});
        defer r.deinit();
        testing.expect(r.has(.collection)) catch |err| {
            std.debug.print("not found: {s}\n", .{bad});
            return err;
        };
    }
}

test "META-INF files, remote and overlay faults" {
    const opf =
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u">
        \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title>T</dc:title><dc:language>en</dc:language>
        \\<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta><meta property="media:active-class">a b</meta></metadata>
        \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav rendition:layout-pre-paginated"/>
        \\<item id="r" href="https://example.org/d.xhtml" media-type="application/xhtml+xml"/>
        \\<item id="f" href="https://example.org/f.woff" media-type="font/woff"/></manifest>
        \\<spine><itemref idref="n"/></spine></package>
    ;
    var r = try report(opf, good_nav, &.{.{ .name = "META-INF/signatures.xml", .data = container }});
    defer r.deinit();
    var remote: usize = 0;
    for (r.findings) |f| remote += @intFromBool(f.rule == .remote_resource);
    try testing.expectEqual(1, remote);
    for ([_]validate.Rule{ .container_file, .property_value, .media_overlay }) |rule| try testing.expect(r.has(rule));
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

/// The navigation document as `good_nav`, plus a page `a.xhtml` whose item and
/// neighbours are given.
fn page(comptime items: []const u8, comptime head: []const u8, comptime body: []const u8) [2][]const u8 {
    const opf = comptime good_opf[0..std.mem.indexOf(u8, good_opf, "</manifest>").?] ++
        "<item id='a' href='a.xhtml' media-type='application/xhtml+xml'/>" ++ items ++
        "</manifest><spine><itemref idref='n'/><itemref idref='a'/></spine></package>";
    const doc = "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>A</title>" ++ head ++ "</head><body>" ++ body ++ "</body></html>";
    return .{ opf, doc };
}

test "foreign resources need a fallback where they are shown" {
    const items = "<item id='x' href='i.xyz' media-type='image/x-y' fallback='j'/><item id='j' href='j.png' media-type='image/png'/>" ++
        "<item id='b' href='b.xyz' media-type='image/x-y'/><item id='s' href='s.foo' media-type='audio/x-foo'/>" ++
        "<item id='m' href='m.mp3' media-type='audio/mpeg'/><item id='v' href='v.bin' media-type='video/mp4'/>";
    const files = [_]zip.TestZip.Spec{
        .{ .name = "i.xyz", .data = "x" }, .{ .name = "j.png", .data = "\x89PNG" }, .{ .name = "b.xyz", .data = "x" },
        .{ .name = "s.foo", .data = "x" }, .{ .name = "m.mp3", .data = "x" },       .{ .name = "v.bin", .data = "x" },
    };
    // A manifest fallback, a second source, content inside an object, video.
    const fine = page(items, "", "<img src='i.xyz' alt=''/><audio><source src='s.foo'/><source src='m.mp3'/></audio>" ++
        "<object data='b.xyz'><p>No picture</p></object><video src='v.bin'/>");
    for ([_][]const u8{
        "<img src='b.xyz' alt=''/>",
        "<picture><img src='i.xyz' alt=''/></picture>",
        "<audio src='s.foo'>No sound</audio>",
        "<img src='data:image/x-y;base64,AAAA' alt=''/>",
        "<img src='v.bin' alt=''/>",
    }) |body| {
        const opf = page(items, "", "")[0];
        var doc: std.ArrayList(u8) = .empty;
        defer doc.deinit(testing.allocator);
        try doc.print(testing.allocator, "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>A</title></head><body>{s}</body></html>", .{body});
        var r = try report(opf, good_nav, &(files ++ [_]zip.TestZip.Spec{.{ .name = "a.xhtml", .data = doc.items }}));
        defer r.deinit();
        testing.expect(r.has(.foreign_resource)) catch |err| {
            std.debug.print("accepted: {s}\n", .{body});
            return err;
        };
    }
    var r = try report(fine[0], good_nav, &(files ++ [_]zip.TestZip.Spec{.{ .name = "a.xhtml", .data = fine[1] }}));
    defer r.deinit();
    for (r.findings) |f| std.debug.print("{f}\n", .{f});
    try testing.expectEqual(0, r.findings.len);
}

test "style, document type, language and fixed-layout faults" {
    const opf =
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u">
        \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title>T</dc:title><dc:language>en</dc:language>
        \\<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta><meta property="rendition:layout">pre-paginated</meta>
        \\<link rel="record" href="c.css"/></metadata>
        \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        \\<item id="c" href="c.css" media-type="text/css"/></manifest>
        \\<spine><itemref idref="n"/></spine></package>
    ;
    const nav = "<?xml-stylesheet href='gone.css'?><!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.1//EN' 'x.dtd' [<!ENTITY e SYSTEM 'e'>]>" ++
        "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops' lang='en' xml:lang='fr'>" ++
        "<head><title>T</title><meta name='viewport' content='width=600px, height=800'/><style>p { unicode-bidi: isolate }</style></head>" ++
        "<body><nav epub:type='toc'><ol><li><a href='nav.xhtml'>One</a></li></ol></nav></body></html>";
    var r = try report(opf, nav, &.{.{ .name = "c.css", .data = "@charset \"latin1\"; @media screen { p { direction: rtl } } p { src: url('') }" }});
    defer r.deinit();
    for ([_]validate.Rule{ .css, .doctype, .viewport, .property_value, .missing_resource, .bad_url }) |rule| {
        testing.expect(r.has(rule)) catch |err| {
            std.debug.print("not found: {t}\n", .{rule});
            return err;
        };
    }

    // A prolog that stops half way.
    for ([_][]const u8{ "<!DOCTYPE", "<!DOCTYPE a [", "<?xml-stylesheet", "<!--", "<?xml-stylesheet href=?><a/>" }) |broken| {
        var damaged = try report(opf, broken, &.{});
        damaged.deinit();
    }

    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = container },
        .{ .name = "p.opf", .data = opf },
        .{ .name = "nav.xhtml", .data = nav },
        .{ .name = "c.css", .data = "p { direction: rtl }" },
    });
    defer testing.allocator.free(file);
    try testing.checkAllAllocationFailures(testing.allocator, run, .{file});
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

test "region-based navigation" {
    const opf =
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u">
        \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title>T</dc:title><dc:language>en</dc:language>
        \\<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata>
        \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        \\<item id="p" href="page.xhtml" media-type="application/xhtml+xml"/>
        \\<item id="d" href="data.xhtml" media-type="application/xhtml+xml" properties="data-nav"/></manifest>
        \\<spine><itemref idref="n"/><itemref idref="p" properties="rendition:layout-pre-paginated"/></spine></package>
    ;
    const page_ = "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>P</title><meta name='viewport' content='width=10,height=10'/></head><body><p id='r'>x</p></body></html>";
    const head = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head><title>D</title></head><body>";
    const cases = [_]struct { []const u8, bool }{
        .{ "<nav epub:type='region-based'><ol><li><a href='page.xhtml#xywh=percent:5,5,15,15'></a><ol><li><a href='page.xhtml#xyr=50,50,25'></a></li></ol></li>" ++
            "<li><span><a href='page.xhtml#xyn=percent:0,50,50,0,100,50'></a><a href='page.xhtml#id=r'></a></span></li></ol></nav><nav epub:type='other'><p>y</p></nav>", true },
        .{ "<nav><ol/></nav>", false },
        .{ "<nav epub:type='region-based'><ol/><ol/></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li/></ol></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li><a></a></li></ol></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li><span><a href='page.xhtml'></a></span></li></ol></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li><a href='page.xhtml#xywh=1,2,3'></a></li></ol></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li><a href='page.xhtml#xyn=1,2,3,4,5'></a></li></ol></nav>", false },
        .{ "<nav epub:type='region-based'><ol><li><a href='nav.xhtml'></a></li></ol></nav>", false },
    };
    for (cases) |case| {
        const data = try std.fmt.allocPrint(testing.allocator, "{s}{s}</body></html>", .{ head, case[0] });
        defer testing.allocator.free(data);
        var r = try report(opf, good_nav, &.{ .{ .name = "page.xhtml", .data = page_ }, .{ .name = "data.xhtml", .data = data } });
        defer r.deinit();
        testing.expectEqual(case[1], r.findings.len == 0) catch |err| {
            std.debug.print("{s}\n", .{case[0]});
            for (r.findings) |f| std.debug.print("{f}\n", .{f});
            return err;
        };
    }
}

const xhtml_open = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head><title>T</title></head>";

/// A package with `metadata` added, `items` in the manifest and `collections`.
fn extensionOpf(gpa: std.mem.Allocator, metadata: []const u8, items: []const u8, collections: []const u8) ![]u8 {
    return std.fmt.allocPrint(gpa,
        \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="u">
        \\<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="u">i</dc:identifier><dc:title>T</dc:title><dc:language>en</dc:language>
        \\<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>{s}</metadata>
        \\<manifest><item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>{s}</manifest>
        \\<spine><itemref idref="n"/></spine>{s}</package>
    , .{ metadata, items, collections });
}

/// How many findings of the extension rules the publication has.
fn extensionFindings(metadata: []const u8, items: []const u8, collections: []const u8, files: []const zip.TestZip.Spec) !usize {
    const opf = try extensionOpf(testing.allocator, metadata, items, collections);
    defer testing.allocator.free(opf);
    var r = try report(opf, good_nav, files);
    defer r.deinit();
    var n: usize = 0;
    for (r.findings) |f| {
        if (f.rule == .extension) n += 1;
    }
    return n;
}

test "indexes: only a publication that says it is one is held to the rules" {
    const item = "<item id='x' href='x.xhtml' media-type='application/xhtml+xml' properties='index'/>";
    const plain = "<item id='x' href='x.xhtml' media-type='application/xhtml+xml'/>";
    const good = xhtml_open ++ "<body epub:type='index'><section epub:type='index-headnotes'><ul><li>a</li></ul></section><section epub:type='index-group'><h2>A</h2><ul><li>a</li></ul></section></body></html>";
    const empty = xhtml_open ++ "<body epub:type='index'><h2>Index</h2></body></html>";
    const mixed = xhtml_open ++ "<body><section epub:type='index'><section epub:type='index-group'><ul/><ul/></section><ul/></section></body></html>";
    try testing.expectEqual(0, try extensionFindings("", item, "", &.{.{ .name = "x.xhtml", .data = good }}));
    try testing.expectEqual(1, try extensionFindings("", item, "", &.{.{ .name = "x.xhtml", .data = empty }}));
    try testing.expectEqual(2, try extensionFindings("", item, "", &.{.{ .name = "x.xhtml", .data = mixed }}));
    // Every document of an index collection is part of the index.
    const both = "<collection role='index'><link href='x.xhtml'/><link href='y.xhtml'/></collection>";
    try testing.expectEqual(1, try extensionFindings("", plain ++ "<item id='y' href='y.xhtml' media-type='application/xhtml+xml'/>", both, &.{ .{ .name = "x.xhtml", .data = good }, .{ .name = "y.xhtml", .data = xhtml_open ++ "<body/></html>" } }));
    // A marked index in an ordinary book is not looked at.
    try testing.expectEqual(0, try extensionFindings("", plain, "", &.{.{ .name = "x.xhtml", .data = empty }}));
    // A whole publication, or a collection, that holds no index.
    const none = xhtml_open ++ "<body><p/></body></html>";
    try testing.expectEqual(1, try extensionFindings("<dc:type>index</dc:type>", plain, "", &.{.{ .name = "x.xhtml", .data = none }}));
    try testing.expectEqual(1, try extensionFindings("", plain, "<collection role='index'><link href='x.xhtml'/></collection>", &.{.{ .name = "x.xhtml", .data = none }}));
}

const dictionary_metadata = "<dc:type>dictionary</dc:type><meta property='source-language'>en</meta><meta property='target-language'>fr</meta>";
const dictionary_items = "<item id='x' href='x.xhtml' media-type='application/xhtml+xml'/><item id='k' href='k.xml' media-type='application/vnd.epub.search-key-map+xml' properties='dictionary search-key-map'/>";
const dictionary_page = xhtml_open ++ "<body epub:type='dictionary'><article id='cat'><dfn>cat</dfn></article></body></html>";
const good_map = "<search-key-map xmlns='http://www.idpf.org/2007/ops' xml:lang='en'><search-key-group href='x.xhtml#cat'><match><value value='cat'/></match><match value='cats' href='x.xhtml#cat'/></search-key-group></search-key-map>";

fn dictionaryFindings(metadata: []const u8, chapter: []const u8, map: []const u8) !usize {
    return extensionFindings(metadata, dictionary_items, "", &.{ .{ .name = "x.xhtml", .data = chapter }, .{ .name = "k.xml", .data = map } });
}

test "dictionaries and their search key maps" {
    try testing.expectEqual(0, try dictionaryFindings(dictionary_metadata, dictionary_page, good_map));
    // No dc:type is only a warning; no languages.
    try testing.expectEqual(0, try dictionaryFindings("", dictionary_page, good_map));
    try testing.expectEqual(2, try dictionaryFindings("<dc:type>dictionary</dc:type>", dictionary_page, good_map));
    // No article; no dictionary at all.
    try testing.expectEqual(1, try dictionaryFindings(dictionary_metadata, xhtml_open ++ "<body epub:type='dictionary'><p id='cat'/></body></html>", good_map));
    try testing.expectEqual(1, try dictionaryFindings(dictionary_metadata, xhtml_open ++ "<body><p id='cat'/></body></html>", good_map));
    const open = "<search-key-map xmlns='http://www.idpf.org/2007/ops' xml:lang='en'>";
    for ([_][]const u8{
        "<other/>",
        open ++ "</search-key-map>",
        "<search-key-map xmlns='http://www.idpf.org/2007/ops'><search-key-group href='x.xhtml'><match value='a'/></search-key-group></search-key-map>",
        open ++ "<search-key-group><match value='a'/></search-key-group></search-key-map>",
        open ++ "<search-key-group href='x.xhtml'/></search-key-map>",
        open ++ "<search-key-group href='x.xhtml'><match/></search-key-group></search-key-map>",
        open ++ "<search-key-group href='x.xhtml'><match><value/></match></search-key-group></search-key-map>",
        open ++ "<search-key-group href='k.xml'><match value='a'/></search-key-group></search-key-map>",
        open ++ "<search-key-group href='http://example.org/'><match value='a'/></search-key-group></search-key-map>",
    }) |map| {
        testing.expect(try dictionaryFindings(dictionary_metadata, dictionary_page, map) != 0) catch |err| {
            std.debug.print("accepted: {s}\n", .{map});
            return err;
        };
    }
    // Not XML: reported, not as a fault of this kind.
    try testing.expectEqual(0, try dictionaryFindings(dictionary_metadata, dictionary_page, "<search-key-map"));
}

test "a preview does not take its source's identifier" {
    try testing.expectEqual(1, try extensionFindings("<dc:type>preview</dc:type><dc:source>i</dc:source>", "", "", &.{}));
    try testing.expectEqual(0, try extensionFindings("<dc:type>preview</dc:type><dc:source>j</dc:source>", "", "", &.{}));
}

test "a region-based nav outside the data navigation document holds one list" {
    const unlisted = xhtml_open ++ "<body><nav epub:type='region-based'/></body></html>";
    const opf = try extensionOpf(testing.allocator, "", "<item id='x' href='x.xhtml' media-type='application/xhtml+xml'/>", "");
    defer testing.allocator.free(opf);
    var r = try report(opf, good_nav, &.{.{ .name = "x.xhtml", .data = unlisted }});
    defer r.deinit();
    try testing.expect(r.has(.navigation_document));
}

const two_packages = "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container' xmlns:rendition='http://www.idpf.org/2013/rendition'><rootfiles><rootfile full-path='p.opf' media-type='application/oebps-package+xml'/><rootfile full-path='q.opf' media-type='application/oebps-package+xml' {s}/></rootfiles>{s}</container>";
const mapping_link = "<links><link href='m.xhtml' rel='mapping' media-type='application/xhtml+xml'/></links>";
const mapping_head = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head><meta name='epub.multiple.renditions.version' content='1.0'/></head><body>";
const mapping = mapping_head ++ "<nav epub:type='resource-map'><ul><li><a href='p.opf'/></li><li><a href='q.opf'/></li></ul></nav></body></html>";
const shared_metadata = "<metadata xmlns='http://www.idpf.org/2013/metadata' xmlns:dc='http://purl.org/dc/elements/1.1/' unique-identifier='u'><dc:identifier id='u'>i</dc:identifier><meta property='dcterms:modified'>2026-01-01T00:00:00Z</meta></metadata>";

fn renditionArchive(attributes: []const u8, links: []const u8, map: []const u8, metadata: []const u8) ![]u8 {
    var buffer: [2048]u8 = undefined;
    const containers = try std.fmt.bufPrint(&buffer, two_packages, .{ attributes, links });
    return zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = containers },
        .{ .name = "META-INF/metadata.xml", .data = metadata },
        .{ .name = "p.opf", .data = good_opf },
        .{ .name = "q.opf", .data = good_opf },
        .{ .name = "nav.xhtml", .data = good_nav },
        .{ .name = "m.xhtml", .data = map },
    });
}

fn renditionRules(attributes: []const u8, links: []const u8, map: []const u8, metadata: []const u8) !bool {
    const file = try renditionArchive(attributes, links, map, metadata);
    defer testing.allocator.free(file);
    var r = try validate.validate(testing.allocator, file, .{});
    defer r.deinit();
    return r.has(.multiple_renditions) or r.has(.modified_date) or r.has(.missing_resource) or r.has(.document_malformed);
}

test "multiple renditions: selection attributes, mapping document and metadata.xml" {
    const media = "rendition:media='(min-width: 1920px)' rendition:layout='reflowable' rendition:language='fr' rendition:accessMode='textual'";
    try testing.expect(!try renditionRules(media, mapping_link, mapping, shared_metadata));
    // Two rootfiles that claim nothing are held to nothing.
    try testing.expect(!try renditionRules("", "", mapping, "<metadata/>"));
    for ([_][]const u8{ "rendition:media='screen'", "rendition:layout='x'", "rendition:language=''", "rendition:accessMode='smell'" }) |attributes| {
        try testing.expect(try renditionRules(attributes, "", mapping, shared_metadata));
    }
    for ([_][]const u8{
        "<links><link href='gone.xhtml' rel='mapping' media-type='application/xhtml+xml'/></links>",
        "<links><link href='m.xhtml' rel='mapping' media-type='text/html'/></links>",
        "<links><link href='m.xhtml' rel='mapping' media-type='application/xhtml+xml'/><link href='m.xhtml' rel='mapping' media-type='application/xhtml+xml'/></links>",
    }) |links| {
        try testing.expect(try renditionRules("", links, mapping, shared_metadata));
    }
    for ([_][]const u8{
        "<html",
        "<html xmlns='http://www.w3.org/1999/xhtml'><head/><body/></html>",
        mapping_head ++ "<nav/></body></html>",
        mapping_head ++ "<nav epub:type='resource-map'><ol/></nav></body></html>",
        mapping_head ++ "<nav epub:type='resource-map'><ul><li><a href='p.opf'/></li></ul></nav></body></html>",
        mapping_head ++ "<nav epub:type='resource-map'><ul><li><a href='p.opf'>t</a></li><li/></ul></nav></body></html>",
    }) |map| {
        testing.expect(try renditionRules("", mapping_link, map, shared_metadata)) catch |err| {
            std.debug.print("accepted: {s}\n", .{map});
            return err;
        };
    }
    for ([_][]const u8{ "<other/>", "<metadata xmlns='http://www.idpf.org/2013/metadata'/>" }) |metadata| {
        try testing.expect(try renditionRules("", mapping_link, mapping, metadata));
    }
}

fn validateOnly(gpa: std.mem.Allocator, file: []const u8) !void {
    var r = try validate.validate(gpa, file, .{});
    defer r.deinit();
}

test "extension rules survive allocation failure" {
    const gpa = testing.allocator;
    const renditions = try renditionArchive("rendition:layout='reflowable'", mapping_link, mapping, shared_metadata);
    defer gpa.free(renditions);
    try testing.checkAllAllocationFailures(gpa, validateOnly, .{renditions});

    const opf = try extensionOpf(gpa, dictionary_metadata, dictionary_items ++ "<item id='y' href='y.xhtml' media-type='application/xhtml+xml' properties='index'/>", "<collection role='index'><link href='y.xhtml'/></collection>");
    defer gpa.free(opf);
    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = container },
        .{ .name = "p.opf", .data = opf },
        .{ .name = "nav.xhtml", .data = good_nav },
        .{ .name = "x.xhtml", .data = dictionary_page },
        .{ .name = "y.xhtml", .data = xhtml_open ++ "<body epub:type='index'><ul/></body></html>" },
        .{ .name = "k.xml", .data = good_map },
    });
    defer gpa.free(file);
    try testing.checkAllAllocationFailures(gpa, validateOnly, .{file});
}

test "collection links are relative to the package document's folder" {
    const opf = try extensionOpf(testing.allocator, "", "", "<collection role='preview'><collection role='manifest'><link href='nav.xhtml'/></collection><link href='nav.xhtml'/></collection>");
    defer testing.allocator.free(opf);
    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = "application/epub+zip" },
        .{ .name = "META-INF/container.xml", .data = "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles><rootfile full-path='EPUB/p.opf' media-type='application/oebps-package+xml'/></rootfiles></container>" },
        .{ .name = "EPUB/p.opf", .data = opf },
        .{ .name = "EPUB/nav.xhtml", .data = good_nav },
    });
    defer testing.allocator.free(file);
    var r = try validate.validate(testing.allocator, file, .{});
    defer r.deinit();
    for (r.findings) |f| std.debug.print("{f}\n", .{f});
    try testing.expectEqual(0, r.findings.len);
}
