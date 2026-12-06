// SPDX-License-Identifier: GPL-2.0-or-later
//! Opening an EPUB: archive, container, package document.
//!
//! `Epub` owns all three and exposes them as they are; the common publication
//! model will be built from them later, not instead of them (SPEC §4.3).

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("../../diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("../../limits.zig").Limits;
const zip = @import("../../zip.zig");
const ocf = @import("ocf.zig");
const package = @import("package.zig");
const nav = @import("nav.zig");
const encryption = @import("encryption.zig");

pub const Epub = struct {
    gpa: mem.Allocator,
    archive: zip.Archive,
    container: ocf.Container,
    /// The package document of the default rendition (the first package
    /// rootfile). Other renditions are listed in `container.rootfiles` but not
    /// read yet.
    package: package.Package,
    /// What `META-INF/encryption.xml` says; null if the file is absent.
    encryption: ?encryption.Encryption,

    /// Opens a publication held in `bytes`, which must outlive the `Epub`.
    pub fn open(gpa: mem.Allocator, bytes: []const u8, limits: Limits, diag: ?*Diagnostic) Error!Epub {
        var archive = try zip.Archive.open(gpa, bytes, limits, diag);
        errdefer archive.deinit();

        var container = try ocf.Container.open(gpa, &archive, limits, diag);
        errdefer container.deinit();

        const rootfile = container.packageRootfile() orelse {
            Diagnostic.report(diag, .epub_no_package, ocf.container_path, null);
            return error.EntryNotFound;
        };
        // `full-path` is a relative reference like any other, so it may be
        // percent-encoded; resolve it the same way as manifest hrefs.
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const path = switch (try package.resolveHref(scratch.allocator(), "", rootfile.full_path)) {
            .archive => |p| p,
            .remote, .invalid => {
                Diagnostic.report(diag, .epub_no_package, rootfile.full_path, null);
                return error.EntryNotFound;
            },
        };
        const entry = archive.find(path) orelse {
            Diagnostic.report(diag, .epub_no_package, path, null);
            return error.EntryNotFound;
        };
        const opf_bytes = try archive.read(gpa, entry, diag);
        defer gpa.free(opf_bytes);

        var pkg = try package.Package.parse(gpa, opf_bytes, path, limits, diag);
        errdefer pkg.deinit();

        // A resource's protection must be known before its bytes are handed
        // out, so an unreadable encryption.xml fails the open.
        var enc: ?encryption.Encryption = null;
        if (container.has_encryption) {
            const entry_bytes = try archive.readByName(gpa, encryption.path, diag);
            defer gpa.free(entry_bytes);
            enc = try encryption.parse(gpa, entry_bytes, limits, diag);
        }
        return .{ .gpa = gpa, .archive = archive, .container = container, .package = pkg, .encryption = enc };
    }

    pub fn deinit(e: *Epub) void {
        if (e.encryption) |*enc| enc.deinit();
        e.package.deinit();
        e.container.deinit();
        e.archive.deinit();
        e.* = undefined;
    }

    /// Reads the table of contents. EPUB 3 uses the item with the `nav`
    /// property; EPUB 2, or an EPUB 3 book without one, uses the NCX named by
    /// `spine@toc`. Null if the package names neither. A navigation resource
    /// that is named but missing or malformed is an error, not null.
    pub fn navigation(e: *Epub, gpa: mem.Allocator, diag: ?*Diagnostic) Error!?nav.Navigation {
        const pkg = &e.package;
        if (pkg.version == .epub3) {
            for (pkg.items) |*item| {
                if (!item.hasProperty("nav")) continue;
                const bytes = try e.readItem(gpa, item, diag);
                defer gpa.free(bytes);
                return try nav.parseNavDocument(gpa, bytes, item.location.archive, e.archive.limits, diag);
            }
        }
        if (pkg.spine_toc.len != 0) {
            if (pkg.findItem(pkg.spine_toc)) |item| {
                const bytes = try e.readItem(gpa, item, diag);
                defer gpa.free(bytes);
                return try nav.parseNcx(gpa, bytes, item.location.archive, e.archive.limits, diag);
            }
        }
        return null;
    }

    /// Reads a manifest item's bytes; the caller frees them with `gpa`. An item
    /// that is remote or has an unusable `href` is `error.EntryNotFound`. An
    /// item protected by anything other than font obfuscation is
    /// `error.Unsupported`: its bytes would be ciphertext, and this library
    /// does not decrypt. Obfuscated fonts are returned as stored (mangled);
    /// see `encryption.Kind`.
    pub fn readItem(e: *Epub, gpa: mem.Allocator, item: *const package.Item, diag: ?*Diagnostic) Error![]u8 {
        switch (item.location) {
            .archive => |path| {
                if (e.encryption) |enc| if (enc.kindOf(path)) |kind| if (kind == .protected) {
                    Diagnostic.report(diag, .epub_resource_protected, path, null);
                    return error.Unsupported;
                };
                return e.archive.readByName(gpa, path, diag);
            },
            .remote, .invalid => {
                Diagnostic.report(diag, .zip_entry_not_found, item.href, null);
                return error.EntryNotFound;
            },
        }
    }
};

const testing = std.testing;

const opf =
    \\<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
    \\  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x</dc:identifier><dc:title>T</dc:title></metadata>
    \\  <manifest>
    \\    <item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>
    \\    <item id="r" href="http://example.com/x" media-type="text/css"/>
    \\  </manifest>
    \\  <spine><itemref idref="c"/></spine>
    \\</package>
;
const container_xml =
    \\<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
    \\<rootfiles><rootfile full-path="OEBPS/content%2Eopf" media-type="application/oebps-package+xml"/></rootfiles></container>
;

test "open, read an item, close" {
    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = ocf.mimetype_content },
        .{ .name = "META-INF/container.xml", .data = container_xml },
        .{ .name = "OEBPS/content.opf", .data = opf },
        .{ .name = "OEBPS/c.xhtml", .data = "<html/>" },
    });
    defer testing.allocator.free(file);
    var epub = try Epub.open(testing.allocator, file, .{}, null);
    defer epub.deinit();
    try testing.expectEqualStrings("OEBPS/content.opf", epub.package.path);
    try testing.expectEqualStrings("T", epub.package.firstDc("title").?.value);
    const item = epub.package.spine[0].item.?;
    const data = try epub.readItem(testing.allocator, &epub.package.items[item], null);
    defer testing.allocator.free(data);
    try testing.expectEqualStrings("<html/>", data);
    try testing.expectError(error.EntryNotFound, epub.readItem(testing.allocator, &epub.package.items[1], null));
}

