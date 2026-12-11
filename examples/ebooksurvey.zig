// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Says what happened when a publication was opened, as words on one line:
//!     zig build && zig-out/bin/ebooksurvey FILE
//! `tests/survey.sh` runs it over a directory and adds up the words. It prints
//! no title, text or name from the file, so it is safe to run on a private
//! library and to paste the totals. Every word is a fixed one of this program,
//! an error name, a code, a number or a value picked from a short list of known
//! ones (`oneOf`); nothing taken from the book is printed, so no control bytes
//! can reach the terminal.

const std = @import("std");
const ebook = @import("ebook");
const xml = @import("xml");

/// `value` as written in `known` if it is there (ignoring case), else "other".
/// What a book says is never printed, only which of these it said.
fn oneOf(value: []const u8, known: []const []const u8) []const u8 {
    for (known) |k| if (std.ascii.eqlIgnoreCase(value, k)) return k;
    return "other";
}

const known_encodings = [_][]const u8{
    "utf-8",       "utf-16",       "utf-16le",     "utf-16be",     "us-ascii", "ascii",     "iso-8859-1", "iso-8859-2",
    "iso-8859-15", "windows-1250", "windows-1251", "windows-1252", "latin1",   "shift_jis", "euc-jp",     "gb2312",
    "gbk",         "big5",         "euc-kr",       "koi8-r",
};

const known_multimedia = [_][]const u8{ "audioOnly", "audioNcc", "audioPartText", "audioFullText", "textPartAudio", "textNcc" };

/// The common model, whatever the format.
fn surveyPublication(gpa: std.mem.Allocator, bytes: []const u8, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var diag: ebook.Diagnostic = .{};
    var p = ebook.Publication.open(gpa, bytes, limits, &diag) catch |err| {
        return w.print("pub:{t} ", .{err});
    };
    defer p.deinit();
    try w.writeAll("pub:opens ");
    if (p.problem) |d| try w.print("pub:problem:{s} ", .{if (d.code) |c| c.id() else "none"});
    if (p.metadata.titles.len == 0) try w.writeAll("pub:no-title ");
    if (p.metadata.contributors.len == 0) try w.writeAll("pub:no-contributor ");
    if (p.sections.len == 0) try w.writeAll("pub:no-sections ");
    for (p.sections) |s| if (s.document == null and s.overlay == null) {
        try w.writeAll("pub:empty-section ");
        break;
    };
    try w.writeAll(if (p.toc.len == 0) "pub:no-toc " else "pub:toc ");
    if (p.page_list.len != 0) try w.writeAll("pub:page-list ");
    if (p.landmarks.len != 0) try w.writeAll("pub:landmarks ");
    if (hasDeadEnd(p.toc)) try w.writeAll("pub:toc-entry-without-target ");

    try surveyOverlays(gpa, &p, limits, w);
    try surveyTimeline(gpa, &p, w);

    if (p.format == .mobi or p.format == .azw3) try surveyKindle(gpa, &p, limits, w);
}

