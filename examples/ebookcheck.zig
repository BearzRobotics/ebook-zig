// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! Validates publications and prints what is wrong.
//!
//!   ebookcheck [--summary] FILE...
//!
//! Exit status 1 if any file has an error. `--summary` prints only the rule
//! names found, one line per file. A report lists at most 1000 findings, errors
//! in preference to warnings; the counts are always complete, and both output
//! forms say when the list was cut short.

const std = @import("std");
const ebook = @import("ebook");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;
    var args = try init.minimal.args.toSlice(init.arena.allocator());
    args = args[1..];
    const summary = args.len != 0 and std.mem.eql(u8, args[0], "--summary");
    if (summary) args = args[1..];
    if (args.len == 0) {
        std.debug.print("usage: ebookcheck [--summary] FILE...\n", .{});
        return 2;
    }
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const w = &stdout.interface;
    const limits: ebook.Limits = .{};
    var errors = false;
    for (args) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(limits.max_archive_bytes)) catch |err| {
            try w.print("{s}: cannot read: {t}\n", .{ path, err });
            errors = true;
            continue;
        };
        defer gpa.free(bytes);
        var report = try ebook.validate.validate(gpa, bytes, limits);
        defer report.deinit();
        errors = errors or report.count(.@"error") != 0;
        if (summary) {
            try w.print("{s}:", .{path});
            var seen = std.EnumSet(ebook.validate.Rule).empty;
            for (report.findings) |f| {
                if (seen.contains(f.rule)) continue;
                seen.insert(f.rule);
                try w.print(" {t}:{t}", .{ f.rule.info().severity, f.rule });
            }
            if (report.truncated) try w.print(" (list cut short: {d} of {d} findings shown)", .{ report.findings.len, report.count(.@"error") + report.count(.warning) });
            try w.writeByte('\n');
        } else {
            for (report.findings) |f| try w.print("{s}: {f}\n", .{ path, f });
            try w.print("{s}: {d} errors, {d} warnings{s}\n", .{ path, report.count(.@"error"), report.count(.warning), if (report.truncated) " (list cut short; errors are kept in preference to warnings)" else "" });
        }
        try w.flush();
    }
    try w.flush();
    return @intFromBool(errors);
}
