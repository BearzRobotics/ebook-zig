# Roadmap

The order in which the gaps were closed, and what remains. Scope is set by `ai/SPEC.md`; what works
today is in `docs/standards.md`. This is a proposal until the maintainer
accepts it. Sizes are rough: S is one sitting, M a few, L a project of its own.

## 1. Finish measuring (mostly done)

The public corpus is downloaded and checksummed (`tests/corpus/SHA256SUMS`).
HUFF/CDIC books are rare: libmobi's sample and two openly published
dictionaries (2026-12-11).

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
The DAISY 3 resource file and bookmark files were added 2026-12-07. DAISY 3 samples
were added 2026-12-11.

## 5. MOBI and AZW3 (done 2026-12-07)

INDX tables of contents, KF8 reassembly, styles and fonts. The KF8 half
of combined MOBI+KF8 files was added later the same day.

## 6. Validation and diagnostics (done 2026-12-07, partial coverage)

`ebook.validate` and the `ebookcheck` example (decision 0006), with Unicode
normalization of file names. Left: the rules listed as not checked in
`docs/standards.md`.

## 7. Before calling anything complete (SPEC §13) (done 2026-12-07)

Security review and fixes (`docs/security.md`), fuzzing, measurements
(`docs/performance.md`), the optional C ABI, a manpage and the README.

This closes the stages, not the specification: no format meets all of SPEC §13.

## 8. From the first consumers (done 2026-12-07)

Asked for by dkde and util-terminal after 0.1.0-rc.1: repeated and threaded
reading, no control characters in shown strings, cover and reference lookup,
MOBI books cut into parts, and blocks with basic styling (decision 0007).

## Next: toward a complete library

The maintainer's goal (2026-12-07) is as complete an ebook library as possible.
Proposed order; nothing is scheduled.

1. Combined MOBI+KF8 files: done 2026-12-07.
2. Durable reading positions: done 2026-12-08 (`ebook.position`, decision
   0010). C interface and Web Annotation quotes added 2026-12-11.
3. **CSS (S left).** Done 2026-12-09, from the specifications rather than from
   what any one collection uses: `@font-face`, media queries, selectors
   (`:has()`, states), values (`calc()`, `var()`, every colour function),
   layout, positioning, flex, grid, columns and background properties and
   their shorthands, logical properties, nesting, layers, `@supports`,
   pseudo-elements, counters, `@counter-style`, `@page`. Every counter
   style of Counter Styles 3 is read. Transforms, filters, transitions, animations and containment are read (checked, not run). `@page` margin boxes are read. `@container` style queries of custom properties are answered, 2026-12-10; size queries cannot be without layout. Compared with Chrome, 2026-12-10. LibCSS (decision 0007) is
   not needed.
4. MOBI markup repair: done 2026-12-09. A start tag now ends an open `<p>`, `<li>`,
   `<dt>`/`<dd>`, heading, `<td>`/`<th>`/`<tr>`, table section or `<option>` as in
   HTML; a `<p>` under an open `<b>` or similar is left as it was.
5. **DAISY (S).** NCX `navList`: done 2026-12-09 (`Publication.nav_lists`). Distribution
   information (§11) and the `end` values of §7.8: done 2026-12-09. Left: nothing known but samples.
6. **EPUB (M).** `bindings` and `collection`: read into `Package`, 2026-12-09.
   `Publication.collections` too. The validator checks the collection
   element of §5.8.1 (role, content model; `EBZ-VAL-035`). The roles of the
   extension specifications are checked too (Indexes 1.0 §2.3.2.2,
   Dictionaries 1.0 §2.5.1.3, Manifest Role §2.2, Previews 1.0 §3.4). Region-Based
   Navigation does not use package collections; its data navigation document and `nav`
   are checked (§2 and §3, `EBZ-VAL` navigation document findings), 2026-12-10.
   The content rules of Indexes, Dictionaries, Previews and Multiple-Rendition
   Publications were added 2026-12-11 (`EBZ-VAL-036` to `038`).
7. **Samples.** Done 2026-12-11: three HUFF/CDIC books; 12 text-only and 8
   audio DAISY 3 books; RAR 5 comics (`tests/fetch-corpus.sh`).
8. A review of the code by a person, and longer coverage-guided fuzzing.

FictionBook, CBZ and CBR were added 2026-12-08 (SPEC 3.5, 3.6). Left for them: full
FictionBook books and real comics of all four kinds were downloaded and read
2026-12-11 (CB7 and CBT were added 2026-12-10, decision 0011). 7z BZip2, PPMd,
BCJ and BCJ2, and compressed tar, added 2026-12-11. Left: keeping the vendored
libarchive current; encrypted and split RAR and solid RAR 4, which it does not
read.

## Not planned until decided

Layout and pagination; more CSS than decision 0007; font rendering; text
shaping; an HTML5 parser; JavaScript. Real books so far give no reason to add
an HTML parser.
