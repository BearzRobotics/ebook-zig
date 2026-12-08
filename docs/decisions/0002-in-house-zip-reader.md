# 0002: A small in-house ZIP reader instead of libarchive

Status: accepted by the maintainer, on the condition that no target format needs more than ZIP. Checked: EPUB (OCF is ZIP), zipped DAISY (ZIP; unzipped DAISY is a directory, which needs a directory source, not an archive library), MOBI and AZW3 (Palm database records, not an archive). If a format ever needs another container, re-evaluate libarchive. CBR did: see 0009 (ZIP is unaffected).

## Context
EPUB's OCF container and zipped DAISY books are ZIP. SPEC §5.2 lists libarchive
as a candidate. Needs: random access to entries by name, strict bounds, no
extraction to disk. `std.zip` only extracts to a directory from a file reader;
it has no in-memory lookup or size limits.

## Decision
Write `src/zip.zig` (about 200 lines of logic) on `std.compress.flate`:
central directory as sole source of truth, local header cross-checked, declared
sizes checked against `Limits` before allocating, exact-size inflate, CRC-32
verified, unsafe names refused on read, duplicates rejected.

## Alternatives
- **libarchive:** mature and multi-format, but a large C dependency (many
  formats and optional libraries) for one container we need read-only, and
  its API owns its own memory model and extraction paths. Vendoring and
  auditing it costs more than the reader. Reconsider if a format needs
  RAR/7z/tar or encryption support.
- **std.zip:** does not fit (above).

## Consequences
- Unsupported, and reported rather than guessed: multi-disk, ZIP encryption,
  methods other than stored/deflate.
- ZIP64 (APPNOTE 6.3.10 §4.3.14–15, §4.5.3) was added after the first version,
  for publications over 4 GiB or 65 535 entries. A classic field must be
  all-ones or equal the ZIP64 value.
- Whole file must be in memory (`Limits.max_archive_bytes`, 2 GiB default).
  A streaming/`File.Reader` front end can be added without changing `Entry`.
- No compression-ratio limit: DEFLATE cannot exceed about 1032:1, so declared
  size limits and exact-size checking bound the work.
- Security review pending (SPEC §13); tests so far are synthetic plus random
  corruption.
