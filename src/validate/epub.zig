// SPDX-License-Identifier: GPL-2.0-or-later
//! EPUB rules: OCF container (EPUB 3.3 §4), package (§5), content documents
//! (§6), navigation (§7), layout (§8) and media overlays (§9). EPUB 2.0.1
//! packages get the rules the two versions share.

const std = @import("std");
const mem = std.mem;

const diagnostics = @import("../diagnostics.zig");
const Diagnostic = diagnostics.Diagnostic;
const Error = diagnostics.Error;
const Limits = @import("../limits.zig").Limits;
const xmldoc = @import("../xmldoc.zig");
const zip = @import("../zip.zig");
const fold = @import("../unicode/fold.zig");
const Epub = @import("../formats/epub/epub.zig").Epub;
const package = @import("../formats/epub/package.zig");
const content = @import("../formats/epub/content.zig");
const nav = @import("../formats/epub/nav.zig");
const rendering = @import("../formats/epub/rendering.zig");
const validate = @import("../validate.zig");
const Collector = validate.Collector;

const OOM = mem.Allocator.Error;
/// Most references and ids kept at once.
const max_kept = 500_000;
const ops_ns = "http://www.idpf.org/2007/ops";
const mathml_ns = "http://www.w3.org/1998/Math/MathML";

pub fn check(gpa: mem.Allocator, c: *Collector, bytes: []const u8, limits: Limits, diag: *Diagnostic) Error!void {
    var epub = try Epub.open(gpa, bytes, limits, diag);
    defer epub.deinit();
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    var k: Checker = .{ .gpa = gpa, .a = scratch.allocator(), .c = c, .epub = &epub, .pkg = &epub.package, .limits = limits };

    try k.container();
    try k.fileNames();
    try k.metadata();
    try k.manifest();
    try k.spine();
    try k.layoutAndPrefixes();
    try k.documents();
    try k.navigation();
    try k.reachability();
    try k.overlays();
}

const Document = struct {
    ids: std.StringHashMapUnmanaged(void) = .empty,
    references: []const content.Reference = &.{},
    scripted: bool = false,
    svg: bool = false,
    mathml: bool = false,
    has_viewport: bool = false,
};