/// Parses every SMIL file of the reading order and checks that the audio and
/// text it names are in the publication. DAISY 3 text is parsed too.
fn surveyOverlays(gpa: std.mem.Allocator, p: *ebook.Publication, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var paths: std.StringHashMapUnmanaged(void) = .empty;
    for (p.resources) |r| {
        const lower = try std.ascii.allocLowerString(arena.allocator(), r.path);
        try paths.put(arena.allocator(), lower, {});
    }
    var parsed = false;
    var failed = false;
    var missing = false;
    var clips = false;
    for (p.sections) |s| {
        const index = s.overlay orelse continue;
        const bytes = p.read(gpa, index, null) catch {
            failed = true;
            continue;
        };
        defer gpa.free(bytes);
        const path = p.resources[index].path;
        var timing = ebook.smil.parse(gpa, bytes, path, limits, null) catch {
            failed = true;
            continue;
        };
        defer timing.deinit();
        parsed = true;
        const base = path[0 .. std.mem.lastIndexOfScalar(u8, path, '/') orelse 0];
        for (timing.pars) |par| for (par.clips) |clip| {
            clips = true;
            const at = try ebook.epub.package.resolveHref(arena.allocator(), base, clip.src);
            if (at != .archive) continue;
            const lower = try std.ascii.allocLowerString(arena.allocator(), at.archive);
            if (!paths.contains(lower)) missing = true;
        };
    }
    if (parsed) try w.writeAll("overlay:parsed ");
    if (clips) try w.writeAll("overlay:has-audio ");
    if (failed) try w.writeAll("overlay:some-failed ");
    if (missing) try w.writeAll("overlay:audio-missing ");
    if (p.format == .daisy_3) {
        for (p.sections) |s| {
            const index = s.document orelse continue;
            const bytes = try p.read(gpa, index, null);
            defer gpa.free(bytes);
            var doc = ebook.epub.content.parse(gpa, bytes, p.resources[index].path, limits, null) catch return w.writeAll("dtbook:failed ");
            doc.deinit();
            return w.writeAll("dtbook:parsed ");
        }
    }
}

/// Builds the playback timeline and compares it with what the book declares.
fn surveyTimeline(gpa: std.mem.Allocator, p: *ebook.Publication, w: *std.Io.Writer) !void {
    var t = ebook.playback.Timeline.build(gpa, p, null) catch |err| return w.print("timeline:{t} ", .{err});
    defer t.deinit();
    if (t.segments.len == 0) return;
    try w.writeAll("timeline:built ");
    if (!t.complete) try w.writeAll("timeline:some-lengths-unknown ");
    for (t.segments) |s| if (s.text == null) {
        try w.writeAll("timeline:some-segments-without-text ");
        break;
    };
    for (p.toc) |entry| {
        const target = entry.target orelse continue;
        // Only chapters that have audio can be found.
        if (target.section == null or p.sections[target.section.?].overlay == null) continue;
        if (t.segmentFor(target) == null) {
            try w.writeAll("timeline:toc-entry-not-found ");
            break;
        }
    }
    const declared = p.metadata.duration_us orelse return;
    const off = @max(declared, t.duration_us) - @min(declared, t.duration_us);
    // Books round their totals; allow 1% or 2 seconds.
    try w.writeAll(if (off <= @max(2_000_000, declared / 100)) "duration:matches " else "duration:differs ");
}

/// For MOBI and AZW3: every document parses, every internal reference and
/// navigation target exists, and fonts decode.
fn surveyKindle(gpa: std.mem.Allocator, p: *ebook.Publication, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var paths: std.StringHashMapUnmanaged(u32) = .empty;
    for (p.resources, 0..) |r, i| try paths.put(a, r.path, @intCast(i));

    const documents = try a.alloc(?[]const u8, p.resources.len);
    @memset(documents, null);
    var bad_xml = false;
    var bad_reference = false;
    var kindle_left = false;
    for (p.resources, 0..) |r, i| {
        const is_document = std.mem.eql(u8, r.media_type, "application/xhtml+xml");
        const is_font = std.mem.eql(u8, r.media_type, "font/sfnt");
        const is_css = std.mem.eql(u8, r.media_type, "text/css");
        if (!is_document and !is_font and !is_css) continue;
        const bytes = p.read(a, @intCast(i), null) catch {
            try w.writeAll(if (is_font) "kindle:font-failed " else "kindle:unreadable ");
            continue;
        };
        if (is_font) {
            const known = std.mem.startsWith(u8, bytes, "OTTO") or std.mem.startsWith(u8, bytes, "\x00\x01\x00\x00") or std.mem.startsWith(u8, bytes, "wOF");
            try w.writeAll(if (known) "kindle:font-ok " else "kindle:font-unknown ");
            continue;
        }
        if (std.mem.indexOf(u8, bytes, "kindle:pos") != null or std.mem.indexOf(u8, bytes, "kindle:flow") != null or std.mem.indexOf(u8, bytes, "kindle:embed") != null) kindle_left = true;
        if (!is_document) continue;
        documents[i] = bytes;
        var doc = ebook.epub.content.parse(gpa, bytes, r.path, limits, null) catch {
            bad_xml = true;
            continue;
        };
        defer doc.deinit();
        for (doc.references) |ref| {
            if (ref.location == .archive and !paths.contains(ref.location.archive)) bad_reference = true;
        }
    }
    try w.writeAll(if (bad_xml) "kindle:some-document-bad " else "kindle:documents-parse ");
    if (bad_reference) try w.writeAll("kindle:reference-missing ");
    if (kindle_left) try w.writeAll("kindle:link-not-rewritten ");
    for ([_][]const ebook.publication.Node{ p.toc, p.landmarks }, [_][]const u8{ "toc", "landmark" }) |nodes, name| {
        if (!anchorsExist(nodes, documents)) try w.print("kindle:{s}-anchor-missing ", .{name});
    }
}