test "navigation: nav document, NCX, none" {
    const opf3 = "<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><manifest><item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/></manifest><spine/></package>";
    const opf2 = "<package xmlns='http://www.idpf.org/2007/opf' version='2.0'><manifest><item id='ncx' href='toc.ncx' media-type='application/x-dtbncx+xml'/></manifest><spine toc='ncx'/></package>";
    const opf_none = "<package xmlns='http://www.idpf.org/2007/opf' version='2.0'><manifest/><spine/></package>";
    const nav_xhtml = "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><body><nav epub:type='toc'><ol><li><a href='c.xhtml'>C</a></li></ol></nav></body></html>";
    const ncx = "<ncx xmlns='http://www.daisy.org/z3986/2005/ncx/'><navMap><navPoint><navLabel><text>C</text></navLabel><content src='c.xhtml'/></navPoint></navMap></ncx>";
    const cases = [_]struct { []const u8, ?[]const u8, ?nav.Source }{
        .{ opf3, nav_xhtml, .nav_document },
        .{ opf2, ncx, .ncx },
        .{ opf_none, null, null },
    };
    for (cases) |c| {
        const cx = "<container xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles><rootfile full-path='content.opf' media-type='application/oebps-package+xml'/></rootfiles></container>";
        const file = try zip.testArchive(&.{
            .{ .name = "mimetype", .data = ocf.mimetype_content },
            .{ .name = "META-INF/container.xml", .data = cx },
            .{ .name = "content.opf", .data = c[0] },
            .{ .name = "nav.xhtml", .data = c[1] orelse "" },
            .{ .name = "toc.ncx", .data = c[1] orelse "" },
        });
        defer testing.allocator.free(file);
        var epub = try Epub.open(testing.allocator, file, .{}, null);
        defer epub.deinit();
        if (try epub.navigation(testing.allocator, null)) |n| {
            var nn = n;
            defer nn.deinit();
            try testing.expectEqual(c[2].?, nn.source);
            try testing.expectEqualStrings("c.xhtml", nn.toc[0].path.?);
        } else try testing.expect(c[2] == null);
    }
}

