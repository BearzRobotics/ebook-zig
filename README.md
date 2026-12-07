# ebook-zig

A Zig library for reading digital publications (EPUB, DAISY, MOBI, AZW3/KF8),
independent of any GUI toolkit. Scope and goals: `ai/SPEC.md`. Engineering
rules: `ai/AGENT.md`.

**Status: 0.1.0-rc.1, a release candidate for feedback; no stability promise.** No format is claimed to be
completely implemented. `docs/standards.md` says what is covered and how it was
tested.

## What it does

| | |
|---|---|
| Read | EPUB 2 and 3, DAISY 2.02 and 3, MOBI, AZW3/KF8; zipped or, for EPUB and DAISY, unzipped |
| One model | metadata, resources, reading order, contents, page list, landmarks |
| Audio books | media overlays and DAISY timing as a timeline and a player state machine; you supply the audio output |
| Styles | CSS syntax and the resources a sheet refers to |
| Check | a subset of EPUB's rules; basic checks for the other formats |
| From C | an optional, unstable interface (`include/ebook.h`) |

It does **not** lay out or draw pages, apply CSS, shape text, play audio, run
scripts, or open DRM-protected content.

## Use

```zig
const ebook = @import("ebook");

// `bytes` is the whole file and must outlive `book`.
var diag: ebook.Diagnostic = .{};
var book = try ebook.Publication.open(gpa, bytes, .{}, &diag);
defer book.deinit();

for (book.sections) |section| {
    const index = section.document orelse continue;
    const xhtml = try book.read(gpa, index, &diag);
    defer gpa.free(xhtml);
}
```

To depend on a release from another Zig project:

    zig fetch --save https://github.com/BearzRobotics/ebook-zig/releases/download/v0.1.0-rc.1/ebook-0.1.0-rc.1.tar.gz

then in `build.zig`:

    const ebook = b.dependency("ebook", .{ .target = target, .optimize = optimize });
    module.addImport("ebook", ebook.module("ebook"));

## Build

    zig build test              # Zig 0.17.1; offline, all dependencies are in the tree
    zig build -Dcapi            # also the C libraries and header
    zig build -Doptimize=ReleaseSafe

    zig-out/bin/ebookcheck FILE...    # report faults (docs/manpages/ebookcheck.1.md)
    tests/survey.sh DIR               # counts-only check over a library of real books
    tests/fetch-corpus.sh             # public test books (about 2 GB, not in the repository)

## Documentation

- `docs/architecture.md` — current structure.
- `docs/standards.md` — standards coverage matrix.
- `docs/security.md` — what is bounded, how it was tested, what is left.
- `docs/performance.md` — measured time and memory.
- `docs/dependencies.md` — dependencies, versions, licenses.
- `docs/decisions/` — architectural decisions.
- `docs/roadmap.md` — what is next.

## License

GPL-2.0-or-later (`LICENSE` holds the GPL version 2 text). Each source file
carries an SPDX header. The vendored `vendor/xml-zig` is MIT and keeps its own
license; the Unicode tables in `src/unicode` are under the Unicode License V3.
