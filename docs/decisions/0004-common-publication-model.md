# 0004: A common publication model

Status: accepted by the maintainer, 2026-12-06, with the proposed answers.

## Problem
SPEC §4.3 asks for one representation of a publication. Today `Epub`,
`daisy.Book` and `Mobi` have unrelated APIs, so an application must be written
three times, and DAISY 3 and KF8 would add more.

## Proposal

`src/publication.zig`, on top of the format modules, which do not change.

```
Publication.open(gpa, bytes, limits, diag)      detects the format
  format          epub | daisy_2_02 | mobi | azw3
  source          the Epub, Book or Mobi itself, for everything format-specific
  metadata        titles, contributors {name, role, file_as}, languages,
                  identifier, publisher, date, description, subjects, rights,
                  accessibility claims
  resources[]     {path, media_type}
  sections[]      reading order: {document: ?resource, overlay: ?resource,
                  linear}
  toc, page_list, landmarks
                  tree of {label, target: ?{resource, fragment, section},
                  children}
read(gpa, resource, diag)   the bytes, with font obfuscation undone
```

- **Built once at open:** metadata, resource list, reading order, navigation.
  They are small. **Read on demand:** resource bytes.
- **Ownership:** like the format types, it borrows `bytes`. Its strings are in
  one arena; `deinit` frees that and the format object.
- **Nothing is lost:** whatever the model does not carry is reachable through
  `source`.
- **Absent is empty:** a format that has no page list gives an empty one.
- **Errors:** a broken table of contents does not fail `open`; the tree is
  empty and the diagnostic is kept on the publication. A broken container or
  package still fails.

### How each format maps

| | EPUB | DAISY 2.02 | MOBI |
|---|---|---|---|
| Section | spine item: `document`, plus its media overlay | one SMIL file: `overlay`, plus the text document it names, if any | the single converted XHTML document |
| Contents | nav document or NCX | NCC headings, nested by level | empty until INDX is read |
| Page list | nav or NCX | NCC page numbers | empty |
| Landmarks | nav landmarks or guide | empty | guide |
| Resources | manifest | files in the archive | the XHTML and the image records |

A section holds both a document and an overlay because an audio-only DAISY
book has no document and most EPUBs have no overlay. SMIL stays the unit of
DAISY reading order, since that is the order it is played in.

MOBI is converted to XHTML when read, not at `open`, so opening a large book
stays cheap.

AZW3 would be listed but limited: until KF8 reassembly exists (roadmap stage 5)
its single document is not the book's real structure.

## Alternatives
- **No model; callers switch on the format.** Simplest, and nothing to
  maintain, but it is what SPEC §4.3 rules out.
- **An interface of lookup functions, nothing built up front.** Avoids the
  copies at open, but every format needs iterator code and callers handle
  errors on each step. Worth it only if open time or memory measures badly.
- **Convert everything to one EPUB-like document model.** Loses format detail,
  which SPEC §4.3 forbids.

## Costs
- Metadata and navigation are held twice (format object and model). For a large
  book this is on the order of its table of contents, not its content. Not
  measured.
- A change to a format type can require a change here.

## Not included
Writing or converting publications; a directory (unzipped) source, which DAISY
needs later and can be added under `open` without changing the model; audio
playback.

## Decided
1. Built up front, not lookup functions.
2. Reading order is `{document, overlay}`.
3. A broken table of contents is tolerated and its diagnostic kept.

## Found while implementing (2026-12-06)
- MOBI landmarks come from the `guide` in the text itself. `Mobi.head`
  decompresses only the records up to `<body` (16 at most) to read it.
- A resource has a `local` flag: a manifest item that is remote or unsafe is
  listed with its reference as written and cannot be read.
- A contributor has a `creator` flag, since many books give no role code.
- DAISY reading order is taken from the NCC; `master.smil` is not read.
- The converted text is not cached; each `read` converts again.
- AZW3 (2026-12-07): KF8 is reassembled at `open`, because the reading order
  and the targets of its contents are only known then. If that fails the book
  is read as one MOBI document and `problem` says why.
- For 0.1.0-rc.2 (2026-12-07): a MOBI book is converted at `open` after all, and
  cut into parts at its page breaks (and between blocks where those are far
  apart), because one document of tens of megabytes is unusable and the reading
  order has to be known at `open`. Opening costs more: up to 1.7 s for the
  largest book tried. `cover` and `resolve` were added.