fn anchorsExist(nodes: []const ebook.publication.Node, documents: []const ?[]const u8) bool {
    for (nodes) |n| {
        if (n.target) |t| if (t.fragment.len != 0) {
            const doc = documents[t.resource] orelse return false;
            var needle: [128]u8 = undefined;
            const id = std.fmt.bufPrint(&needle, "id=\"{s}\"", .{t.fragment}) catch return false;
            if (std.mem.indexOf(u8, doc, id) == null) return false;
        };
        if (!anchorsExist(n.children, documents)) return false;
    }
    return true;
}

fn hasDeadEnd(nodes: []const ebook.publication.Node) bool {
    for (nodes) |n| {
        if (n.target == null and n.children.len == 0) return true;
        if (hasDeadEnd(n.children)) return true;
    }
    return false;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const xml_mode = args.len == 3 and std.mem.eql(u8, args[1], "--xml");
    if (args.len != 2 and !xml_mode) {
        std.debug.print("usage: ebooksurvey [--xml] FILE\n", .{});
        return 2;
    }
    const path = args[args.len - 1];
    var out_buf: [4096]u8 = undefined;
    // Streaming: a positional writer would start at offset 0 in every run, so
    // runs redirected to one file would overwrite each other.
    var stdout = std.Io.File.stdout().writerStreaming(io, &out_buf);
    const w = &stdout.interface;

    var file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buf: [65536]u8 = undefined;
    var reader = file.reader(io, &buf);
    const limits: ebook.Limits = .{};
    const bytes = reader.interface.allocRemaining(gpa, .limited(limits.max_archive_bytes)) catch |err| {
        try w.print("read-error:{t}\n", .{err});
        try w.flush();
        return 0;
    };
    defer gpa.free(bytes);

    if (xml_mode) {
        try surveyXml(gpa, bytes, limits, w);
        try w.writeByte('\n');
        try w.flush();
        return 0;
    }
    const format = try ebook.detectFormat(gpa, bytes, limits);
    try w.print("format:{t} ", .{format});
    if (format == .unknown and std.mem.startsWith(u8, bytes, "PK")) {
        // Say why a ZIP-looking file was not recognized.
        var diag: ebook.Diagnostic = .{};
        if (ebook.zip.Archive.open(gpa, bytes, limits, &diag)) |ok| {
            var a = ok;
            a.deinit();
        } else |err| try w.print("zip-error:{t} code:{s} ", .{ err, if (diag.code) |c| c.id() else "none" });
    }
    surveyPublication(gpa, bytes, limits, w) catch |err| try w.print("survey-error:{t} ", .{err});
    if (format == .epub) survey(gpa, bytes, limits, w) catch |err| try w.print("survey-error:{t}", .{err});
    if (format == .daisy_2_02) surveyDaisy(gpa, bytes, limits, w) catch |err| try w.print("survey-error:{t}", .{err});
    if (format == .mobi or format == .azw3) surveyMobi(gpa, bytes, limits, w) catch |err| try w.print("survey-error:{t}", .{err});
    try w.writeByte('\n');
    try w.flush();
    return 0;
}

