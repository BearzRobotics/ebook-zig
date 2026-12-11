# 0010: Saved positions are quoted text

Status: accepted by the maintainer, 2026-12-08 (the work; the design is ours).

## Context
Positions are byte offsets into `Blocks.text`, which a new version of the
library may change: spacing, how a MOBI book is cut into parts, which half of
a combined file is read. dkde saves a reading position and will want
highlights.

## Decision
`ebook.position`: a `Point` keeps the document's path and index, the offset
and the text length, and up to 32 characters on each side without white space
and soft hyphens. `resolve` looks for both sides together, in the saved
document first and then outward; then for one side; and failing that gives the
same fraction of the way through, saying which of the three it did. A point is
saved as one line of text beginning `ebz1;`. A highlight is two points. Comic
pages are kept by the picture's name.

## Alternatives
- **Anchors and offsets:** many MOBI books have no useful ids, and a changed
  offset after an anchor goes unnoticed.
- **EPUB CFI:** a path through one EPUB document's elements; the block list
  does not keep that tree, and it says nothing for the other formats.
- **W3C EPUB Annotations 1.0** (Working Draft of 15 October 2026): EPUB only,
  and its text positions count the document's `textContent`, which the block
  list is not. Its sections on selectors have no text quote selector. Look
  again when it settles, as a format to exchange annotations in.

The idea of quoting the surroundings is the `TextQuoteSelector` of the Web
Annotation Data Model; the saved form is not that model.

## Consequences
- A saved point holds a few dozen characters of the book.
- Finding a point that has gone parses every document: on 268 real books a
  median of 64 ms and at most 1.3 s. Do it away from the user interface.
- A passage repeated word for word is told apart only by its place.
- In the C interface since 2026-12-11 (`ebz_text`, `ebz_position_save`,
  `ebz_position_resolve`).
- Exchange with other readers (2026-12-11): `quote` and `fromQuote` give and
  take the `TextQuoteSelector` of the Web Annotation Data Model (§4.2.4) as
  three strings; the library does not read or write the JSON. A quote has no
  offset, so nothing approximate is returned and of two identical passages the
  first is taken. The quoted words themselves must be in the book: the text
  before and after only chooses between places, and a quote whose words are
  missing is not found, even if both its sides are.

## Checked
Points made from the text rc.5 gives, resolved with the code of this
decision, all came out `exact` and on the same words: 3,930 in 268 books of
the maintainer's, 11,483 in 781 from Project Gutenberg, and 1,796 in 136 from
MobileRead, 6 of which are now read from their KF8 half instead.

## Generated text
Since 2026-12-08, text that style sheets add (`::before`, `::after`, quotation
marks) is left out of what a position records and matches, so that it does not
move when the library learns more CSS. Positions made from rc.5's text were all
still found on the same words (3930 of 3930, private library).
