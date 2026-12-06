# ebook-zig

A Zig library for reading digital publications (EPUB, DAISY, MOBI, AZW3/KF8),
independent of any GUI toolkit. Scope and goals: `ai/SPEC.md`. Engineering
rules: `ai/AGENT.md`.

**Status: Milestone 1 done, Milestone 3 begun.** What exists: a bounded ZIP
reader, XML parsing through xml-zig, format detection, diagnostics with stable
identifiers, configurable limits, and EPUB container, package, navigation and
encryption classification, MOBI headers, metadata and text, and DAISY 2.02
navigation and SMIL synchronization (no content documents, audio playback or
rendering yet). See `docs/standards.md` for exactly what is and is not covered.

## Build

    zig build test        # Zig 0.17.1; offline, all dependencies are vendored

    zig build && tests/survey.sh DIR   # counts-only check over a library of real books

Consumers import the module as `@import("ebook")`.

## Documentation

- `docs/architecture.md` — current structure.
- `docs/standards.md` — standards coverage matrix.
- `docs/dependencies.md` — dependencies, versions, licenses.
- `docs/decisions/` — architectural decisions.

## License

GPL-2.0-or-later (`LICENSE` holds the GPL version 2 text). Each source file carries an SPDX header. The vendored `vendor/xml-zig` is MIT and keeps its own license.