/// Reads each obfuscated font and checks that it now starts like a font
/// (OpenType `sfnt` tags, WOFF, WOFF2).
fn surveyFonts(gpa: std.mem.Allocator, epub: *ebook.epub.Epub, entries: []const ebook.epub.encryption.Entry, w: *std.Io.Writer) !void {
    for (entries) |listed| {
        if (listed.kind != .font_obfuscation) continue;
        const scheme = ebook.epub.obfuscation.Scheme.fromAlgorithm(listed.algorithm).?;
        const resource = listed.resource orelse continue;
        const item = for (epub.package.items) |*item| {
            if (item.location == .archive and std.mem.eql(u8, item.location.archive, resource)) break item;
        } else {
            try w.print("font-{t}:not-in-manifest ", .{scheme});
            continue;
        };
        const bytes = epub.readItem(gpa, item, null) catch |err| {
            try w.print("font-{t}:{t} ", .{ scheme, err });
            continue;
        };
        defer gpa.free(bytes);
        const ok = for ([_][]const u8{ "\x00\x01\x00\x00", "OTTO", "true", "ttcf", "wOFF", "wOF2" }) |magic| {
            if (std.mem.startsWith(u8, bytes, magic)) break true;
        } else false;
        try w.print("font-{t}:{s} ", .{ scheme, if (ok) "restored" else "not-a-font" });
    }
}

fn survey(gpa: std.mem.Allocator, bytes: []const u8, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var diag: ebook.Diagnostic = .{};
    var epub = ebook.epub.Epub.open(gpa, bytes, limits, &diag) catch |err| {
        try w.print("open-error:{t}", .{err});
        if (diag.code) |c| try w.print(" code:{s}", .{c.id()});
        return;
    };
    defer epub.deinit();
    try w.writeAll("opens ");
    try w.print("mimetype:{t} version:{t} ", .{ epub.container.mimetype, epub.package.version });
    if (epub.container.rootfiles.len > 1) try w.writeAll("multiple-renditions ");
    if (epub.encryption) |enc| {
        try w.writeAll(if (enc.hasProtectedResources()) "encryption:protected " else "encryption:font-obfuscation-only ");
    }
    if (epub.encryption) |enc| try surveyFonts(gpa, &epub, enc.entries, w);
    if (epub.container.has_signatures) try w.writeAll("signatures ");
    if (epub.package.uniqueIdentifier() == null) try w.writeAll("no-unique-identifier ");
    if (epub.package.firstDc("title") == null) try w.writeAll("no-title ");
    if (epub.package.firstDc("language") == null) try w.writeAll("no-language ");
    if (epub.package.ignored_metadata_elements != 0) try w.writeAll("ignored-metadata ");
    if (epub.package.spine.len == 0) try w.writeAll("empty-spine ");
    var dangling: usize = 0;
    for (epub.package.spine) |r| {
        if (r.item == null) dangling += 1;
    }
    if (dangling != 0) try w.writeAll("dangling-itemref ");
    var missing: usize = 0;
    var invalid: usize = 0;
    var remote: usize = 0;
    for (epub.package.items) |item| switch (item.location) {
        .archive => |p| if (epub.archive.find(p) == null) {
            missing += 1;
        },
        .remote => remote += 1,
        .invalid => invalid += 1,
    };
    if (missing != 0) try w.writeAll("missing-resource ");
    if (invalid != 0) try w.writeAll("invalid-href ");
    if (remote != 0) try w.writeAll("remote-resource ");
    try surveyContent(gpa, &epub, w);
    try surveyPackage(gpa, &epub, w);
    try surveyCss(gpa, &epub, w);
    // Every spine document must be readable.
    var unreadable = false;
    for (epub.package.spine) |r| {
        const i = r.item orelse continue;
        const data = epub.readItem(gpa, &epub.package.items[i], null) catch {
            unreadable = true;
            continue;
        };
        gpa.free(data);
    }
    if (unreadable) try w.writeAll("unreadable-spine-item ");

    var diag2: ebook.Diagnostic = .{};
    const maybe = epub.navigation(gpa, &diag2) catch |err| {
        try w.print("nav-error:{t} code:{s} ", .{ err, if (diag2.code) |c| c.id() else "none" });
        return;
    };
    var navigation = maybe orelse {
        try w.writeAll("no-navigation ");
        return;
    };
    defer navigation.deinit();
    try w.print("nav:{t} ", .{navigation.source});
    if (navigation.toc.len == 0) try w.writeAll("toc-empty ");
    if (navigation.page_list.len != 0) try w.writeAll("page-list ");
    if (navigation.landmarks.len != 0) try w.writeAll("landmarks ");
    if (navigation.ignored_navs != 0) try w.writeAll("ignored-navs ");
    var dead: usize = 0;
    countDead(&epub, navigation.toc, &dead);
    if (dead != 0) try w.writeAll("toc-dangling-link ");
}

