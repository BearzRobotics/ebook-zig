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
- Not read: encryption in 7z; sparse tar files (GNU's old format and pax's),
  since pictures have no holes: they are left out and the entries after them
  are still read. A name written again in a tar archive is its last file.
- Bounds beyond the entry limits (added 2026-12-11 after an audit): each 7z
  file property that costs memory per file may come once, a folder has at
  most 64 coders and streams (7-Zip's own bound), all folders together at most
  `4 * max_archive_entries` coders, and a graph folder counts every stage
  against `max_inflated_bytes`. The XZ window is bounded by
  `max_unpacked_tar`, never by what the file says.
- The x86 branch converter is tested against vectors written by 7-Zip 26.00;
  a version that shifted its mask too early passed every earlier test.
- A page of a solid block needs everything before it. A read far into a block
  decompresses the whole block and keeps it, up to `Limits.max_solid_cache`.
