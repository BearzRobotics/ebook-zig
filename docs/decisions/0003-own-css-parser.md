# 0003: Our own CSS parser

Status: the maintainer decided CSS is parse-only (no cascade, no layout) and
asked for parsing to start; writing it here instead of using a library follows
from the comparison below and can be revisited.

## Context
EPUB needs style sheets read. SPEC §5.2 names LibCSS as a candidate; lexbor
also parses CSS.

## Decision
Write `src/css/` from CSS Syntax Level 3 §3–5: a tokenizer and a parser that
produce rules, declarations and component values.

## Alternatives
- **lexbor:** Apache-2.0, which with our license then (GPL-2.0-or-later, see 0008) makes the combined
  program effectively GPL-3. A large C dependency for a small part of it.
- **LibCSS (NetSurf):** does selection and computed style, which are out of
  scope here, and needs further NetSurf libraries. Worth evaluating if cascade
  is ever wanted. Not evaluated in detail.

## Consequences
- No selectors, property values or cascade: preludes and values are component
  values for a later layer to interpret.
- The syntax level never rejects input, so `Limits.max_css_bytes` and
  `max_css_depth` are the only failures.
- Conformance is checked with the CC0 css-parsing-tests, which follow an older
  draft; the differences handled are listed in `tests/css_conformance.zig`.
