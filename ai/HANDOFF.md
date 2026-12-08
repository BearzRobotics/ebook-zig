# ebook-zig handoff (2026-12-07)

Read `ai/AGENT.md`, `ai/AGENTS.md`, `ai/SPEC.md`, then this file.
`docs/standards.md` is the coverage matrix; `docs/architecture.md` the module
map; `docs/roadmap.md` what is next.

## State

0.1.0-rc.3 is a GitHub pre-release on `main`, made for feedback from its
consumers: dkde's PDF reader and util-terminal's document viewer. rc.2 added
`Publication.cover`, `resolve` and `blocks` with basic styling (decision 0007),
and converts MOBI books at open into `partNNNN.xhtml` resources. rc.3 has what
util-terminal reported on rc.2: `visibility: hidden`, reversed lists, notes,
`text-transform`, table cells, and direction and language.

Branch `hardening` (on top of `decision-review`), **not merged or released**,
has: a security review of blocks and styling with its fixes, a structure-aware
fuzz test, five more validation rules, and the DAISY 3 resource file and
bookmarks. The rc.3 that consumers have can be made to use gigabytes of memory
or run for minutes by a small hostile file, so these fixes are worth releasing.
New public items: `Limits.max_css_memory`, `daisy.resources`,
`daisy.bookmarks`, `daisy3.Book.resourceFile`, validation rule `EBZ-VAL-034`.

`zig build test` (add `-Dcapi` for the C tests) and
`zig fmt --check src examples build.zig` pass with Zig 0.17.1.

No format is complete in the sense of SPEC §13.

## Waiting for the maintainer

- Feedback from dkde and util-terminal on 0.1.0-rc.3.
- Standard Ebooks is not in the test corpus: its robots.txt bars Claude.
- No HTML parser; lexbor and Gumbo are Apache-2.0 and need an explicit yes.

## Unverified

HUFF/CDIC and KF8 font records have only constructed test data. There is one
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
