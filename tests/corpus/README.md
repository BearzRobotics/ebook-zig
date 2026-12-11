# Test corpus

Real publications used by `tests/survey.sh`. **The files themselves are not part
of the repository** (`.gitignore`): their licenses are the publishers', not
ours. Fetch them with `tests/fetch-corpus.sh`; `SHA256SUMS` records what was
tested.

## public/

| Directory | Source | Terms |
|---|---|---|
| `gutenberg/` | Project Gutenberg's generated files, from its rsync mirror (`aleph.gutenberg.org::gutenberg-epub`), for the books in `gutenberg-ids.txt` (20 languages). EPUB 2, EPUB 3, MOBI and KF8 of each. | Public domain in the USA; Project Gutenberg's license text applies to redistribution. |
| `idpf/` | https://github.com/IDPF/epub3-samples, release 20230704 | Per sample, mostly CC BY-SA; see that repository. |
| `w3c-epub-tests/` | https://github.com/w3c/epub-tests, packed from `tests/` | W3C licenses; see its `LICENSE.md`. |
| `mobileread/` | 160 uploads from MobileRead's Kindle Books forum, fetched 2026-12-07, a few seconds apart, as a guest. `SOURCES.txt` there gives each file's thread. Not fetched by `fetch-corpus.sh`. | Offered there as public-domain books; their terms are per upload. Do not redistribute. |
| `fb2/` | FictionBook test files of https://github.com/jgm/pandoc (`test/`) and KDE's kfilemetadata (`autotests/samplefiles/`), fetched 2026-12-08. Not fetched by `fetch-corpus.sh`. | Those projects' licenses (GPL, LGPL). Do not redistribute from here. |
| `libmobi/` | Two test books of https://github.com/bfabiszewski/libmobi (`tests/samples/`), one pinned commit: the same text with HUFF/CDIC compression and without. | LGPL-3.0. Do not redistribute from here. |
| `huffdic/` | Two Kindle dictionaries with HUFF/CDIC compression: https://github.com/runehol/kindlearadict and https://github.com/itayperl/lsj-kindle (release v1.0, from Perseus texts). | GPL-2.0, and as stated by the second repository. Do not redistribute from here. |
| `comics/` | CBZ, CBR and CBT from the Internet Archive (public-domain scans, openly published webcomics, two comics each in several formats, five RAR 5 comics) and CB7 test files of https://github.com/BriceCroix/cbx-converter (MIT) and https://github.com/frcooper/cbrXz. The items are named in `fetch-corpus.sh`. | Per item, and several state none. For testing only; do not redistribute. |
| `sevenz/` | The 7z test archives of https://github.com/miurahr/py7zr (`tests/data/`). Not comics: they exercise the reader. | LGPL-2.1. |
| `daisy3/` | DAISY 3 text books of public-domain works, from the Internet Archive. | Public-domain works; the Archive's terms apply. |
| `daisy3audio/` | DAISY 3 books with audio from the test and sample folders of https://github.com/daisy/pipeline1, https://github.com/daisy/pipeline-modules (LGPL-3.0), https://github.com/digital-preservation/PRONOM_Research and https://github.com/howlshot/tts-talking-book (MIT), each zipped at one commit. | Per repository, and some state none. For testing only; do not redistribute. |
| `fb2books/` | Alice as converted by calibre (https://github.com/jyliuu/rinky) and a Russian Phrack issue (https://github.com/gr0grig/hacking_books_ru). | For testing only; do not redistribute. |
| `epubcheck/` | https://github.com/w3c/epubcheck v5.4.0 test resources, packed | BSD-3-Clause. **Many are invalid on purpose**, so failures here are not by themselves bugs. |

Not used: Standard Ebooks, whose `robots.txt` bars Claude's user agents from
downloads and whose bulk downloads are for patrons, and Baen, whose
`robots.txt` bars Anthropic's agents from the whole site.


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

| `valentin-hauy.zip`, `frontpage-202-complete.zip` | Larger DAISY 2.02 books (124 MB, 603 MB) |
| `valentin-hauy.epub` | EPUB 2 version of the same book |

## Private library

EPUB, MOBI and AZW3 files from the maintainer's own collection are checked
read-only through a path given on the command line (`tests/survey.sh DIR`),
never copied here. The tool prints counts only.
