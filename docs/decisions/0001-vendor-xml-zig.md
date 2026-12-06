# 0001: XML through vendored xml-zig, behind one module

Status: proposed (Milestone 1); not yet reviewed by the maintainer.

## Context
SPEC §5.1 and AGENT.md §4 require evaluating xml-zig before any other XML
dependency. xml-zig 0.2.0 is a first-party XML 1.0 pull parser and DOM on
`std.Io`, with limits for depth, token, tag and input size; it never expands
declared entities; it supports namespaces, DOCTYPE skipping and writing.
dksearch already consumes it as `vendor/xml-zig` with a path dependency.

## Decision
Copy xml-zig into `vendor/xml-zig` (pinned by `VENDORED_REVISION`) and depend on
it by path, as dksearch does. All use goes through `src/xmldoc.zig`, which maps
`Limits` to xml-zig options and its errors to `Code.xml_malformed` /
`Code.limit_xml`.

## Alternatives
- Git/URL dependency: rejected, builds must work offline.
- A second parser: forbidden by SPEC §5.1 without justification; none exists.

## Consequences
- XHTML is read as XML only. Real-world EPUB content that is not well-formed
  XML needs the HTML parser of Milestone 2; that is not decided here.
- Features missing from xml-zig, as found (2026-12-06): surveying 219 EPUBs and
  8 DAISY books with every XML-like file parsed by xml-zig 0.2.0 as it was
  found two gaps, both added upstream by the maintainer's decision and released
  as xml-zig 0.3.0 (its decision 0002): `windows-1252` input encoding (2
  DAISY documents) and the XHTML 1.0 named entities as the opt-in
  `xml.entities.xhtml` (12 books). Until the release, ebook-zig converted the
  encoding and carried its own entity table; both were deleted on re-vendoring.
  After 0.3.0 the same survey finds no XML failure in the library.
- Considered and not needed on the evidence: other legacy encodings, an HTML
  (non-XML) parser. The latter remains a Milestone 2 question for content
  documents that are not well-formed XML; none occurred in the survey.