/// Parses every XHTML and SVG item of the spine, extracts its text and checks
/// that what it refers to inside the publication exists.
fn surveyContent(gpa: std.mem.Allocator, epub: *ebook.epub.Epub, w: *std.Io.Writer) !void {
    var failed = false;
    var other_type = false;
    var used_fallback = false;
    var missing_link = false;
    var missing_resource = false;
    var text_bytes: u64 = 0;
    for (epub.package.spine) |r| {
        const i = r.item orelse continue;
        // A spine item of another type relies on its fallback.
        const item = &epub.package.items[i];
        const shown = epub.package.contentDocument(item) orelse {
            other_type = true;
            continue;
        };
        if (shown != item) used_fallback = true;
        var doc = epub.readContent(gpa, shown, null) catch {
            failed = true;
            continue;
        };
        defer doc.deinit();
        var buf: [256]u8 = undefined;
        var count: std.Io.Writer.Discarding = .init(&buf);
        try doc.writeText(gpa, &count.writer);
        text_bytes += count.fullCount();
        for (doc.references) |ref| {
            if (ref.location != .archive or epub.archive.find(ref.location.archive) != null) continue;
            if (ref.kind == .link) missing_link = true else missing_resource = true;
        }
    }
    try w.writeAll(if (failed) "content:some-failed " else "content:all-parse ");
    if (other_type) try w.writeAll("content:non-content-in-spine ");
    if (used_fallback) try w.writeAll("content:used-fallback ");
    if (text_bytes == 0) try w.writeAll("content:no-text ");
    if (missing_link) try w.writeAll("content:dangling-link ");
    if (missing_resource) try w.writeAll("content:missing-resource ");
}

/// Parses every style sheet in the manifest. One word per sheet, so the totals
/// count sheets, not books.
fn surveyCss(gpa: std.mem.Allocator, epub: *ebook.epub.Epub, w: *std.Io.Writer) !void {
    for (epub.package.items) |*item| {
        if (!std.mem.eql(u8, item.media_type, "text/css")) continue;
        const bytes = epub.readItem(gpa, item, null) catch {
            try w.writeAll("css-sheet:unreadable ");
            continue;
        };
        defer gpa.free(bytes);
        var sheet = ebook.css.parser.parse(.stylesheet, gpa, bytes, "css", epub.archive.limits, null) catch |err| {
            try w.print("css-sheet:{t} ", .{err});
            continue;
        };
        defer sheet.deinit();
        try w.writeAll("css-sheet:parsed ");
        if (sheet.value.len == 0 and std.mem.indexOfScalar(u8, bytes, '{') != null) try w.writeAll("css-sheet:no-rules ");
        if (badRules(sheet.value)) try w.writeAll("css-sheet:bad-token ");
        if (item.location != .archive) continue;
        var refs = ebook.epub.content.parseStylesheet(gpa, bytes, item.location.archive, epub.archive.limits, null) catch continue;
        defer refs.deinit();
        for (refs.references) |ref| {
            if (ref.location == .archive and epub.archive.find(ref.location.archive) == null) {
                try w.writeAll("css-sheet:missing-target ");
                break;
            }
        }
    }
}

