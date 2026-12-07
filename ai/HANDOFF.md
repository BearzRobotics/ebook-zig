# ebook-zig handoff (2026-12-06)

Read `ai/AGENT.md`, `ai/AGENTS.md`, `ai/SPEC.md`, then this file.
`docs/standards.md` is the coverage matrix; `docs/architecture.md` is the module map.

## State

`zig build test` and `zig fmt --check src examples build.zig` pass (Zig 0.17.1).

| Area | Done | Not done |
|---|---|---|
| ZIP | Own reader with limits, ZIP64, local header cross-check | Multi-disk, ZIP encryption |
| EPUB 2/3 | Container, package, navigation (nav + NCX), `encryption.xml` classification, font de-obfuscation, content documents (tree, references, text) | CSS, media overlays, `srcset`, fallback chains |
| MOBI | Headers, EXTH, PalmDOC and HUFF/CDIC text, markup to XHTML, raw image records | INDX/NCX |
| AZW3/KF8 | Opens, text decodes | Skeleton/fragment structure |
| DAISY 2.02 | NCC, SMIL, `Book` over a ZIP | Unzipped (directory) books |
| DAISY 3 | Detection only | Everything else |

**HUFF/CDIC is unverified on real data.** It is tested only against a hand-built
encoder; no book available so far uses it.

Last real-book check: 219/219 EPUB open, 47/47 MOBI convert to well-formed XHTML,
6/6 DAISY 2.02 samples open.

## Before moving the machine / loose ends

- ebook-zig: https://github.com/BearzRobotics/ebook-zig (public), branch `main`.
- xml-zig 0.3.0 (`ad59dc5`) is pushed, tagged `v0.3.0` and released on GitHub with
  `xml-0.3.0.tar.gz`.
- dksearch vendors xml-zig v0.1.0. The maintainer put it in a later bug-hunting
  session; do not update it as part of ebook-zig work.
- The real-book library is on its own drive, mounted at `/mnt/ebooks`. Read-only, never copy
  into the repo, report counts only: `tests/survey.sh DIR [epub|mobi]`.
- DAISY samples are in `tests/corpus/daisy/` (see `tests/corpus/README.md`).

## Maintainer decisions made, not yet implemented

1. **CSS: parse only** (tokenizer and rule model; no cascade, no layout).
2. **Free test books: downloading is approved.** The maintainer's library is too small
   to stand for the ecosystem, so collect a larger, varied set from public sources
   (EPUB 2/3 from several producers, fixed layout, media overlays, DAISY 3, MOBI with
   HUFF/CDIC, KF8). Record source, license and SHA-256; keep large files out of the repo.

## HTML parsing

EPUB content documents are parsed as XML with xml-zig. Real books surveyed so far
(private, IDPF, Gutenberg) had no XML failures, so no HTML parser has been added;
the maintainer has not ruled on this. If one is wanted later: lexbor and Gumbo are
Apache-2.0, which would make the combined program effectively GPL-3 and needs the
maintainer's explicit yes.

For CSS (parse only), compare writing a CSS Syntax Level 3 tokenizer and parser
(modest size, no license issue) against lexbor's.

## Suggested order

1. CSS parse-only.
2. Public corpus (`tests/fetch-corpus.sh`): survey the Gutenberg MOBI and KF8 files.
3. DAISY 3, then KF8/AZW3 structure and MOBI indexes.