test "protected resources are refused, obfuscated fonts are returned as stored" {
    const enc_xml =
        \\<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
        \\<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/><enc:CipherData><enc:CipherReference URI="OEBPS/f.otf"/></enc:CipherData></enc:EncryptedData>
        \\<enc:EncryptedData><enc:EncryptionMethod Algorithm="urn:vendor:drm"/><enc:CipherData><enc:CipherReference URI="OEBPS/c.xhtml"/></enc:CipherData></enc:EncryptedData>
        \\</encryption>
    ;
    const opf_enc = "<package xmlns='http://www.idpf.org/2007/opf' version='3.0'><manifest><item id='f' href='f.otf' media-type='font/otf'/><item id='c' href='c.xhtml' media-type='application/xhtml+xml'/></manifest><spine/></package>";
    const file = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = ocf.mimetype_content },
        .{ .name = "META-INF/container.xml", .data = container_xml },
        .{ .name = "META-INF/encryption.xml", .data = enc_xml },
        .{ .name = "OEBPS/content.opf", .data = opf_enc },
        .{ .name = "OEBPS/f.otf", .data = "mangled" },
        .{ .name = "OEBPS/c.xhtml", .data = "cipher" },
    });
    defer testing.allocator.free(file);
    var epub = try Epub.open(testing.allocator, file, .{}, null);
    defer epub.deinit();
    try testing.expect(epub.encryption.?.hasProtectedResources());
    const font = try epub.readItem(testing.allocator, &epub.package.items[0], null);
    defer testing.allocator.free(font);
    try testing.expectEqualStrings("mangled", font);
    var d: Diagnostic = .{};
    try testing.expectError(error.Unsupported, epub.readItem(testing.allocator, &epub.package.items[1], &d));
    try testing.expectEqual(diagnostics.Code.epub_resource_protected, d.code.?);
}

test "failures free everything (leak-checked) and say why" {
    var d: Diagnostic = .{};
    // Package document missing from the archive.
    const no_opf = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = ocf.mimetype_content },
        .{ .name = "META-INF/container.xml", .data = container_xml },
    });
    defer testing.allocator.free(no_opf);
    try testing.expectError(error.EntryNotFound, Epub.open(testing.allocator, no_opf, .{}, &d));
    try testing.expectEqual(diagnostics.Code.epub_no_package, d.code.?);

    // Not a ZIP at all.
    try testing.expectError(error.InvalidArchive, Epub.open(testing.allocator, "nope", .{}, &d));

    // Out of memory at every allocation point.
    const good = try zip.testArchive(&.{
        .{ .name = "mimetype", .data = ocf.mimetype_content },
        .{ .name = "META-INF/container.xml", .data = container_xml },
        .{ .name = "OEBPS/content.opf", .data = opf },
    });
    defer testing.allocator.free(good);
    var i: usize = 0;
    while (true) : (i += 1) {
        var fa = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = i });
        if (Epub.open(fa.allocator(), good, .{}, null)) |ok| {
            var e = ok;
            e.deinit();
            break;
        } else |err| try testing.expectEqual(error.OutOfMemory, err);
    }
    try testing.expect(i > 5);
}
