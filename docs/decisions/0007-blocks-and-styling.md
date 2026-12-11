# 0007: Blocks and basic styling

Status: requested by the maintainer for 0.1.0-rc.2 (2026-12-07), including
basic styling, which replaces the earlier choice of parsing CSS only. Reviewed
2026-12-07: the maintainer was open to LibCSS if it is a simple C library and
left the choice to the recommendation, which is to keep our own subset.

## Problem
A viewer gets XHTML and style sheets and has to make something of them for each
format. dkde needs computed styles for a practical set of properties and a way
from text positions back to the book. util-terminal needs a flat, structured
form it can send through a pipe, with anchors for links and contents.

## Decision
One call gives any content document, of any format, as a flat list of blocks.

```
Publication.blocks(gpa, resource, diag) -> Blocks
  text            the document's text, UTF-8; blocks and offsets point into it
  blocks[]        kind: paragraph | heading | list_item | pre | table_row |
                        image | rule
                  start, end       range of `text`
                  level            of a heading; depth of a list item
                  ordinal          number of an item in an ordered list
                  quote_depth
                  image            resource, alt, declared width and height
                  style            computed block style
                  runs[]           start, end, computed text style, link target
  anchors[]       id, offset
```

- **Flat, not a tree.** Nesting a viewer needs is in `level` and `quote_depth`.
- **Images are blocks.** One inside a paragraph splits it.
- **A resource, not a section.** Contents entries and links name resources, and
  in DAISY 2.02 several sections share one text document.
- **Positions** are (resource, byte offset into `text`). They depend on the
  extraction rules, so they are not promised to survive a new version before
  0.1.0.
- **No control characters** in `text`, except line feeds (between blocks and
  for line breaks) and tabs (between table cells and in preformatted text).
- **Inline SVG** gives its pictures, and each `text` element as a paragraph, so
  the words of a drawn page can be found.

### Styling
Selectors, cascade and inheritance for a subset; no layout.

- Selectors: Selectors Level 4 with namespaces, except `:has()`,
  pseudo-elements and the states of a page in use (`docs/standards.md`). A
  selector using anything else matches nothing.
- Cascade: a built-in default sheet, then the document's sheets in order
  (linked, imported, `style` elements), then `style` attributes; specificity
  and `!important`. `@media` conditions on size hold only when the caller
  gives a viewport (`Publication.viewport`); the reader counts as `screen`, so
  Amazon's `amzn-kf8` and `amzn-mobi` do not match.
- Properties: `display`, `margin`, `text-indent`, `text-align`, `font-family`,
  `font-size`, `font-weight`, `font-style`, `color`, `white-space`, `visibility`,
  `page-break-*` and `break-*`, `text-decoration*` and `vertical-align`.
- Runs say what lines to draw (`decoration`, gathered from the element and
  those around it) and where the text sits (`vertical_align`, `script_level`).
- Layout properties are reported for the reader to use: `typography` on runs
  and block styles, and `box` on cells and pictures. `Blocks.containers` gives
  the block elements that have a background, border or padding, and their
  blocks. `style.marker` writes a list item's marker.
- Generated content is part of `text`, in runs marked `generated`; saved
  positions skip it. Markers are not in `text` (`Block.marker`).
- Nested rules, cascade layers and `@supports` are followed.
- Lengths are in ems of the reader's base size, percentages, or (from
  `calc()`) both.
- `display: none` and `visibility: hidden` content is left out of `text`.
- A fragment (`Blocks.anchor`, `Blocks.note`) may be written with `%XX`
  escapes, as in a URL. A list item's marker is on its first block, unless that
  is a rule.
- Matching has a work limit, so a hostile sheet cannot make it quadratic
  without bound. Sheet sizes and parser memory are bounded too
  (`docs/security.md`).

## Added after 0.1.0-rc.2
Requested by util-terminal and accepted by the maintainer (2026-12-07).

- **Notes.** `notes[]` gives each footnote and endnote's id and blocks; a run
  that calls for one has `noteref`. Taken from `epub:type`, the `doc-footnote`,
  `doc-endnote` and `doc-noteref` roles, and DTBook's `note`, `annotation`,
  `noteref` and `annoref`. Books often hide notes so that a reader can pop them
  up, so a hidden note is **not** left out like other hidden content: its blocks
  are there and `hidden` says not to show them in place. Notes marked only by
  class names or plain links, as in MOBI, are not recognized. A note in a table
  cell stays in the row's text if the book shows it, and is also given as hidden
  blocks after the row (up to 256 a document), where a reader finds it.
- **`text-transform`** is reported on runs, not applied, so `text` and its
  offsets stay as the book wrote them.
- **Table cells.** A row lists its cells: range, header or not, column and row
  spans. Columns a row span takes from later rows are the viewer's to work out.
  A picture in a cell is only its alternative text (none for inline SVG).
- **Direction and language** on blocks and runs, from `dir`, CSS `direction`,
  `lang` and `xml:lang`. Nothing is guessed: no `lang` gives "", and
  `dir="auto"` is passed on as `auto`. No bidirectional reordering is done.

## Alternatives
- **A tree with styles attached.** Keeps everything, but both viewers would
  flatten it again, and it is awkward to send between processes.
- **Plain text only.** Loses headings, emphasis and link positions.
- **Adopt LibCSS** (MIT). Covers far more CSS, but is not small: 0.9.2 is about
  52,000 lines of C with generated code and its own build system, needs
  libparserutils and libwapcaplet as well, and has the caller supply 36
  callbacks. Worth revisiting if a viewer needs much fuller CSS.
  **If our subset causes problems** (maintainer, 2026-12-07): take LibCSS and
  its dependencies in with `zig fetch`, and build them with our own `build.zig`
  rather than their build system. That includes compiling and running its C
  property parser generator (`css_property_parser_gen.c` over
  `properties.gen`).

## Not included
Layout, pagination, fonts, shaping, floats, positioning, generated content,
tables beyond rows of text, SVG documents as blocks. Percent margins of outer
elements are not added up. `font-family` keeps only the first name
(embedded fonts were added on 2026-12-08: `Blocks.fonts` and `Run.font`). Of the old
HTML presentation attributes only `align`, `<font>` and MOBI's paragraph
`width` and `height` are read.