fn badValues(values: []const ebook.css.parser.Value) bool {
    for (values) |v| switch (v) {
        .token => |t| switch (t.type) {
            .bad_string, .bad_url, .close_curly, .close_paren, .close_square => return true,
            else => {},
        },
        .group => |g| if (badValues(g.values)) return true,
    };
    return false;
}

fn badRules(rules: []const ebook.css.parser.Rule) bool {
    for (rules) |r| {
        if (badValues(r.prelude) or badRules(r.rules)) return true;
        for (r.declarations) |d| if (badValues(d.value)) return true;
    }
    return false;
}

/// Renditions, accessibility claims and fixed layout.
fn surveyPackage(gpa: std.mem.Allocator, epub: *ebook.epub.Epub, w: *std.Io.Writer) !void {
    const pkg = &epub.package;
    for (1..@max(1, epub.container.rootfiles.len)) |i| {
        var other = epub.readRendition(gpa, i, null) catch {
            try w.writeAll("rendition:unreadable ");
            continue;
        };
        other.deinit();
        try w.writeAll("rendition:read ");
    }
    var modes = ebook.epub.accessibility.values(pkg, .access_mode);
    if (modes.next() != null) try w.writeAll("a11y:access-mode ");
    var conforms = ebook.epub.accessibility.values(pkg, .conforms_to);
    if (conforms.next() != null) try w.writeAll("a11y:conforms-to ");

    var fixed = false;
    var unsized = false;
    for (pkg.spine) |*r| {
        if (ebook.epub.rendering.of(pkg, r).layout != .pre_paginated) continue;
        fixed = true;
        const i = r.item orelse continue;
        const shown = pkg.contentDocument(&pkg.items[i]) orelse continue;
        var doc = epub.readContent(gpa, shown, null) catch continue;
        defer doc.deinit();
        if (doc.viewport == null) unsized = true;
    }
    if (fixed) try w.writeAll("layout:fixed ");
    if (unsized) try w.writeAll("layout:fixed-page-without-size ");
}

/// Counts links in the tree that lead nowhere inside the publication.
fn countDead(epub: *ebook.epub.Epub, nodes: []const ebook.epub.nav.Node, dead: *usize) void {
    for (nodes) |n| {
        if (n.href.len != 0) {
            if (n.path) |p| {
                if (epub.archive.find(p) == null) dead.* += 1;
            } else if (!std.mem.containsAtLeast(u8, n.href, 1, ":")) dead.* += 1;
        }
        countDead(epub, n.children, dead);
    }
}

