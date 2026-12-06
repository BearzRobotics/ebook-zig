# ebook-zig handoff (2026-12-06)

Read `ai/AGENT.md`, `ai/AGENTS.md`, `ai/SPEC.md`, then this file.
`docs/standards.md` is the coverage matrix; `docs/architecture.md` is the module map.

## State

`zig build test` and `zig fmt --check src examples build.zig` pass (Zig 0.17.1).

| Area | Done | Not done |
|---|---|---|
| ZIP | Own reader with limits | ZIP64 |
| EPUB 2/3 | Container, package, navigation (nav + NCX), `encryption.xml` classification | Content documents, CSS, font de-obfuscation, media overlays |
| MOBI | Headers, EXTH, PalmDOC and HUFF/CDIC text, markup to XHTML, raw image records | INDX/NCX |
| AZW3/KF8 | Opens, text decodes | Skeleton/fragment structure |
| DAISY 2.02 | NCC, SMIL, `Book` over a ZIP | Unzipped (directory) books |
| DAISY 3 | Detection only | Everything else |

**HUFF/CDIC is unverified on real data.** It is tested only against a hand-built
encoder; no book available so far uses it.

Last real-book check: 219/219 EPUB open, 47/47 MOBI convert to well-formed XHTML,
6/6 DAISY 2.02 samples open.

## Before moving the machine / loose ends

- **`/stuff/git/ebook-zig` is not a git repository.** Nothing here is versioned or
  backed up by git. The maintainer has not asked for `git init`.
- **xml-zig 0.3.0 is committed (`ad59dc5`) and tagged `v0.3.0` locally, not pushed**
  (`main` is 1 ahead of origin). Its README `zig fetch` URL needs the tag pushed and
  `xml-0.3.0.tar.gz` attached to a GitHub release.
- dksearch vendors xml-zig v0.1.0. The maintainer put it in a later bug-hunting
  session; do not update it as part of ebook-zig work.
- The real-book library is on a removable drive:
  `/run/media/dakota/f7e6e35f-bade-495b-bb7e-5addfd22d6c0`. Read-only, never copy
  into the repo, report counts only: `tests/survey.sh DIR [epub|mobi]`.
- DAISY samples are in `tests/corpus/daisy/` (see `tests/corpus/README.md`).

## Maintainer decisions made, not yet implemented

1. **CSS: parse only** (tokenizer and rule model; no cascade, no layout).
2. **Font obfuscation: support undoing it** (EPUB OCF algorithm keyed on the unique
   identifier; also check for the Adobe variant). DRM stays report-only.
3. **ZIP64: add it.**
4. **Free test books: downloading is approved.** The maintainer's library is too small
   to stand for the ecosystem, so collect a larger, varied set from public sources
   (EPUB 2/3 from several producers, fixed layout, media overlays, DAISY 3, MOBI with
   HUFF/CDIC, KF8). Record source, license and SHA-256; keep large files out of the repo.

## Open question: HTML parsing

The maintainer asked: is there a good HTML library, or do we write one? They have not
chosen. Do not settle this from the private library's results alone.

| Option | License | Notes |
|---|---|---|
| [lexbor](https://github.com/lexbor/lexbor) (C) | Apache-2.0 | HTML5 parser and CSS parser, no dependencies. Most complete option. |
| Gumbo (C) | Apache-2.0 | HTML only; Google's repository is archived. |
| [rem](https://github.com/chadwain/rem) (Zig) | GPL (check which version) | Tokenizer complete, tree builder described as work in progress; 0.17.1 support unchecked. |
| [SuperHTML](https://github.com/kristoff-it/super-html) (Zig) | not checked | Validator that rejects some legal HTML; wrong tool here. |
| Write our own | ours | The full WHATWG algorithm is large; test with html5lib-tests. |

**License catch:** Apache-2.0 cannot be combined with GPL-2.0-only. ebook-zig is
GPL-2.0-or-later, so linking lexbor or Gumbo would make the combined program
effectively GPL-3. That needs the maintainer's explicit yes.

Recommendation: parse content documents as XML with xml-zig first, run the larger
corpus through it, and choose an HTML parser only if the failures justify one.
For CSS (parse only), compare writing a CSS Syntax Level 3 tokenizer and parser
(modest size, no license issue) against lexbor's.

## Suggested order

1. ZIP64.
2. Font de-obfuscation.
3. Collect the free corpus; run the surveys on it.
4. EPUB content documents (XML), then CSS parse-only.
5. Decide on HTML from the corpus results.
6. DAISY 3, then KF8/AZW3 structure and MOBI indexes.
