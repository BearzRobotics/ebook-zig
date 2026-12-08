// SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
//! ebook-zig build script. `zig build test` runs every test.
//!
//! The library is a plain Zig module, importable as `@import("ebook")`. Nothing
//! here needs a GUI toolkit, a C library or the network.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Vendored XML parser (decision 0001; docs/dependencies.md).
    const xml_dep = b.dependency("xml", .{ .target = target, .optimize = optimize });

    const mod = b.addModule("ebook", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "xml", .module = xml_dep.module("xml") }},
    });

    const test_step = b.step("test", "Run the tests");
    const unit = b.addTest(.{ .root_module = mod });
    test_step.dependOn(&b.addRunArtifact(unit).step);

    // The vendored CSS conformance cases (tests/css-parsing-tests/).
    const css_tests = b.createModule(.{
        .root_source_file = b.path("tests/css_conformance.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "ebook", .module = mod }},
    });
    for ([_][]const u8{ "component_value_list.json", "one_component_value.json", "blocks_contents.json", "stylesheet.json", "rule_list.json" }) |name| {
        css_tests.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/css-parsing-tests/{s}", .{name})) });
    }
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = css_tests })).step);

    // `zig-out/bin/ebooksurvey FILE`: what happened when a publication was opened.
    const survey = b.addExecutable(.{
        .name = "ebooksurvey",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/ebooksurvey.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "ebook", .module = mod }, .{ .name = "xml", .module = xml_dep.module("xml") } },
        }),
    });
    b.installArtifact(survey);

    // `zig-out/bin/ebookcheck FILE`: validate a publication.
    const checker = b.addExecutable(.{
        .name = "ebookcheck",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/ebookcheck.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "ebook", .module = mod }, .{ .name = "xml", .module = xml_dep.module("xml") } },
        }),
    });
    b.installArtifact(checker);

    // `zig-out/bin/ebookfuzz`: damage real publications and open them.
    const fuzzer = b.addExecutable(.{
        .name = "ebookfuzz",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/ebookfuzz.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "ebook", .module = mod }, .{ .name = "xml", .module = xml_dep.module("xml") } },
        }),
    });
    b.installArtifact(fuzzer);

    // `zig-out/bin/ebookbench FILE...`: time and memory.
    const bench = b.addExecutable(.{
        .name = "ebookbench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/ebookbench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "ebook", .module = mod }, .{ .name = "xml", .module = xml_dep.module("xml") } },
        }),
    });
    b.installArtifact(bench);

    // `zig build -Dcapi`: static and shared libraries with include/ebook.h.
    // The interface is unstable. Zig consumers need none of this.
    if (b.option(bool, "capi", "Also build the C interface (unstable)") orelse false) {
        inline for (.{ .static, .dynamic }) |linkage| {
            const lib = b.addLibrary(.{
                .name = "ebook",
                .linkage = linkage,
                .root_module = b.createModule(.{
                    .root_source_file = b.path("src/capi.zig"),
                    .target = target,
                    .optimize = optimize,
                    .pic = true,
                    .imports = &.{.{ .name = "xml", .module = xml_dep.module("xml") }},
                }),
            });
            lib.installHeader(b.path("include/ebook.h"), "ebook.h");
            b.installArtifact(lib);

            const check = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
            check.addCSourceFile(.{ .file = b.path("tests/capi/test.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
            check.addIncludePath(b.path("include"));
            check.linkLibrary(lib);
            const run = b.addRunArtifact(b.addExecutable(.{ .name = "capitest-" ++ @tagName(linkage), .root_module = check }));
            run.setStdIn(.{ .lazy_path = b.path("tests/capi/book.epub") });
            run.expectStdOutEqual("epub: 1 resources, 1 sections, 1 contents entries\n");
            test_step.dependOn(&run.step);
        }
    }
}
