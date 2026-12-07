# Roadmap

The order in which to close the gaps. Scope is set by `ai/SPEC.md`; what works
today is in `docs/standards.md`. This is a proposal until the maintainer
accepts it. Sizes are rough: S is one sitting, M a few, L a project of its own.

## 1. Finish measuring (S)

- Finish the Gutenberg download, record checksums, survey its MOBI and KF8
  files.
- Look for a real HUFF/CDIC book; that decoder is unverified.

First, because the results may reorder stages 5 and 6.

## 2. Close the small EPUB gaps

| Item | Size |
|---|---|
| Follow manifest fallback chains (images and foreign types in the spine) | S |
| Open renditions other than the first | S |
| Package metadata: resolve `meta` refinements and `prefix` vocabularies; expose accessibility metadata (SPEC goal 10) | M |
| Fixed-layout properties | S |
| `srcset`, and URL strings in `image-set()` | S |

## 3. Common publication model (M)

SPEC §4.3. It does not exist yet, so each format has its own API. Design it
from EPUB and DAISY 2.02, which are different enough to test it, **before**
adding DAISY 3 and KF8. Needs a decision record and the maintainer's approval
of the design first.

## 4. DAISY and media overlays

| Item | Size |
|---|---|
| DAISY 3: package, NCX, SMIL, DTBook | L |
| EPUB media overlays (SMIL 3.0), sharing clock and clip handling | M |
| Unzipped (directory) books | S |
| Audio and text synchronization interface (SPEC §4.5) | M |
| Establish what DAISY 4 is (SPEC §3.2) | S |

More DAISY 3 samples are needed; we have one.

## 5. MOBI and AZW3 (L)

INDX/NCX navigation, then KF8 skeleton and fragment reassembly, embedded fonts
and styles. No published specification, so expect to verify against real files.

## 6. Validation and diagnostics (L)

SPEC §7. Today the library reads; it does not judge. EPUBCheck's test files
(already fetched) give expected results to work against. Includes Unicode
normalization of file names, which needs tables Zig does not provide.

## 7. Before calling anything complete (SPEC §13)

- Security review, and longer fuzzing of ZIP, MOBI and CSS.
- Performance and memory measurements; none have been made.
- Optional C ABI.
- Manpages, and a review of the README against what exists.

## Not planned until decided

CSS selectors, cascade and layout; font rendering; text shaping; an HTML5
parser; JavaScript. The maintainer chose parse-only CSS. Real books so far
give no reason to add an HTML parser.
