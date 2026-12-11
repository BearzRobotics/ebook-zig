# Standards coverage

Capabilities are tracked separately (AGENT.md §6): parsing, validation,
rendering, full specification, real-world compatibility. **No publication
format is fully supported.**

| Area | Reference | Parsing | Validation | Notes |
|---|---|---|---|---|
| ZIP container | PKWARE APPNOTE 6.3.10 | Partial | None | Stored and deflate only. ZIP64 end record, locator and extra field are read; the default `Limits` (2 GiB file, 100 000 entries, 512 MiB entry) still apply. No multi-disk or ZIP encryption (each reported as `Unsupported`). Sizes and CRC-32 are enforced on read, and the local header must agree with the central directory. The directory must hold exactly the entries the end record counts and end where the end record begins (or at a digital signature record), so that readers that count or search differently see the same entries. Tested with synthetic archives, corruption fuzzing, ZIP64 archives from Info-ZIP and Python, and every book surveyed. |
| DEFLATE | RFC 1951 | Via `std.compress.flate` | — | |
| XML 1.0 | W3C XML 1.0 | Via xml-zig 0.3.0 | — | DTDs are skipped, never expanded; XHTML named entities supplied from xml-zig's table; encodings UTF-8/16, ASCII, ISO-8859-1, windows-1252. Conformance is xml-zig's (W3C suite is run there, not here: 1445 pass, 0 fail). Every XML-like file of the 219-EPUB / 8-DAISY survey parses. |
| EPUB OCF | EPUB OCF 3.3 §3-4; OCF 2.0.1 | Partial | None | `mimetype` position/compression/content recorded, not enforced. `container.xml` rootfiles read; `open` uses the first package rootfile; `readRendition` reads the others. Signatures, rights and metadata files are detected, not read. |
| EPUB encryption.xml | EPUB 3.3 §4.2.6.3.2, §4.4; XML Encryption 1.0 | Classification; font de-obfuscation | None | IDPF/Adobe font obfuscation vs. everything else. `readItem` undoes font obfuscation, keyed from the default rendition's package. Other protected resources are refused with `Unsupported`; nothing is decrypted (SPEC §6.2). Adobe's scheme is a third-party convention, implemented from calibre's source. On real books: 54 of 54 Adobe-obfuscated fonts and 6 of 6 IDPF-obfuscated fonts in the IDPF samples come out with a font signature. |
| EPUB content documents | EPUB 3.3 §6; XML 1.0 | Partial | None | XHTML and SVG parsed as XML (no HTML recovery); title, outgoing references (including URLs in `style`, `<style>` and linked style sheets) and plain text.  `Package.contentDocument` follows manifest fallback chains. `srcset` URLs and fixed-layout page size are read. Parsed all spine content documents of 219 private, 45 IDPF and the Gutenberg books surveyed; the W3C failures are its three must-reject tests. |
| CSS syntax | CSS Syntax Level 3 §3–5 | Syntax only | css-parsing-tests (CC0, older draft; one case skipped) | Rules, declarations, component values; selectors, values and cascade are the next row. UTF-8 and UTF-16; other `@charset` labels are read as UTF-8. All 1190 style sheets of the EPUBs surveyed (private, IDPF, W3C, Gutenberg partial, EPUBCheck readable ones) parse. |
| CSS selectors, cascade and values | Selectors Level 4; CSS Cascade 4; CSS 2.2 / Fonts 4 / Color 4 for the properties; HTML Standard "Rendering" for the default sheet | **Small subset** | None | For `Publication.blocks` only (decision 0007). Selectors 4 and Namespaces 3: type, universal, class, id and attribute selectors (all operators, `i` and `s` flags, namespaces), four combinators, `:is()`, `:where()`, `:not()`, `:root`, `:empty`, `:link`, `:lang()`, `:dir()` (from `dir` attributes only) and the `:nth-*`, `:first-*`, `:last-*` and `:only-*` families; `:has()` and the form-state pseudo-classes (read from attributes) work; those that need a page in use (`:hover`, `:focus` and the like) and the other pseudo-classes and pseudo-elements of the standard match nothing. One invalid selector in a list voids the whole rule. Properties: `display`, `margin`, `text-indent`, `text-align`, `font`, `font-family`, `font-size`, `font-weight`, `font-style`, `color`, `white-space`, `visibility`, `text-transform` (reported, not applied), `direction`, page breaks, `text-decoration` and its line, style, colour and thickness (Text Decoration 3 and 4; not `blink`, offsets or positions), `vertical-align`. For layout (reported, nothing is laid out): line height, letter and word spacing, `font-variant` capitals, `font-stretch`, `hyphens`, `text-align-last`, `word-break`, `overflow-wrap`, `line-break`, `writing-mode`, `text-orientation`, `text-emphasis`, `white-space`, `list-style` (type and position, not images), `widows`, `orphans`, `tab-size`, table border model and spacing, caption side, padding, borders, background colour (not images), widths and heights, `box-sizing`, `float`, `clear`, `break-inside`, `unicode-bidi`. Also read and reported, not laid out: positioning, flex, grid placement, columns, overflow, shadows, filters, font features and variants, multi-layer backgrounds, baselines, and `box-decoration-break`; logical properties and their shorthands are turned into physical ones by `writing-mode` and `direction`. Shorthands include `font`, `background`, `border-radius`, `flex`, `gap`, `place-*`, `inset`, `outline`, `columns`, `grid-area` and `all`. A declaration whose value the property does not take is dropped, so an earlier valid one stands. Checked against their grammars and kept as text, nothing drawn or run (`src/style/effects.zig`): `transform` and its individual properties, `filter`, `backdrop-filter`, `clip-path` (the inside of a shape is not checked), `transition` and `animation` with their longhands (`@keyframes` is not read), `contain`, `content-visibility`, `container-name` and `container`, `will-change`, `margin-trim`, `font-palette`, `font-variant-alternates`, `mix-blend-mode`, `cursor`, `pointer-events`, `user-select`; a calculation is accepted wherever a length, number, angle or time goes, without checking its type. `@container` (Conditional 5 §5.4): `style()` queries of custom properties are answered, by name or from the parent, with `not`, `and`, `or` and nesting; a query that asks a size, a scroll state, a range or the value of another property is unknown, as nothing is laid out, and its rules do not apply. The mask layer properties and the `mask` shorthand of Masking 1 are read, like the background's, and `mask-type`; `mask-border` is not. Not read: `text-spacing`, `scroll-*`. `@media`, and the `media` of `link`, `style` and `@import`, follow Media Queries 4 for media types, `not`, `only`, `and`, `or`, `width`, `height` and `orientation`; size conditions need `Publication.viewport`; no range syntax. Values (Values 4): absolute, font-relative and viewport units (font measurements are estimated), `calc()`, `min()`, `max()`, `clamp()`, `abs()`; custom properties and `var()` (Variables 1), with size limits. Colours (Color 4): hex, the 148 names, `rgb()`, `hsl()`, `hwb()`, `lab()`, `lch()`, `oklab()`, `oklch()`, `color()` (the RGB and XYZ spaces), `color-mix()` (all spaces, hue methods), relative colours (`rgb(from ...)`), `alpha()`, `contrast-color()`, `light-dark()` (always the light value), the system colours (values of a typical light page), `transparent`, `currentcolor`; out-of-gamut colours are clipped. Also nested style rules (Nesting 1), cascade layers (Cascade 5, including `@import ... layer()`) and `@supports` (a declaration counts as supported if its property is read; values are not checked, except that `display: flex` and `grid` are refused; `supports()` on `@import` is ignored). Pseudo-elements: `::before` and `::after` with `content` (strings, `attr()`, `counter()`, `counters()`, quotation marks), CSS counters and `quotes` (Lists 3, Generated Content 3); `::marker`; `::first-letter` and `::first-line` (Pseudo 4; the punctuation around a first letter is a short list, not the Unicode classes). No `@scope` or generated pictures. `@counter-style` (every system, ranges, padding, fallbacks, `extends`), `symbols()` and the standard's numeric, alphabetic and Japanese styles are read; so are the Armenian, Georgian, Hebrew, Ethiopic, Chinese, Japanese longhand and Korean styles (every style of Counter Styles 3 §6 and §7; a sheet cannot name the two algorithms, only the standard's styles use them; counts above the standard's ranges fall back as the standard says). `@page` (margins, padding, `size`, background colour, named pages, `:first`, `:left`, `:right`, `:blank`) and `page` are reported; the sixteen margin boxes (`@top-center` and the others) are reported too, each with its computed style and its `content` as text (`Blocks.page_boxes`), left for the reader to write since only it knows the page; `marks`, `bleed` and page-based `counter(page)` are not worked out. `@font-face` (Fonts 4 §4): family, `url()` sources, weight or weight range, slant; a run's font is chosen by name, slant and weight (§5.2, without oblique angles). `unicode-range`, the `font-stretch` descriptor and `local()` names are kept and passed on (`Font.unicode_ranges`, `stretch_min`, `locals`; `Blocks.fontCovering` picks the face that has a code point); a face with only `local()` sources has no entry, as there is no file to give. Not applied: the stretch of a run is not used to choose a face. Only the first family of a `font-family` list is matched. 49 of 268 real books bring fonts. The default sheet is simplified: it follows the HTML standard's logical margins, but leaves link colours, rules, table padding, body margins and monospace sizes to the reader. Tested with constructed documents, and with the parsing tests of the W3C web-platform-tests (4,605 of 6,562 cases pass; of the rest 1,101 are properties this library does not read, 549 are values it accepts without keeping and 310 differ or are accepted wrongly, mostly draft syntax; the harness is not in the repository). Computed values were compared with Chrome 158 on 754 documents of the public test books (2026-12-10, harness not in the repository). Kept on purpose: the differences of the default sheet above; floated elements stay inline, so that a floated first letter stays with its word; the `-epub-` and `-webkit-` prefixes of EPUB are read; `rp` is shown, as ruby is not laid out. |
| Blocks | Decision 0007 (this library's own model) | XHTML and DTBook | — | See "Blocks" below. |
| EPUB navigation | EPUB 3.3 §7; OPF 2.0.1 §2.4.1; Z39.86-2005 NCX | Partial | None | Nav document (`toc`, `page-list`, `landmarks`) and NCX (`navMap`, `pageList`) into one tree. NCX `navList` (as `Publication.nav_lists`) is read; `docAuthor` and other nav types are counted, not read. |
| EPUB package | EPUB 3.3 §5; OPF 2.0.1 | Partial | None | Metadata (dc, meta, link), manifest, spine, guide kept as written, with href resolution. Refinements, `prefix` and reserved vocabularies, accessibility claims (EPUB Accessibility 1.1, reported not checked) and fixed-layout settings (§8.2) are exposed. `bindings` (deprecated) and `collection` (role, id, title, links, nesting; other collection metadata is not read) are read into `Package`; `Publication.collections` carries the collections (role, title, links that lead into the book). Any version number below 3 is read as EPUB 2; later ones other than 3.0/3.1 are `UnsupportedVersion`. |
| PalmDB container | Palm File Format Spec 1.0; MobileRead PDB (third party) | Complete for structure | — | Record table bounds-checked: offsets inside the file and non-decreasing. |
| MOBI | No published spec; MobileRead wiki (third party), verified on real files | Partial | None | PalmDOC and MOBI headers, EXTH records, full name, text records with trailing entries, compression none, PalmDOC and HUFF/CDIC; also `TEXtREAd` databases without a MOBI header (older Mobipocket books, 24 MobileRead samples; plain PalmDOC text becomes paragraphs, tested on constructed files only) (`huffcdic.zig`; written from the MobileRead description; real books: libmobi's sample, which matches its uncompressed twin, and two openly published dictionaries (2026-12-11), which open, convert to XHTML that parses and have no findings but were not compared with another decoder). Markup is converted to well-formed XHTML (`Mobi.xhtml`, `markup.zig`): tags lower-cased, attributes quoted, void elements closed, elements balanced, `filepos` links and `recindex` pictures resolved to anchors and image names, `<guide>` returned, UTF-8 and windows-1252 text. Repairs are counted in `Stats`: a `<head>` left open is ended by `<body>`, by an element a head cannot hold or by text; `&#128;` to `&#159;` are read as windows-1252 characters, as in HTML; an `<a name>` is a link target in a book cut into parts, like an id; text records that hold more than the header's length are cut to it. Pictures are returned as raw record bytes (`Mobi.image`), not decoded. Table of contents from the `NCX` index. |
| AZW3 / KF8 | No published spec; as documented by KindleUnpack and calibre (third party), verified on real files | Partial | None | Flows (`FDST`), skeleton and fragment reassembly, `kindle:` links made relative, table of contents and guide indexes, pictures, style sheets, fonts (`FONT` records: XOR obfuscation and zlib; decoded fonts in MobileRead books carry a font signature). Combined MOBI+KF8 files are read from their KF8 half (EXTH 121), falling back to the MOBI half; 6 samples. A flow count of 1 or less means the `FDST` number is ignored, as libmobi and KindleUnpack do; a lowercase `<!doctype` is uppercased so the part is XML. Not read: page maps, `RESC`. 188 Gutenberg books: all parts parse, each has at least 99% of the words of the EPUB of the same book and 97% of its contents entries. |
| DAISY 2.02 | DAISY Format 2.02 (2001); SMIL 1.0 | Partial | None | NCC (headings, page numbers, groups), content and master SMIL flattened to par/text/audio with clock values. Not interpreted: SMIL timing semantics (`endsync`, `dur` on nested elements), `switch`, system-test attributes beyond keeping `system-required`; no audio decoding or playback. Directory (unzipped) books unsupported. |
| DAISY 3 | ANSI/NISO Z39.86-2005 (R2012) | Partial | None | OEB 1.2 package (§3), NCX (§8), SMIL (§7: playback order, `seq` structure, `customTest`, links), DTBook text read for references and plain text (§4). Resource file (§10) with its selection rules, read from the one real sample. Exported bookmarks and highlights (§9) are read and written, tested only on constructed files and not validated against the DTD by another tool. Also read: NCX `navList`, the distribution information file (§11, `daisy.distinfo`: books, the media unit of each SMIL file, change messages, file set; not tied to a package, since it sits in the root of a media unit), and the `end` values of a `seq` (§7.8: escape and producer pause, `smil.parseEnd`); clock values follow §7.7 (digits only, minutes and seconds below 60, one or two digits each; fraction digits beyond microseconds are cut). Not applied: the active duration is not computed. Real samples (2026-12-11): 12 text-only books and 8 with audio open with no findings; summed clip lengths of the 7 newest audio books agree with their declared totals. |
| EPUB media overlays | EPUB 3.3 §9 | Partial | None | Overlay documents parsed with `seq`/`par` structure, `epub:type`, `epub:textref`; narrator and duration metadata. Playback behaviour (skippability, escapability) is exposed, not performed. 4 IDPF and 21 W3C books parse. |
| EPUB detection | EPUB OCF 3.3 §4.2 | Heuristic | — | Looks for the `mimetype` entry content only. |
| DAISY 2.02 / 3 detection | Z39.86-2002, Z39.86-2005 | Heuristic | — | 2.02: `ncc.html` at depth 0 or 1 (books are usually zipped inside one folder). 3: an `.opf` there whose `dc:Format` names Z39.86-2005. Unzipped (directory) books need a directory source, not yet built. |
| FictionBook 2 | `FictionBook.xsd` (github.com/gribuser/fb2) | Partial | None | Description (title, authors, translators, genres, annotation, date, series, cover, publisher, ISBN), bodies and sections, notes and comments as footnotes and endnotes, links, pictures, tables, poems; UTF-8/16, windows-1250/1251, KOI8-R/U. Converted to XHTML with this library's style sheet; the book's own `stylesheet` is not applied. Not read: `src-title-info`, `custom-info`, `output`. Tried on 16 pandoc and KDE test files (no paragraph word lost) and two whole books (a calibre conversion and a Russian magazine issue; every section in the contents). |
| Comic archive (CBZ, CBR, CB7, CBT) | No specification; `ComicInfo.xsd` 2.0 (anansi-project) | Partial | None | Pictures in natural name order; ComicInfo title, series, credits, date, genres, bookmarks, front cover, right-to-left. Pictures are not decoded. CBR through libarchive: all 657 pages of 19 real RAR 4 comics read with matching checksums; RAR 5: every page of five downloaded comics matches the checksum the archive stores. `read` checks the CRC-32 of the file header of RAR 4 and RAR 5 files (libarchive does not check it for RAR 4, nor for a stored RAR 5 file); RAR 4 names in WinRAR's Unicode form are decoded in `src/rar.zig`, whatever the locale of the process. Downloaded comics (2026-12-11, `tests/fetch-corpus.sh comics`): 6 CBZ, 9 CBR, 4 CBT and 3 CB7 open with every page read; pages match what unzip, tar and 7-Zip extract (two CBRs against their CBZ twins). py7zr's 7z test archives: what is not refused as unsupported, encrypted or damaged matches 7-Zip. CB7 by `src/sevenz.zig` (`7zFormat.txt`; copy, LZMA, LZMA2, Deflate, BZip2, PPMd, Delta, the BCJ branch converters and BCJ2) and CBT by `src/tar.zig` (POSIX ustar and pax, GNU long names; also compressed with gzip, bzip2, XZ or Zstandard; a gzip file of several members is read to its end): compared with 7-Zip 26.00 and GNU tar over generated files. The x86 branch converter had a fault with a previous opcode one byte back (found 2026-12-11 against 7-Zip); it is tested with vectors from 7-Zip. A split 7z is its volumes one after another, which the caller joins. Not read: encrypted or split RAR, solid RAR 4; in 7z, encryption and the methods other programs add (Zstandard, LZ4, Brotli, Deflate64); sparse tar files (listed neither as pages nor as other entries, and the entries after them are read); XZ with filters before LZMA2 or with several streams. Zstandard checksums are not checked. |
| FictionBook and comic detection | — | Heuristic | — | Root element `FictionBook`, or a ZIP with one `.fb2`; a ZIP of pictures with only notes and metadata beside them; any RAR signature is CBR, any 7z signature CB7, a tar header with a right checksum CBT. |
| MOBI/AZW3 detection | MobileRead wiki (third party, no official spec) | Heuristic | — | Palm `TEXtREAd` is MOBI; `BOOKMOBI` + MOBI header version 8 is AZW3. Combined MOBI/KF8 files report as MOBI, though `Publication` reads their KF8 half. |

Known limitations: MOBI/AZW3 detection was tested against hand-built headers
and real files only by count (see below).

## Real-world check (2026-12-06)

`tests/survey.sh` over a private library of 219 EPUB, 47 MOBI and 2 AZW3 files
(not in the repository; the tool prints only counts, never titles or text):
all 219 EPUBs open (192 EPUB 2, 27 EPUB 3), all MOBI/AZW3 files are detected.
14 EPUBs have `META-INF/encryption.xml`; all 14 use font obfuscation only. 218 of 219 have a readable table of contents (191 NCX, 27 nav document; 20 with a page list and landmarks); the other EPUB 2 book names no NCX. Findings that real books forced: stray bytes after the ZIP
end record (3 files; now tolerated and counted in `Archive.trailing_bytes`) and
`version="1.0"` packages (2 files). Recorded, not fatal: 1 `mimetype` not first,
1 compressed `mimetype`, 1 manifest item missing from the archive, 1 package
with no resolvable unique identifier. DAISY (8 sample books from daisy.org, `tests/corpus/README.md`): 6 detected as 2.02, 1 as DAISY 3, 1 DTBook-only archive correctly left as a plain ZIP. All 6 DAISY 2.02 books open; their NCC and every SMIL file parse; every audio clip and text target resolves (one book refers to files with different letter case, found through a case-insensitive fallback); and for the 5 books with audio, the summed clip lengths agree with the NCC's declared total time to within 5 seconds, which checks the clock-value parsing on real data. DAISY 3 was only detected then; see the table above.

MOBI markup: every one of the 47 MOBI files converts to XHTML that xml-zig then parses; repairs were needed in only 7 books (bad attribute names 2, and one each of unmatched end tag, auto-closed element, unknown entity, invalid bytes, duplicate attribute, and nesting deeper than 256 levels that was flattened); 44 have a `<guide>`; the pictures of 31 books all resolve to image records. The converter was fuzzed (generated broken markup always yields well-formed XML).

MOBI/AZW3: all 47 MOBI and 2 AZW3 files open, none is DRM-encrypted, and every one's text decompresses to exactly the length its header declares (a strong check of the PalmDOC and trailing-entry logic on real data); 48 of 49 contain HTML markup. Compression: 48 PalmDOC, 1 stored; encoding: 47 UTF-8, 2 cp1252; versions: 46 v6, 2 v8 (KF8), 1 v4.

This shows the container and package
layer survives real files; it says nothing about content documents, which are
not parsed yet.

A precomposed and a decomposed spelling of the same file name match when an
EPUB resource is read; the ZIP layer itself still matches byte for byte.

## Blocks (2026-12-07)

`Publication.blocks` was run on every spine document of 268 private (19,773
documents), 45 IDPF (2,965) and 781 Gutenberg books (16,474): none failed, and
block, run and anchor ranges were consistent. Its words were compared with the plain
text extractor; the differences looked at, on IDPF samples, were content the
book hides (`display: none`, `hidden`) and MathML replaced by its `alttext`.
That checks which words come out, not whether blocks and styles look right.
Since `visibility: hidden` is honoured, more documents differ; on the Gutenberg
books that rule accounts for all of the increase (57 documents without it, 271
with it). The same run found 665 notes and 676 note references, but no hidden
note, so that path has constructed tests only.

## Validation (2026-12-07, extension rules 2026-12-11)

`ebook.validate` (decision 0006) checks a subset of the rules; a report without
errors does **not** mean a publication conforms. EPUBCheck is the reference.

Measured on the test files of EPUBCheck 5.x, packed as EPUBs, by whether any
error was reported (not whether it was the same error EPUBCheck gives):

| EPUBCheck expects | Files | Result |
|---|---|---|
| an error | 231 | 204 reported with an error |
| valid | 175 | 1 reported with an error |
| a warning | 31 | 4 reported with any finding |

The one disagreement is a module script in a document without the `scripted`
property, which EPUB 3.3 §6.3.2 counts as scripting.

Checked since 2026-12-07 as well: fallbacks for foreign resources where content
shows them (§3.3–3.5), `direction` and `unicode-bidi` and the encoding of style
sheets (§6.3.1.2), external identifiers (appendix B), viewport values (§8.2.2.6),
overlay audio types (§9), `encryption.xml` and obfuscated fonts, the content of
`container.xml` and `signatures.xml` (§4.2.6.3), remote manifest items that may
never be remote (§3.6), rendition properties on manifest items, and the overlay
class names (§9.3.4). AVIF, JPEG XL
and a few types that EPUBCheck's tests accept beyond the EPUB 3.3 table are
accepted.

Not checked: schema validity of XHTML, SVG, package and NCX; CSS beyond the
above (EPUB 3.3 was not found to require valid CSS, that overlays follow the
reading order or that the active classes are styled, though EPUBCheck reports
these). DAISY,
MOBI and AZW3 are only checked for what stops or hampers reading.

Of the extension specifications (`src/validate/extensions.zig`, 2026-12-11),
checked only where the publication says it follows one:

- Indexes 1.0: an index exists where `dc:type`, the `index` property or an
  `index` collection promises one (§2.3, §3.1), and has one entry list or groups
  of one list each (§2.2.1, §2.2.2). Not checked: the parts of an entry,
  locators, cross-references and term categories.
- Dictionaries and Glossaries 1.0: `dc:type` (a warning), a dictionary element
  with an `article` (§2.2.1), search key map items and documents with their
  links (§2.4, §2.5), one map and the source and target languages for a single
  dictionary, and the glossary properties (§2.5.2). Not checked: that a link
  leads to an entry or term, the metadata inside a `dictionary` collection, and
  the markup of entries.
- Previews 1.0: a preview does not use its source's identifier (§2.5).
- Multiple-Rendition Publications 1.1: the selection attributes (§4.4; of a
  media query only the type and the parentheses), the mapping document (§5; not
  its targets or CFIs) and `META-INF/metadata.xml` (§3.2.1).
- Region-Based Navigation 1.0: also a region-based `nav` outside the data
  navigation document holds one `ol`.
- EDUPUB, a draft profile, is not checked.

Until 2026-12-11 the collection checks resolved links against the wrong folder,
and reported valid `dictionary` and `preview` collections in any package that is
not at the root of the container.

On real books: of 391 Gutenberg EPUBs 4 had errors (`file:` links, `direction`
in CSS); of 45 IDPF samples 3. Of 219 EPUBs in a private library, many had errors, mostly NCX ids
that are not XML names or an NCX identifier differing from the package's.

Project Gutenberg MOBI and KF8 (partial download, 2026-12-06): 138 MOBI and 138 KF8 files open, decompress (all PalmDOC) and convert to XHTML that parses. That was before KF8 reassembly existed (see the AZW3 row above). None uses HUFF/CDIC.

MobileRead (2026-12-07): 160 MOBI, PRC and AZW3 files all open, and all 3775 content documents give blocks. None uses HUFF/CDIC; 6 are combined MOBI+KF8.

libmobi test books (2026-12-09): `sample-unicode-huffdic.mobi` (HUFF/CDIC) and its uncompressed twin, both combined files, open with no findings, and the documents read from each differ only in one `<meta charset>` value, which is the files' own.

Common publication model (2026-12-06): `Publication.open` opened 268 private,
723 Gutenberg, 45 IDPF, 209 W3C and 9 DAISY-corpus publications. MOBI and AZW3
had no table of contents then. Every MOBI landmark found its anchor.

Playback timelines (2026-12-06): built for 4 IDPF, 21 W3C and 9 DAISY books.
Totals match the declared duration in the IDPF and DAISY books; 12 W3C test
books declare a duration that their own clips do not add up to.

DAISY 4: https://daisy.org/activities/standards/daisy/ names DAISY 3 as the
current version; no DAISY 4 specification was found there (checked 2026-12-06).