fn surveyMobi(gpa: std.mem.Allocator, bytes: []const u8, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var diag: ebook.Diagnostic = .{};
    var m = ebook.mobi.Mobi.open(gpa, bytes, limits, &diag) catch |err| {
        try w.print("open-error:{t} code:{s}", .{ err, if (diag.code) |c| c.id() else "none" });
        return;
    };
    defer m.deinit();
    try w.print("opens version:{d} compression:{t} encoding:{t} ", .{ m.version, m.compression, m.encoding });
    if (m.exth.len != 0) try w.writeAll("exth ");
    if (m.encryption != 0) try w.print("drm:{d} ", .{m.encryption});
    if (m.full_name.len == 0) try w.writeAll("no-full-name ");
    var d2: ebook.Diagnostic = .{};
    const text = m.text(gpa, &d2) catch |err| {
        try w.print("text-error:{t} code:{s} ", .{ err, if (d2.code) |c| c.id() else "none" });
        return;
    };
    defer gpa.free(text);
    try w.writeAll("text-ok ");
    if (std.mem.indexOf(u8, text, "<html") != null or std.mem.indexOf(u8, text, "<HTML") != null) try w.writeAll("markup ");

    var d3: ebook.Diagnostic = .{};
    var x = m.xhtml(gpa, &d3) catch |err| {
        try w.print("xhtml-error:{t} code:{s} ", .{ err, if (d3.code) |c| c.id() else "none" });
        return;
    };
    defer x.deinit();
    var d4: ebook.Diagnostic = .{};
    var doc = ebook.xmldoc.parse(gpa, x.bytes, "xhtml", limits, &d4) catch |err| {
        try w.print("xhtml-not-wellformed:{t} line:{d} col:{d} ", .{ err, d4.line, d4.column });
        return;
    };
    defer doc.deinit();
    try w.writeAll("xhtml-ok ");
    const st = x.stats;
    if (st.unmatched_end_tags != 0) try w.writeAll("repair:unmatched-end ");
    if (st.auto_closed != 0) try w.writeAll("repair:auto-closed ");
    if (st.invalid_bytes != 0) try w.writeAll("repair:invalid-bytes ");
    if (st.unknown_entities != 0) try w.writeAll("repair:unknown-entity ");
    if (st.duplicate_attributes != 0) try w.writeAll("repair:duplicate-attr ");
    if (st.bad_attribute_names != 0) try w.writeAll("repair:bad-attr ");
    if (st.depth_clamped != 0) try w.writeAll("repair:depth-clamped ");
    if (st.filepos_past_end != 0) try w.writeAll("repair:filepos-past-end ");
    if (x.guide.len != 0) try w.writeAll("guide ");
    var missing: u32 = 0;
    var r: u32 = 1;
    while (r <= x.max_image_index) : (r += 1) if (m.image(r) == null) {
        missing += 1;
    };
    if (x.max_image_index != 0) try w.writeAll(if (missing == 0) "images-resolve " else "images-missing ");
}

fn surveyDaisy(gpa: std.mem.Allocator, bytes: []const u8, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var diag: ebook.Diagnostic = .{};
    var book = ebook.daisy.Book.open(gpa, bytes, limits, &diag) catch |err| {
        try w.print("open-error:{t} code:{s}", .{ err, if (diag.code) |c| c.id() else "none" });
        return;
    };
    defer book.deinit();
    try w.writeAll("opens ");
    if (book.ncc.metaValue("ncc:multimediaType")) |mm| try w.print("mm:{s} ", .{oneOf(mm, &known_multimedia)});
    var headings: usize = 0;
    var pages: usize = 0;
    var no_target: usize = 0;
    for (book.ncc.items) |item| {
        switch (item.kind) {
            .heading => headings += 1,
            .page_front, .page_normal, .page_special => pages += 1,
            .other => {},
        }
        if (item.path == null or (try book.find(item.path.?)) == null) no_target += 1;
    }
    if (headings == 0) try w.writeAll("no-headings ");
    if (pages != 0) try w.writeAll("pages ");
    if (no_target != 0) try w.writeAll("ncc-link-dangling ");

    // Every SMIL file named by the NCC, once each.
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var seen: std.StringArrayHashMapUnmanaged(void) = .empty;
    for (book.ncc.items) |item| if (item.path) |p| try seen.put(a, p, {});
    var total_us: u64 = 0;
    var smil_bad: usize = 0;
    var missing_audio: usize = 0;
    var missing_text: usize = 0;
    var unknown_len: usize = 0;
    var case_mismatch: usize = 0;
    var clips: usize = 0;
    for (seen.keys()) |path| {
        var d2: ebook.Diagnostic = .{};
        var sm = book.readSmil(gpa, path, &d2) catch {
            smil_bad += 1;
            continue;
        };
        defer sm.deinit();
        for (sm.pars) |par| {
            if (par.text_src.len != 0) {
                const target = try book.resolveFrom(a, path, par.text_src);
                if (target == null) {
                    missing_text += 1;
                } else if (book.archive.find(target.?) == null) {
                    if ((try book.find(target.?)) == null) missing_text += 1 else case_mismatch += 1;
                }
            }
            for (par.clips) |clip| {
                clips += 1;
                const target = try book.resolveFrom(a, path, clip.src);
                if (target == null or (try book.find(target.?)) == null) missing_audio += 1;
                if (clip.durationUs() == null) unknown_len += 1;
            }
        }
        total_us += sm.audioDurationUs();
    }
    if (smil_bad != 0) try w.writeAll("smil-error ");
    if (missing_audio != 0) try w.writeAll("audio-missing ");
    if (missing_text != 0) try w.writeAll("text-target-missing ");
    if (unknown_len != 0) try w.writeAll("clip-length-unknown ");
    if (case_mismatch != 0) try w.writeAll("case-mismatch ");
    if (clips == 0) try w.writeAll("no-audio-clips ");
    // Compare with the NCC's declared total time (hh:mm:ss, whole seconds).
    if (book.ncc.metaValue("ncc:totalTime")) |t| {
        if (ebook.daisy.smil.parseClock(t)) |declared| {
            const diff = if (declared > total_us) declared - total_us else total_us - declared;
            try w.writeAll(if (clips == 0) "duration:n/a " else if (diff <= 5_000_000) "duration:consistent " else "duration:differs ");
        }
    }
}

