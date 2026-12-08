# ebook-zig handoff (2026-12-07)

Read `ai/AGENT.md`, `ai/AGENTS.md`, `ai/SPEC.md`, then this file.
`docs/standards.md` is the coverage matrix; `docs/architecture.md` the module
map; `docs/roadmap.md` what is next.

## State

0.1.0-rc.5 is a GitHub pre-release on `main`, made for dkde's PDF reader and
util-terminal's document viewer. rc.2 added `Publication.cover`, `resolve` and `blocks` with
basic styling (decision 0007); rc.3 added notes, table cells, direction and
language; rc.4 has the fixes from a security review of blocks and styling, a
structure-aware fuzz test, five more validation rules, and the DAISY 3 resource
file and bookmarks. The published rc.4 package still calls itself rc.3 (its
version was not bumped). rc.5 is the same code under the new license (decision
0008).

Branch `complete` (local, not pushed or released) adds: bounds from a third
security review, including `Limits.max_mobi_text`; decoded MOBI guide titles;
PalmDOC (`TEXtREAd`) books; the KF8 half of combined MOBI+KF8 files;
FictionBook and CBZ/CBR comics; saved positions (`ebook.position`, decision
0010), which both consumers should use instead of raw offsets. Consumers with exhaustive switches must handle
the new `Format` cases (`fb2`, `cbz`, `cbr`) and `Source` cases (`fb2`,
`comic`). CBR brings in C code and libc by default on Linux (`-Dcbr`, decision
0009): say so in the next release's notes. The maintainer declined an rc.6 for
now.

`zig build test` (add `-Dcapi` for the C tests) and
`zig fmt --check src examples build.zig` pass with Zig 0.17.1.

No format is complete in the sense of SPEC §13.

## Waiting for the maintainer

- Feedback from dkde and util-terminal on rc.4 or later.
- Standard Ebooks is not in the test corpus: its robots.txt bars Claude.
- No HTML parser; lexbor and Gumbo are Apache-2.0 and need an explicit yes.

## Unverified

HUFF/CDIC and plain-text PalmDOC have only constructed test data. There is one
DAISY 3 sample. Only Linux x86-64 has been tried. The security review was done
by a model, not a person.

## Elsewhere

- ebook-zig: https://github.com/BearzRobotics/ebook-zig (public), branch `main`.
- xml-zig 0.3.0 (`ad59dc5`) is released. dksearch vendors v0.1.0; the
  maintainer put that in a later session, not in ebook-zig work.
- The real-book library is at `/mnt/ebooks`. Read-only, never copy into the
  repo, report counts only: `tests/survey.sh DIR [epub|mobi]`.
- Public test books: `tests/fetch-corpus.sh`; checksums in
  `tests/corpus/SHA256SUMS`.
