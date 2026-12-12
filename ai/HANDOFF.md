# ebook-zig handoff (2026-12-11)

Read `ai/AGENT.md`, `ai/AGENTS.md`, `ai/SPEC.md`, then this file.
`docs/standards.md` is the coverage matrix; `docs/architecture.md` the module
map; `docs/roadmap.md` what is next.

## State

0.1.0-rc.9 is a GitHub pre-release on `main`, made for dkde's PDF reader and
util-terminal's document viewer. rc.2 added `Publication.cover`, `resolve` and
`blocks` with basic styling (decision 0007); rc.3 added notes, table cells,
direction and language; rc.4 the fixes from a second security review (its
package calls itself rc.3); rc.5 the LGPL license (decision 0008).

rc.6 adds: bounds from a third security review, including
`Limits.max_mobi_text`; PalmDOC (`TEXtREAd`) books; the KF8 half of combined
MOBI+KF8 files; FictionBook and CBZ/CBR comics; saved positions
(`ebook.position`, decision 0010). Consumers with exhaustive switches must
handle the new `Format` cases (`fb2`, `cbz`, `cbr`) and `Source` cases (`fb2`,
`comic`). CBR brings in C code and libc by default on Linux (`-Dcbr`, decision
0009).

rc.7 adds the computed-style CSS work, `Publication.viewport`, `nav_lists` and
`collections`, DAISY distribution information, collection validation and the
KF8 fixes. Consumers must note: `style.Length` has a `mixed` case,
`validate.Rule` has `collection`, runs and blocks have new fields (`generated`
text, markers, decorations, typography). Both consumers pin the release
pdfrender-zig uses, so pdfrender-zig moves first.

rc.8 adds `@container` style queries, the mask properties, data navigation and
region-based `nav` checks, and the fixes found by comparing computed styles with
Chrome 158. The most important: `white-space: pre-wrap` followed by
`-moz-pre-wrap` collapsed preformatted white space (rc.5 to rc.7 have this).
Consumers must note: default margins are logical, and `style.Box` has `mask_*`
fields.

rc.9 adds CB7 and CBT comics (decision 0011; `Format.cb7`, `.cbt`, `Limits.max_solid_cache`,
`Limits.max_unpacked_tar`, `Limits.max_timeline_segments`), positions in the C interface and
`position.quote`/`fromQuote`, CB7 methods BZip2, PPMd, BCJ and BCJ2, compressed CBT, HUFF/CDIC
tests on real books, EPUB extension-specification rules (`validate.Rule` has new cases), and
the fixes of a model-made bug audit of the whole library (about 120 findings; the reports are
not in the repository). rc.8 and earlier have these faults: comic pages with unsafe names
(`/001.jpg`) were listed but unreadable; valid `dictionary` and `preview` collections in a
package folder were reported broken; RAR 5 files were never checksum-checked; an unclosed
`<head>` made a MOBI book lose its text; some small files could make the library allocate
gigabytes; one style (`::marker`, `::first-letter`, margin boxes) could keep pointers to freed memory.

Consumers must note: footnotes inside table cells are also given as hidden note blocks after the
row (at most 256 per document); a rule between list items no longer carries the marker (the
text after it does); fragments in `toc`, `landmarks` and `collections` are percent-decoded
(`Publication.resolve` still returns them as written; `Blocks.anchor` and `Blocks.note` decode
`%XX`); colliding comic page names get a `~<index>` suffix; the ZIP central directory must
match its count exactly; `validate.Report.count` returns true totals; `ebookcheck` exits 1 when
an error was cut from the list; the static C library is `libebook_static.a` (the shared one is
still `libebook`).

On `main`, after rc.9 (unreleased): xml-zig 0.5.0 is vendored (it is LGPL-2.1-or-later
with a static linking exception since 0.4.0). The XML parser now reads the WHATWG single-byte
encodings (ISO-8859-15, windows-1251, KOI8-R, ...), Shift_JIS and EUC-JP, so declared
encodings such as `iso-8859-15` no longer make a document unreadable. Build option
`-Dxml-encodings=all|single-byte|japanese|core` (default `all`, about 50 KB of code and
BSD-3-Clause terms for the tables, `vendor/xml-zig/NOTICE`); `core` gives back the rc.9 set.

`zig build test` (add `-Dcapi` for the C tests) and
`zig fmt --check src examples build.zig` pass with Zig 0.17.1.

No format is complete in the sense of SPEC §13.

## Waiting for the maintainer

- Bugs from dkde and util-terminal.
- Standard Ebooks is not in the test corpus: its robots.txt bars Claude.
- No HTML parser; lexbor and Gumbo are Apache-2.0 and need an explicit yes.