/// Parses every XML-like entry of a ZIP with xml-zig's default options, as it
/// stands, and says which kinds of failure occur and which encodings are
/// declared. Used to decide what xml-zig lacks. Each word is printed once.
fn surveyXml(gpa: std.mem.Allocator, bytes: []const u8, limits: ebook.Limits, w: *std.Io.Writer) !void {
    var ar = ebook.zip.Archive.open(gpa, bytes, limits, null) catch return;
    defer ar.deinit();
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var seen: std.StringArrayHashMapUnmanaged(void) = .empty;
    const exts = [_][]const u8{ ".xml", ".opf", ".ncx", ".xhtml", ".html", ".htm", ".smil", ".svg", ".xsl", ".ncc" };
    for (ar.entries) |*e| {
        const ok = for (exts) |x| {
            if (std.ascii.endsWithIgnoreCase(e.name, x)) break true;
        } else false;
        if (!ok or e.name_problem != null or e.uncompressed_size > 16 * 1024 * 1024) continue;
        const data = ar.read(gpa, e, null) catch continue;
        defer gpa.free(data);
        const lower_ext = oneOf(std.fs.path.extension(e.name), &exts);
        // Declared encoding, if any.
        if (std.mem.startsWith(u8, data, "<?xml")) {
            const head = data[0..@min(data.len, 200)];
            if (std.mem.indexOf(u8, head, "encoding")) |i| {
                var j = i + 8;
                while (j < head.len and (head[j] == ' ' or head[j] == '=')) j += 1;
                if (j < head.len and (head[j] == '"' or head[j] == '\'')) {
                    const q = head[j];
                    if (std.mem.indexOfScalarPos(u8, head, j + 1, q)) |k| {
                        const name = oneOf(head[j + 1 .. k], &known_encodings);
                        try seen.put(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "enc:{s}", .{name}), {});
                    }
                }
            }
        } else try seen.put(arena.allocator(), "no-xml-declaration", {});
        if (data.len >= 2 and ((data[0] == 0xff and data[1] == 0xfe) or (data[0] == 0xfe and data[1] == 0xff))) try seen.put(arena.allocator(), "utf16-bom", {});
        if (data.len >= 3 and std.mem.eql(u8, data[0..3], "\xef\xbb\xbf")) try seen.put(arena.allocator(), "utf8-bom", {});

        var diag: xml.Diagnostic = .{};
        if (xml.Document.parse(gpa, data, .{ .reader = .{ .entities = &xml.entities.xhtml } }, &diag)) |ok_doc| {
            var doc = ok_doc;
            doc.deinit();
        } else |err| {
            // The parser's message may quote the book; only the error is kept.
            try seen.put(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "xml-fail:{s}:{t}", .{ lower_ext, err }), {});
        }
    }
    for (seen.keys()) |k| try w.print("{s} ", .{k});
}
