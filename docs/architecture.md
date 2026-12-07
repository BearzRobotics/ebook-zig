# Architecture (as built)

Only what exists is described here; the plan is in `ai/SPEC.md`.

```
 publication bytes ([]const u8, borrowed)
        |
        v
  detect.zig ---- zip.zig (Archive: central directory, bounded inflate)
        |                |
        |                v
        |          entry bytes (owned by caller)
        |                |
        |                v
        |          xmldoc.zig ---- vendor/xml-zig
        v
  future: formats/{epub,daisy,mobi,azw3}  ->  common publication model
```

| File | Role |
|---|---|
| `src/root.zig` | Public surface; re-exports. |
| `src/smil.zig` | SMIL in its three book dialects. |
| `src/playback.zig` | `Timeline` and `Player`: text/audio synchronization without an audio device. |
| `src/formats/mobi/index.zig` | `INDX` records: contents, skeletons, fragments, guide. |
| `src/formats/mobi/kf8.zig` | AZW3: reassembly, links, fonts. |
| `src/publication.zig` | `Publication`: one view of any supported format (decision 0004), built on the format modules. |
| `src/limits.zig` | `Limits`: every resource bound, with defaults. |
| `src/diagnostics.zig` | `Error`, `Code` (stable ids `EBZ-...`), `Category` (SPEC §7), `Diagnostic` (fixed size, no allocation). |
| `src/zip.zig` | Read-only ZIP over an in-memory file. Rejects unsafe names on read, duplicate names on open. |
| `src/xmldoc.zig` | The only place that calls xml-zig; maps limits and errors. |
| `src/detect.zig` | Format detection (claims, not validity). |
| `src/css/{tokenizer,parser}.zig` | CSS syntax: tokens, then rules, declarations and component values. Format-independent. |
| `src/css/references.zig` | `@import` and `url()` targets of a parse result. |
| `src/formats/epub/ocf.zig` | `mimetype` status, `container.xml` rootfiles, optional META-INF files. |
| `src/formats/epub/package.zig` | OPF: metadata, manifest, spine, guide; `resolveHref`. Keeps what the file says, including dangling references. |
| `src/formats/epub/nav.zig` | Nav document and NCX into one `Node` tree. |
| `src/formats/epub/encryption.zig` | Classifies `encryption.xml` entries (font obfuscation vs. protected). |
| `src/formats/epub/obfuscation.zig` | Undoes IDPF and Adobe font obfuscation. |
| `src/formats/epub/content.zig` | XHTML/SVG content documents: tree, outgoing references, plain text, fixed-layout page size. |
| `src/formats/epub/rendering.zig` | Layout, orientation and spread requested for each spine item. |
| `src/formats/epub/accessibility.zig` | Declared accessibility metadata. |
| `src/formats/epub/epub.zig` | `Epub`: owns archive, container and package; `readItem`. |
| `src/formats/daisy/{ncc,smil,book}.zig` | DAISY 2.02: NCC, SMIL (clock values, par/text/audio), `Book` over a ZIP with case-insensitive resource lookup. |
| `src/formats/mobi/palmdb.zig` | PDB record table. |
| `src/formats/mobi/mobi.zig` | MOBI headers, EXTH, PalmDOC text, `xhtml()`, `image()`. |
| `src/formats/mobi/huffcdic.zig` | HUFF/CDIC text decompression (compression 17480), bounded depth and work. |
| `src/formats/mobi/markup.zig` | MOBI HTML-like markup to well-formed XHTML, with repair counts. |
| `examples/ebooksurvey.zig`, `tests/survey.sh` | Counts-only survey of a library of real books. |

## Conventions

- **Ownership:** an `Archive` borrows the file bytes (they must outlive it) and
  owns its entry table. `Archive.read` returns memory owned by the caller.
- **Errors:** a Zig error says what class of failure; the optional
  `*Diagnostic` says which stable `Code`, which resource, and where.
- **Limits:** checked before allocating, against sizes a header *declares*, and
  again against what decoding actually produces.
- **I/O:** the core takes bytes or `std.Io.Reader`; it does no file or network
  access. Reading the file is the caller's job.

Format-specific parsing lives in `src/formats/<name>/`, separate from the
common model (SPEC §4.2–4.3), which does not exist yet. EPUB, DAISY 2.02 and (partly) MOBI have modules.