## Unverified

Plain-text PalmDOC has only constructed test data; HUFF/CDIC has three real
books (libmobi's and two dictionaries; the dictionaries were not compared with
another decoder). DAISY 3 with audio has eight. Only Linux x86-64 has been tried. The security review was done
by a model, not a person.

## Elsewhere

- ebook-zig: https://github.com/BearzRobotics/ebook-zig (public), branch `main`.
- xml-zig 0.3.0 (`ad59dc5`) is released. dksearch vendors v0.1.0; the
  maintainer put that in a later session, not in ebook-zig work.
- The real-book library is at `/mnt/ebooks`. Read-only, never copy into the
  repo, report counts only: `tests/survey.sh DIR [epub|mobi]`.
- Public test books: `tests/fetch-corpus.sh`; checksums in
  `tests/corpus/SHA256SUMS`.

## CSS: positioning, flex, columns, backgrounds, logical properties (branch `css`, local)

- New: `src/style/{types,grammar,shorthand}.zig`; ~90 properties (positioning, flex, grid placement, columns, shadows, filters, font features, multi-layer backgrounds). Logical properties resolve to physical ones by writing mode and direction. `Box.formatting` comes from `display`. Flex, grid, positioned, floated and sized blocks are now reported as `Container`s.
- Behaviour changes for consumers: declarations whose value the property does not take are dropped (the earlier valid one wins); one invalid selector voids the whole rule; `Length.mixed`; `selector.matches` takes a step counter; generated runs (`Run.generated`).
- Done since: colour functions (`color()`, `color-mix()`, relative colours, `alpha()`, `contrast-color()`, `light-dark()`, system colours), `@counter-style` and `symbols()` (`src/style/counters.zig`), `@page` and `page`, the full `font` shorthand, baselines, `container-type`. WPT parsing harness (scratchpad, not in repo): 4,605 of 6,562 pass. Also done: transforms, filters, transitions, animations, containment, `container`, `font-palette`, `font-variant-alternates` (`src/style/effects.zig`). Remaining: `@container` rules, `mask`, (all of Counter Styles 3 §6–§7 are done.)
- Compared on 268 real books (counts only): no crash, no shorter text, all 3,930 positions still right; 7 books have longer text (generated content).
- Not pushed: commits 4d443c7, 9acf3b4, 230de38 are local. Ask the user before pushing.

- 2026-12-09: `css` merged into `main` and pushed (no tag, no release). Since then: MOBI implied end tags, NCX `navList` (`Publication.nav_lists`), EPUB `bindings`/`collection` (`Package`, `Publication.collections`). A 15-minute `zig build test --fuzz` run printed nothing (no failure; the iteration count was not visible). Left on the roadmap: DAISY distribution information and SMIL timing (need the Z39.86 text, which is not in the repo), validation of EPUB extension specs, samples (HUFF/CDIC, DAISY 3), human review.
- 2026-12-09 (later): all counter styles of Counter Styles 3; `src/style/effects.zig` (transforms, filters, transitions, animations, containment, `container`); `@font-face` `unicode-range`/`font-stretch`/`local()` with `Blocks.fontCovering`; `@page` margin boxes (`Blocks.page_boxes`); DAISY `distinfo.zig` and `smil.parseEnd` (written from the Z39.86 text); collection validation (`EBZ-VAL-035`). A 400,000-document ReleaseSafe fuzz run passes. Left: `@container` rules, `mask`, per-extension collection rules (need those specs), samples (HUFF/CDIC, DAISY 3), human review. No tag or release made.
- 2026-12-10, after rc.7 (on `main`, unreleased): `@container` style queries of custom properties (`style.Computed.containers`, only during styling); the mask layer properties and `mask` (`Box.mask_*`); the data navigation document and region-based `nav` are validated; `xyr=` and `id=` fragments are no longer reported missing. The maintainer reports that dkde has updated pdfrender-zig and itself, and util-terminal is being updated. Left: comparison with a browser, DAISY 3 samples, human review.
- 2026-12-10: computed styles compared with Chrome 158 (754 documents, 386 public books). Changes consumers can see in the next release: default margins are logical (vertical books get them on the sides), nested lists have none, `strong` inside bold is 900, `rt` is half size, `audio` without `controls` is hidden, and invalid `white-space`/`text-align` values no longer override earlier ones.
- 2026-12-11: CB7 reads BZip2, PPMd, the BCJ converters and BCJ2; CBT may be compressed (gzip, bzip2, XZ, Zstandard), unpacked whole when opened, with a new `Limits.max_unpacked_tar` (512 MiB).
