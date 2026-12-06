# Test corpus

Real publications used by `tests/survey.sh`. **The files themselves are not part
of the repository** (`.gitignore`): their licenses are the publishers', not
ours. Re-fetch with the URLs below; `daisy/SHA256SUMS` records what was tested.

## daisy/

Downloaded 2026-12-06 from the DAISY Consortium's sample-files page,
https://daisy.org/info-help/document-archive/sample-files/ (files at
`https://dl.daisy.org/samples/...`). Terms are as stated on that page; check
them before redistributing anything.

| File | What it is |
|---|---|
| `light-man.zip`, `mountains_skip.zip` | DAISY 2.02, navigation only |
| `fire-safety.zip`, `gon-ruby-mp3.zip`, `1Brochure-DAISY-Consortium.zip` | DAISY 2.02, full text and audio (the brochure sits in the site's "3" folder but has `ncc.html`, so it is 2.02) |
| `wipo-treaty-d202-text-only.zip` | DAISY 2.02, text only |
| `are-you-ready-z3986.zip` | DAISY 3 (Z39.86-2005): OEB 1.2 `.opf`, `.ncx`, SMIL, DTBook |
| `great-painters-dtbook-2005-3.zip` | DTBook XML only, not a complete book |

Skipped for size: `valentin-hauy.zip` (124 MB), `frontpage-202-complete.zip` (603 MB).

## Private library

EPUB, MOBI and AZW3 files from the maintainer's own collection are checked
read-only through a path given on the command line (`tests/survey.sh DIR`),
never copied here. The tool prints counts only.