const Checker = struct {
    gpa: mem.Allocator,
    a: mem.Allocator,
    c: *Collector,
    epub: *Epub,
    pkg: *const package.Package,
    limits: Limits,
    /// Manifest item index by archive path.
    items: std.StringHashMapUnmanaged(u32) = .empty,
    /// Media types of the manifest items that are remote, by URL.
    remote_items: std.StringHashMapUnmanaged([]const u8) = .empty,
    in_spine: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// Items some other document links to.
    linked: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// References and ids held from all documents.
    kept: usize = 0,
    /// Parsed content documents by item index.
    parsed: std.AutoHashMapUnmanaged(u32, Document) = .empty,

    fn epub3(k: *Checker) bool {
        return k.pkg.version == .epub3;
    }

    fn add(k: *Checker, rule: validate.Rule, resource: []const u8, detail: []const u8) OOM!void {
        return k.c.add(rule, resource, detail);
    }

    fn print(k: *Checker, rule: validate.Rule, resource: []const u8, comptime format: []const u8, args: anytype) OOM!void {
        return k.c.add(rule, resource, try std.fmt.allocPrint(k.a, format, args));
    }

    /// Paths are compared in one Unicode normalization form.
    fn norm(k: *Checker, path: []const u8) OOM![]const u8 {
        for (path) |ch| {
            if (ch >= 0x80) break;
        } else return path;
        // Its working memory must not stay in `k.a`.
        const form = try fold.nfdUtf8(k.gpa, path);
        defer k.gpa.free(form);
        return k.a.dupe(u8, form);
    }

    // ------------------------------------------------------- container

    fn container(k: *Checker) OOM!void {
        if (k.epub.container.mimetype != .ok) try k.print(.mimetype, "mimetype", "{t}", .{k.epub.container.mimetype});
        const archive = &k.epub.archive;
        // §4.3.3: the mimetype entry has no extra field.
        if (k.epub.container.mimetype == .ok and archive.bytes.len > 30) {
            if (mem.readInt(u16, archive.bytes[28..30], .little) != 0) try k.add(.mimetype, "mimetype", "has an extra field");
        }
    }

    /// §4.2.3.
    fn fileNames(k: *Checker) OOM!void {
        var seen: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (k.epub.archive.entries) |e| {
            const name = e.name;
            if (e.name_problem) |p| {
                try k.print(.file_name, name, "{t}", .{p});
                continue;
            }
            var parts = mem.splitScalar(u8, mem.trimEnd(u8, name, "/"), '/');
            while (parts.next()) |part| {
                if (part.len > 255) try k.add(.file_name, name, "longer than 255 bytes");
                if (part.len != 0 and part[part.len - 1] == '.') try k.add(.file_name, name, "ends with a full stop");
                var view = std.unicode.Utf8View.init(part) catch continue;
                var it = view.iterator();
                while (it.nextCodepoint()) |ch| if (forbidden(ch)) {
                    try k.print(.file_name, name, "U+{X:0>4}", .{ch});
                    break;
                };
            }
            if (e.isDirectory()) continue;
            const folded = try fold.key(k.gpa, name);
            defer k.gpa.free(folded);
            const slot = try seen.getOrPut(k.a, folded);
            if (slot.found_existing) {
                try k.add(.file_name_collision, name, slot.value_ptr.*);
            } else {
                slot.key_ptr.* = try k.a.dupe(u8, folded);
                slot.value_ptr.* = name;
            }
        }
    }

    fn forbidden(ch: u21) bool {
        return switch (ch) {
            '"', '*', ':', '<', '>', '?', '\\', '|', 0x7f => true,
            0...0x1f, 0x80...0x9f => true,
            0xE000...0xF8FF, 0xFDD0...0xFDEF, 0xFFF0...0xFFFF => true,
            // A deprecated tag; other tags are used in emoji sequences.
            0xE0001 => true,
            // Supplementary private use, and the last two of each plane.
            0xF0000...0x10FFFF => true,
            else => ch >= 0x1FFFE and ch & 0xFFFE == 0xFFFE,
        };
    }

    // -------------------------------------------------------- metadata

    fn metadata(k: *Checker) OOM!void {
        const pkg = k.pkg;
        const path = pkg.path;
        for ([_][]const u8{ "identifier", "title", "language" }) |term| {
            var found = false;
            for (pkg.dc) |e| if (mem.eql(u8, e.term, term)) {
                found = true;
                if (e.value.len == 0) try k.print(.required_metadata, path, "empty dc:{s}", .{e.term});
            };
            if (!found) try k.print(.required_metadata, path, "no dc:{s}", .{term});
        }
        if (pkg.uniqueIdentifier() == null) try k.add(.unique_identifier, path, pkg.unique_identifier);
        if (k.epub3()) {
            var n: usize = 0;
            var modified = pkg.statements("http://purl.org/dc/terms/", "modified");
            while (modified.next()) |value| {
                n += 1;
                if (!isDateTime(value)) try k.add(.modified_date, path, value);
            }
            if (n != 1) try k.print(.modified_date, path, "{d} dcterms:modified", .{n});
        }

        var ids: std.StringHashMapUnmanaged(void) = .empty;
        for (pkg.dc) |e| try k.unique(&ids, e.id, path);
        for (pkg.metas) |e| try k.unique(&ids, e.id, path);
        for (pkg.links) |e| try k.unique(&ids, e.id, path);
        for (pkg.items) |e| try k.unique(&ids, e.id, path);
        for (pkg.spine) |e| try k.unique(&ids, e.id, path);

        for (pkg.metas) |m| {
            if (m.property.len != 0 and m.value.len == 0) try k.add(.property_value, path, "meta property without a value");
            if (m.refines.len > 1 and m.refines[0] == '#' and !ids.contains(m.refines[1..])) try k.add(.missing_fragment, path, m.refines);
        }
    }

    fn unique(k: *Checker, ids: *std.StringHashMapUnmanaged(void), id: []const u8, path: []const u8) OOM!void {
        if (id.len == 0) return;
        if ((try ids.getOrPut(k.a, id)).found_existing) try k.add(.duplicate_id, path, id);
    }

    fn isDateTime(value: []const u8) bool {
        const shape = "0000-00-00T00:00:00Z";
        if (value.len != shape.len) return false;
        for (value, shape) |v, s| {
            if (s == '0') {
                if (!std.ascii.isDigit(v)) return false;
            } else if (v != s) return false;
        }
        return true;
    }

    // -------------------------------------------------------- manifest

    fn manifest(k: *Checker) OOM!void {
        const pkg = k.pkg;
        const path = pkg.path;
        var covers: usize = 0;
        var navs: usize = 0;
        for (pkg.items, 0..) |*item, i| {
            if (item.id.len == 0 or item.href.len == 0 or item.media_type.len == 0) try k.add(.manifest_item, path, item.href);
            if (mem.indexOfScalar(u8, item.href, '#') != null) try k.add(.manifest_item, path, item.href);
            switch (item.location) {
                .archive => |p| {
                    const slot = try k.items.getOrPut(k.a, try k.norm(p));
                    if (slot.found_existing) try k.add(.duplicate_href, path, item.href) else slot.value_ptr.* = @intCast(i);
                    if (mem.eql(u8, p, pkg.path)) try k.add(.manifest_item, path, "lists the package document itself");
                    if (mem.startsWith(u8, p, "META-INF/")) try k.add(.manifest_item, path, "lists a file of META-INF");
                    if (try k.epub.archive.findNormalized(p) == null) try k.add(.missing_resource, path, p);
                },
                .remote => {
                    if (std.ascii.startsWithIgnoreCase(item.href, "data:") or std.ascii.startsWithIgnoreCase(item.href, "file:")) {
                        try k.add(.bad_url, path, item.href[0..5]);
                    } else {
                        // Whether it may be remote depends on how it is used.
                        const slot = try k.remote_items.getOrPut(k.a, withoutFragment(item.href));
                        if (slot.found_existing) try k.add(.duplicate_href, path, item.href) else slot.value_ptr.* = item.media_type;
                    }
                },
                .invalid => try k.add(.bad_url, path, item.href),
            }
            if (item.fallback.len != 0) try k.fallbackChain(item);
            var words = mem.tokenizeAny(u8, item.properties, " \t\r\n");
            while (words.next()) |word| {
                if (mem.indexOfScalar(u8, word, ':') != null) continue;
                for ([_][]const u8{ "cover-image", "mathml", "nav", "remote-resources", "scripted", "svg", "switch", "data-nav", "dictionary", "glossary", "index", "search-key-map" }) |known| {
                    if (mem.eql(u8, word, known)) break;
                } else try k.add(.property_value, path, word);
            }
            if (item.hasProperty("cover-image")) {
                covers += 1;
                if (!mem.startsWith(u8, item.media_type, "image/")) try k.add(.cover_image, path, item.href);
            }
            if (item.hasProperty("nav")) {
                navs += 1;
                if (!mem.eql(u8, item.media_type, "application/xhtml+xml")) try k.add(.navigation_document, path, "is not XHTML");
            }
            if (item.media_overlay.len != 0) {
                const o = pkg.findItem(item.media_overlay);
                if (o == null or !mem.eql(u8, o.?.media_type, "application/smil+xml")) try k.add(.media_overlay, path, item.media_overlay);
            }
        }
        if (covers > 1) try k.add(.cover_image, path, "more than one");
        if (k.epub3() and navs != 1) try k.print(.navigation_document, path, "{d} items have the nav property", .{navs});

        // Files the manifest does not mention.
        var packages: std.StringHashMapUnmanaged(void) = .empty;
        for (k.epub.container.rootfiles) |r| try packages.put(k.a, r.full_path, {});
        for (k.epub.archive.entries) |e| {
            if (e.isDirectory() or mem.startsWith(u8, e.name, "META-INF/") or mem.eql(u8, e.name, "mimetype")) continue;
            if (k.items.contains(try k.norm(e.name))) continue;
            const is_package = packages.contains(e.name);
            // Other renditions have manifests of their own.
            if (!is_package and k.epub.container.rootfiles.len == 1) try k.add(.unlisted_file, e.name, "");
        }
    }

    fn fallbackChain(k: *Checker, item: *const package.Item) OOM!void {
        var current = item;
        for (0..package.max_fallback_chain) |_| {
            if (current.fallback.len == 0) return;
            current = k.pkg.findItem(current.fallback) orelse return k.add(.fallback, k.pkg.path, current.fallback);
            if (current == item) break;
        }
        try k.add(.fallback, k.pkg.path, item.id);
    }

    fn spine(k: *Checker) OOM!void {
        const pkg = k.pkg;
        const path = pkg.path;
        if (pkg.spine.len == 0) try k.add(.spine, path, "is empty");
        var linear = false;
        for (pkg.spine) |ref| {
            linear = linear or ref.linear;
            const i = ref.item orelse {
                try k.print(.spine, path, "no item has the id '{s}'", .{ref.idref});
                continue;
            };
            if ((try k.in_spine.getOrPut(k.a, i)).found_existing) try k.print(.spine, path, "'{s}' appears twice", .{ref.idref});
            const item = &pkg.items[i];
            if (item.location == .remote) try k.add(.remote_resource, path, item.href);
            // EPUB 2 also counts DTBook as a content document.
            if (!package.isContentDocument(item.media_type) and pkg.contentDocument(item) == null and
                !(!k.epub3() and mem.eql(u8, item.media_type, "application/x-dtbook+xml")))
                try k.print(.spine, path, "'{s}' is not a content document and has no fallback to one", .{ref.idref});
        }
        if (pkg.spine.len != 0 and !linear) try k.add(.spine, path, "no linear item");

        if (!k.epub3()) {
            var packages: usize = 0;
            for (k.epub.container.rootfiles) |r| packages += @intFromBool(mem.eql(u8, r.media_type, "application/oebps-package+xml"));
            if (packages > 1) try k.add(.property_value, "META-INF/container.xml", "EPUB 2 has one package document");
        }
        const base = path[0 .. mem.lastIndexOfScalar(u8, path, '/') orelse 0];
        for (pkg.guide) |ref| {
            switch (try package.resolveHref(k.a, base, ref.href)) {
                .archive => |t| {
                    const i = k.items.get(try k.norm(t)) orelse {
                        try k.add(.undeclared_resource, path, ref.href);
                        continue;
                    };
                    if (!package.isContentDocument(pkg.items[i].media_type)) try k.add(.hyperlink_target, path, ref.href);
                },
                .remote, .invalid => try k.add(.bad_url, path, ref.href),
            }
        }

        if (pkg.spine_toc.len != 0) {
            const ncx = pkg.findItem(pkg.spine_toc);
            if (ncx == null or !mem.eql(u8, ncx.?.media_type, "application/x-dtbncx+xml")) try k.add(.ncx, path, "spine toc does not name an NCX item");
        } else if (!k.epub3()) try k.add(.ncx, path, "EPUB 2 requires spine toc");
    }

    fn layoutAndPrefixes(k: *Checker) OOM!void {
        const pkg = k.pkg;
        const path = pkg.path;
        const rendition = "http://www.idpf.org/vocab/rendition/#";
        const allowed = [_]struct { []const u8, []const []const u8 }{
            .{ "layout", &.{ "reflowable", "pre-paginated", "roll" } },
            .{ "orientation", &.{ "auto", "landscape", "portrait" } },
            .{ "spread", &.{ "auto", "none", "landscape", "portrait", "both" } },
            .{ "flow", &.{ "auto", "paginated", "scrolled-continuous", "scrolled-doc" } },
        };
        for (allowed) |property| {
            var it = pkg.statements(rendition, property[0]);
            var n: usize = 0;
            while (it.next()) |value| {
                n += 1;
                for (property[1]) |v| {
                    if (mem.eql(u8, v, value)) break;
                } else try k.add(.property_value, path, value);
            }
            if (n > 1) try k.add(.rendition, path, property[0]);
        }
        for (pkg.spine) |ref| {
            var counts: [4]u8 = @splat(0);
            var tokens = mem.tokenizeAny(u8, ref.properties, " \t\r\n");
            while (tokens.next()) |token| {
                try k.prefix(token);
                const name = pkg.referenceIn(token, rendition) orelse token;
                for ([_][]const u8{ "layout-", "orientation-", "spread-", "page-spread-" }, &counts) |p, *n| {
                    if (mem.startsWith(u8, name, p)) n.* +|= 1;
                }
            }
            // The prefixed and bare page-spread properties may both be given.
            for (counts[0..3]) |n| if (n > 1) try k.add(.rendition, path, ref.idref);
        }
        for (pkg.metas) |m| if (m.property.len != 0) try k.prefix(m.property);
        for (pkg.items) |item| {
            var tokens = mem.tokenizeAny(u8, item.properties, " \t\r\n");
            while (tokens.next()) |token| try k.prefix(token);
        }
    }

    fn prefix(k: *Checker, property: []const u8) OOM!void {
        const colon = mem.indexOfScalar(u8, property, ':') orelse return;
        if (k.pkg.vocabulary(property[0..colon]) == null) try k.add(.unknown_prefix, k.pkg.path, property);
    }

    // ------------------------------------------------------- documents

    /// Whether this is the item that stands for its file. A manifest may name
    /// one file any number of times; it is checked once.
    fn isFirst(k: *Checker, item: *const package.Item, i: usize) OOM!bool {
        if (item.location != .archive) return false;
        return k.items.get(try k.norm(item.location.archive)) == @as(u32, @intCast(i));
    }

    fn read(k: *Checker, item: *const package.Item) Error!?[]u8 {
        if (item.location != .archive or try k.epub.archive.findNormalized(item.location.archive) == null) return null;
        var diag: Diagnostic = .{};
        return k.epub.readItem(k.gpa, item, &diag) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            // Protected resources are not a fault of the publication.
            error.Unsupported => null,
            else => {
                try k.c.diagnostic(.unreadable, diag);
                return null;
            },
        };
    }

    fn documents(k: *Checker) Error!void {
        // Parse everything first: links need the ids of their targets.
        for (k.pkg.items, 0..) |*item, i| {
            if (!package.isContentDocument(item.media_type) or !try k.isFirst(item, i)) continue;
            if (k.kept >= max_kept) {
                k.c.truncated = true;
                break;
            }
            const bytes = try k.read(item) orelse continue;
            defer k.gpa.free(bytes);
            var diag: Diagnostic = .{};
            var parsed = content.parse(k.gpa, bytes, item.location.archive, k.limits, &diag) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    try k.c.diagnostic(.document_malformed, diag);
                    continue;
                },
            };
            defer parsed.deinit();
            var d: Document = .{ .has_viewport = parsed.viewport != null };
            try k.scan(&d, parsed.document.root, item.location.archive);
            d.references = try k.copy(parsed.references);
            k.kept += d.references.len + d.ids.count();
            try k.parsed.put(k.a, @intCast(i), d);
        }

        for (k.pkg.items, 0..) |*item, i| {
            if (k.parsed.get(@intCast(i))) |d| {
                var remote = false;
                for (d.references) |ref| {
                    try k.reference(item.location.archive, ref);
                    if (ref.location == .remote and ref.kind != .link and k.remote_items.contains(withoutFragment(ref.href))) remote = true;
                }
                if (k.epub3()) try k.properties(item, d, remote);
            }
            if (mem.eql(u8, item.media_type, "text/css") and try k.isFirst(item, i)) {
                const bytes = try k.read(item) orelse continue;
                defer k.gpa.free(bytes);
                var diag: Diagnostic = .{};
                var sheet = content.parseStylesheet(k.gpa, bytes, item.location.archive, k.limits, &diag) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {
                        try k.c.diagnostic(.document_malformed, diag);
                        continue;
                    },
                };
                defer sheet.deinit();
                var remote = false;
                for (sheet.references) |ref| {
                    try k.reference(item.location.archive, ref);
                    if (ref.location == .remote and k.remote_items.contains(withoutFragment(ref.href))) remote = true;
                }
                if (k.epub3() and remote and !item.hasProperty("remote-resources"))
                    try k.add(.property_undeclared, item.location.archive, "remote-resources");
            }
            if (rasterSignature(item.media_type) != null and try k.isFirst(item, i)) {
                const bytes = try k.read(item) orelse continue;
                defer k.gpa.free(bytes);
                if (!mem.startsWith(u8, bytes, rasterSignature(item.media_type).?))
                    try k.add(.property_value, item.location.archive, "content is not of the declared type");
            }
        }

        // Fixed-layout pages say how big they are (§8.2.2.6).
        const global = rendering.global(k.pkg);
        for (k.pkg.spine) |*ref| {
            const i = ref.item orelse continue;
            const d = k.parsed.get(i) orelse continue;
            if (k.epub3() and rendering.override(global, k.pkg, ref).layout == .pre_paginated and !d.has_viewport)
                try k.add(.viewport, k.pkg.items[i].location.archive, "");
        }
    }

    fn copy(k: *Checker, references: []const content.Reference) OOM![]const content.Reference {
        const out = try k.a.alloc(content.Reference, references.len);
        for (references, out) |r, *o| o.* = .{
            .kind = r.kind,
            .href = try k.a.dupe(u8, r.href),
            .location = switch (r.location) {
                .archive => |p| .{ .archive = try k.a.dupe(u8, p) },
                else => r.location,
            },
            .fragment = try k.a.dupe(u8, r.fragment),
        };
        return out;
    }

    /// Ids and the features a document uses. The depth is bounded by
    /// `Limits.max_xml_depth`.
    fn scan(k: *Checker, d: *Document, el: *const xmldoc.Element, path: []const u8) OOM!void {
        if (el.attr("id") orelse el.attrNs(xmldoc.xml_namespace, "id")) |raw| {
            const id = mem.trim(u8, raw, " \t\r\n");
            const slot = try d.ids.getOrPut(k.a, id);
            if (slot.found_existing) {
                try k.add(.duplicate_id, path, id);
            } else slot.key_ptr.* = try k.a.dupe(u8, id);
        }
        const name = el.name.local;
        const html = mem.eql(u8, el.name.uri, content.xhtml_ns);
        const svg = mem.eql(u8, el.name.uri, content.svg_ns);
        if (mem.eql(u8, el.name.uri, mathml_ns) and mem.eql(u8, name, "math")) d.mathml = true;
        if (svg and mem.eql(u8, name, "svg")) d.svg = true;
        if ((html or svg) and mem.eql(u8, name, "script") and isJavaScript(el.attr("type") orelse "")) d.scripted = true;
        if (html and mem.eql(u8, name, "form")) d.scripted = true;
        for (el.attributes) |attr| {
            // Event handler attributes.
            if (attr.name.uri.len == 0 and attr.name.local.len > 2 and mem.startsWith(u8, attr.name.local, "on")) d.scripted = true;
        }
        var it = el.elements();
        while (it.next()) |child| try k.scan(d, child, path);
    }

    fn isJavaScript(media_type: []const u8) bool {
        if (media_type.len == 0 or std.ascii.eqlIgnoreCase(media_type, "module")) return true;
        return std.ascii.findIgnoreCase(media_type, "javascript") != null or std.ascii.findIgnoreCase(media_type, "ecmascript") != null;
    }

    fn properties(k: *Checker, item: *const package.Item, d: Document, remote: bool) OOM!void {
        const svg_document = mem.eql(u8, item.media_type, "image/svg+xml");
        const used = [_]struct { []const u8, bool, bool }{
            .{ "scripted", d.scripted, true },
            .{ "svg", d.svg and !svg_document, !svg_document },
            .{ "mathml", d.mathml, true },
            .{ "remote-resources", remote, true },
        };
        for (used) |u| {
            const name, const uses, const applies = u;
            if (uses and !item.hasProperty(name)) try k.add(.property_undeclared, item.location.archive, name);
            // Scripts may fetch remote resources unseen.
            if (!uses and applies and item.hasProperty(name) and !(mem.eql(u8, name, "remote-resources") and d.scripted))
                try k.add(.property_unused, item.location.archive, name);
        }
    }

    fn reference(k: *Checker, from: []const u8, ref: content.Reference) OOM!void {
        switch (ref.location) {
            .remote => {
                if (std.ascii.startsWithIgnoreCase(ref.href, "file:")) return k.add(.bad_url, from, "file: URL");
                if (std.ascii.startsWithIgnoreCase(ref.href, "data:")) {
                    if (ref.kind == .link) try k.add(.bad_url, from, "data: URL as a link");
                    return;
                }
                if (ref.kind == .link or ref.kind == .metadata) return;
                // Audio, video and fonts may be remote; they are still listed.
                const media_type = k.remote_items.get(withoutFragment(ref.href));
                const allowed = switch (ref.kind) {
                    .media => true,
                    // A font, which may even be SVG, but not a picture.
                    .css_url => media_type == null or !isRasterImage(media_type.?),
                    .other => media_type != null and (mem.startsWith(u8, media_type.?, "audio/") or mem.startsWith(u8, media_type.?, "video/")),
                    .link, .image, .stylesheet, .script => false,
                    .metadata => true,
                };
                if (!allowed) return k.add(.remote_resource, from, ref.href);
                if (media_type == null) try k.add(.undeclared_resource, from, ref.href);
            },
            .invalid => try k.add(.bad_url, from, ref.href),
            .archive => |target| {
                if (ref.href.len == 0) return;
                if (mem.indexOfScalar(u8, ref.href, '?') != null) try k.add(.bad_url, from, "query in a relative URL");
                if (try k.epub.archive.findNormalized(target) == null) return k.add(.missing_resource, from, ref.href);
                const i = k.items.get(try k.norm(target)) orelse {
                    if (!mem.eql(u8, target, k.pkg.path)) try k.add(.undeclared_resource, from, ref.href);
                    return;
                };
                if (ref.kind != .link) {
                    // Style sheets use `url(#...)` loosely; not checked.
                    if (ref.kind == .css_url) return;
                    return k.fragment(from, i, ref);
                }
                const item = &k.pkg.items[i];
                const dtbook = !k.epub3() and mem.eql(u8, item.media_type, "application/x-dtbook+xml");
                if (!dtbook and !package.isContentDocument(item.media_type) and k.pkg.contentDocument(item) == null) {
                    return k.add(.hyperlink_target, from, ref.href);
                }
                if (!k.in_spine.contains(i)) try k.add(.hyperlink_target, from, ref.href);
                if (!mem.eql(u8, from, item.location.archive)) try k.linked.put(k.a, i, {});
                try k.fragment(from, i, ref);
            },
        }
    }

    fn fragment(k: *Checker, from: []const u8, item: u32, ref: content.Reference) OOM!void {
        const d = k.parsed.get(item) orelse return;
        if (ref.fragment.len == 0) return;
        // Not element ids: CFI, media fragments and SVG views.
        for ([_][]const u8{ "epubcfi(", "svgView(", "t=", "xywh=", "xyn=", "xpointer(" }) |p| {
            if (mem.startsWith(u8, ref.fragment, p)) return;
        }
        const decoded = std.Uri.percentDecodeInPlace(try k.a.dupe(u8, ref.fragment));
        if (!d.ids.contains(decoded)) try k.add(.missing_fragment, from, ref.href);
    }

    /// A page outside the linear order must be reachable by a link.
    fn reachability(k: *Checker) OOM!void {
        var scripted = false;
        var values = k.parsed.valueIterator();
        while (values.next()) |d| scripted = scripted or d.scripted;
        for (k.pkg.spine) |ref| {
            const i = ref.item orelse continue;
            // Reading systems give access to the navigation document themselves.
            if (!ref.linear and k.epub3() and !scripted and !k.linked.contains(i) and !k.pkg.items[i].hasProperty("nav"))
                try k.add(.spine, k.pkg.path, "a non-linear item is not linked from anywhere");
        }
    }

    // ------------------------------------------------------ navigation

    fn navigation(k: *Checker) Error!void {
        var diag: Diagnostic = .{};
        var found: ?nav.Navigation = k.epub.navigation(k.gpa, &diag) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => blk: {
                try k.c.diagnostic(if (k.epub3()) .navigation_document else .ncx, diag);
                break :blk null;
            },
        };
        if (found) |*n| {
            defer n.deinit();
            const rule: validate.Rule = if (n.source == .ncx) .ncx else .navigation_document;
            if (n.toc.len == 0) try k.add(rule, k.pkg.path, "no table of contents");
            try k.labels(rule, n.toc);
        }
        try k.ncxDocument();
    }

    /// The NCX, also when a navigation document takes its place for reading.
    fn ncxDocument(k: *Checker) Error!void {
        const item = k.pkg.findItem(k.pkg.spine_toc) orelse return;
        const bytes = try k.read(item) orelse return;
        defer k.gpa.free(bytes);
        const path = item.location.archive;
        var diag: Diagnostic = .{};
        var doc = xmldoc.parse(k.gpa, bytes, path, k.limits, &diag) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return k.c.diagnostic(.ncx, diag),
        };
        defer doc.deinit();
        var ids: std.StringHashMapUnmanaged(void) = .empty;
        const uid = k.pkg.uniqueIdentifier();
        try k.ncxElement(&ids, doc.root, path, if (uid) |u| u.value else null);
    }

    fn ncxElement(k: *Checker, ids: *std.StringHashMapUnmanaged(void), el: *const xmldoc.Element, path: []const u8, uid: ?[]const u8) OOM!void {
        if (k.c.truncated) return;
        if (el.attr("id")) |id| {
            if (id.len == 0 or std.ascii.isDigit(id[0]) or mem.indexOfScalar(u8, id, ' ') != null or mem.indexOfScalar(u8, id, ':') != null)
                try k.add(.ncx, path, "id is not a valid XML name");
            try k.unique(ids, try k.a.dupe(u8, id), path);
        }
        const name = el.name.local;
        if (mem.eql(u8, name, "meta") and mem.eql(u8, el.attr("name") orelse "", "dtb:uid")) {
            if (uid) |value| {
                if (!mem.eql(u8, mem.trim(u8, el.attr("content") orelse "", " \t\r\n"), value)) try k.add(.ncx, path, "dtb:uid differs from the package identifier");
            }
        }
        if (mem.eql(u8, name, "pageTarget")) {
            const kind = el.attr("type") orelse "";
            if (kind.len != 0 and !mem.eql(u8, kind, "front") and !mem.eql(u8, kind, "normal") and !mem.eql(u8, kind, "special"))
                try k.add(.ncx, path, "pageTarget type");
        }
        if (mem.eql(u8, name, "content")) {
            const src = try k.a.dupe(u8, el.attr("src") orelse "");
            const base = path[0 .. mem.lastIndexOfScalar(u8, path, '/') orelse 0];
            const hash = mem.indexOfScalar(u8, src, '#');
            switch (try package.resolveHref(k.a, base, src)) {
                .archive => |t| try k.reference(path, .{ .kind = .link, .href = src, .location = .{ .archive = t }, .fragment = if (hash) |h| src[h + 1 ..] else "" }),
                .remote, .invalid => try k.add(.ncx, path, src),
            }
        }
        var it = el.elements();
        while (it.next()) |child| try k.ncxElement(ids, child, path, uid);
    }

    fn labels(k: *Checker, rule: validate.Rule, nodes: []const nav.Node) OOM!void {
        for (nodes) |n| {
            if (rule == .navigation_document and n.label.len == 0) try k.add(rule, k.pkg.path, "entry without text");
            if (rule == .navigation_document and n.path == null and n.href.len != 0) try k.add(rule, k.pkg.path, "contents entry leaves the publication");
            try k.labels(rule, n.children);
        }
    }

    // -------------------------------------------------------- overlays

    fn overlays(k: *Checker) Error!void {
        const media = "http://www.idpf.org/epub/vocab/overlays/#";
        var any = false;
        for (k.pkg.items, 0..) |*item, index| {
            if (!mem.eql(u8, item.media_type, "application/smil+xml") or !try k.isFirst(item, index)) continue;
            any = true;
            const bytes = try k.read(item) orelse continue;
            defer k.gpa.free(bytes);
            const path = item.location.archive;
            var diag: Diagnostic = .{};
            var timing = @import("../smil.zig").parse(k.gpa, bytes, path, k.limits, &diag) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    try k.c.diagnostic(.media_overlay, diag);
                    continue;
                },
            };
            defer timing.deinit();
            const base = path[0 .. mem.lastIndexOfScalar(u8, path, '/') orelse 0];
            var remote_audio = false;
            for (timing.containers) |container_| {
                if (container_.textref.len != 0) try k.overlayText(k.a, base, path, container_.textref);
            }
            var scratch = std.heap.ArenaAllocator.init(k.gpa);
            defer scratch.deinit();
            for (timing.pars) |par| {
                if (k.c.truncated) break;
                _ = scratch.reset(.retain_capacity);
                if (par.text_src.len == 0) {
                    try k.add(.media_overlay, path, "par without text");
                } else {
                    const src = par.text_src;
                    try k.overlayText(scratch.allocator(), base, path, src);
                    // §9.3.5.1: the document names this overlay.
                    switch (try package.resolveHref(scratch.allocator(), base, src)) {
                        .archive => |t| if (k.items.get(try fold.nfdUtf8(scratch.allocator(), t))) |i| {
                            if (!mem.eql(u8, k.pkg.items[i].media_overlay, item.id)) try k.add(.media_overlay, k.pkg.path, "a document does not name the overlay that reads it");
                        },
                        .remote, .invalid => {},
                    }
                }
                for (par.clips) |clip| {
                    if (clip.begin_us != null and clip.end_us != null and clip.end_us.? <= clip.begin_us.?)
                        try k.add(.media_overlay, path, "clip ends before it begins");
                    switch (try package.resolveHref(scratch.allocator(), base, clip.src)) {
                        .archive => |t| if (try k.epub.archive.findNormalized(t) == null) try k.add(.missing_resource, path, clip.src),
                        .remote => {
                            remote_audio = true;
                            if (!k.remote_items.contains(withoutFragment(clip.src))) try k.add(.undeclared_resource, path, clip.src);
                        },
                        .invalid => try k.add(.bad_url, path, clip.src),
                    }
                }
            }
            if (remote_audio and !item.hasProperty("remote-resources")) try k.add(.property_undeclared, path, "remote-resources");
            if (k.pkg.refinement(item.id, "media:duration") == null) try k.print(.media_overlay, k.pkg.path, "no media:duration for '{s}'", .{item.id});
        }
        if (any) {
            var total = k.pkg.statements(media, "duration");
            if (total.next() == null) try k.add(.media_overlay, k.pkg.path, "no total media:duration");
        }
    }

    fn overlayText(k: *Checker, a: mem.Allocator, base: []const u8, from: []const u8, src: []const u8) OOM!void {
        const hash = mem.indexOfScalar(u8, src, '#');
        switch (try package.resolveHref(a, base, src)) {
            .archive => |t| {
                const i = k.items.get(try fold.nfdUtf8(a, t)) orelse return k.add(.missing_resource, from, src);
                try k.fragment(from, i, .{ .kind = .link, .href = src, .location = .{ .archive = t }, .fragment = if (hash) |h| src[h + 1 ..] else "" });
            },
            .remote, .invalid => try k.add(.bad_url, from, src),
        }
    }
};

fn rasterSignature(media_type: []const u8) ?[]const u8 {
    if (mem.eql(u8, media_type, "image/png")) return "\x89PNG";
    if (mem.eql(u8, media_type, "image/jpeg")) return "\xff\xd8\xff";
    if (mem.eql(u8, media_type, "image/gif")) return "GIF8";
    return null;
}

fn isRasterImage(media_type: []const u8) bool {
    return mem.startsWith(u8, media_type, "image/") and !mem.eql(u8, media_type, "image/svg+xml");
}

fn withoutFragment(url: []const u8) []const u8 {
    return url[0 .. mem.indexOfScalar(u8, url, '#') orelse url.len];
}
