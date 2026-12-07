# Roadmap

The order in which to close the gaps. Scope is set by `ai/SPEC.md`; what works
today is in `docs/standards.md`. This is a proposal until the maintainer
accepts it. Sizes are rough: S is one sitting, M a few, L a project of its own.

## 1. Finish measuring (mostly done)

The public corpus is downloaded and checksummed (`tests/corpus/SHA256SUMS`).
Left: a real HUFF/CDIC book; that decoder is unverified, and no Gutenberg file
surveyed uses it.

## 2. Close the small EPUB gaps (done 2026-12-06)

Fallback chains, other renditions, metadata refinements and prefixes,
accessibility metadata, fixed-layout settings, `srcset` and `image-set()`.

## 3. Common publication model (done 2026-12-06)

`ebook.Publication` (SPEC §4.3, decision 0004). DAISY 3 and KF8 should fit into
it as they are added.

## 4. DAISY and media overlays (done 2026-12-06)

DAISY 3, EPUB media overlays, unzipped books and playback synchronization
(decision 0005). DAISY 4: the DAISY Consortium's pages name DAISY 3 as the
current version and have no DAISY 4 specification, so it is not a target.
Left: more DAISY 3 samples (we have one), the DAISY 3 resource file and
bookmarks.

## 5. MOBI and AZW3 (done 2026-12-07)

INDX tables of contents, KF8 reassembly, styles and fonts. Left: the KF8 half
of combined MOBI+KF8 files (their MOBI half is read), and real samples with
embedded fonts or HUFF/CDIC compression, both unverified.

## 6. Validation and diagnostics (done 2026-12-07, partial coverage)

`ebook.validate` and the `ebookcheck` example (decision 0006), with Unicode
normalization of file names. Left: the rules listed as not checked in
`docs/standards.md`.

## 7. Before calling anything complete (SPEC §13)

- Security review, and longer fuzzing of ZIP, MOBI and CSS.
- Performance and memory measurements; none have been made.
- Optional C ABI.
- Manpages, and a review of the README against what exists.

## Not planned until decided

CSS selectors, cascade and layout; font rendering; text shaping; an HTML5
parser; JavaScript. The maintainer chose parse-only CSS. Real books so far
give no reason to add an HTML parser.
