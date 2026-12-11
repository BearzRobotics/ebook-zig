# 0011: our own 7z, LZMA and tar readers

Status: made while adding CB7 and CBT at the maintainer's request, 2026-12-10;
not separately reviewed by the maintainer.

## Context
CB7 comics are 7z archives, which by default compress with LZMA2 into "solid"
blocks. CBT comics are tar archives.

## Decision
`src/sevenz.zig`, `src/lzma.zig` and `src/tar.zig`, in Zig, written from
`7zFormat.txt` and `Methods.txt` (7-Zip), the LZMA specification (LZMA SDK,
public domain) and POSIX `pax`. No C code and no build option: CB7 and CBT are
read on every target.

## Alternatives
- **libarchive's 7z and tar readers:** its 7z reader needs liblzma, which
  would have to be vendored too, as more C parsing untrusted input.
- **The standard library's LZMA:** in Zig 0.17.1, `std.compress.lzma` panics
  once its output is longer than the dictionary (tried with a 4 KiB
  dictionary and 20,000 bytes), and `std.compress.lzma2` keeps the whole
  output in memory.

## Consequences
- The decoders allocate with the caller's allocator, within `Limits`.
- BZip2, PPMd, the BCJ converters, BCJ2 and compressed tar were added
  2026-12-11: `bzip2.zig` from the format as commonly described, `ppmd.zig`
  and `filters.zig` translated from `Ppmd7.c`, `Ppmd7Dec.c`, `Bra.c`,
  `Bra86.c` and `Bcj2.c` of the LZMA SDK (their headers say public domain),
  and the XZ container in `compressed.zig`.
- Not read: encryption in 7z; sparse tar files, since pictures have no holes
  to leave out.
- A page of a solid block needs everything before it. A read far into a block
  decompresses the whole block and keeps it, up to `Limits.max_solid_cache`.
