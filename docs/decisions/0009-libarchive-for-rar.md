# 0009: libarchive to read CBR comics

Status: accepted by the maintainer, 2026-12-08.

## Context
CBR comics are RAR archives, usually with compressed pages. Decision 0002 said
to reconsider libarchive if a format needed RAR. The maintainer's 19 comics
are all RAR 4; 631 of their 657 pages are compressed.

## Decision
Vendor the part of libarchive 3.8.11 that reads RAR 4 and RAR 5
(`vendor/libarchive`), built by our own `build.zig` with a hand-written
`config.h`: no zlib or other libraries, no iconv, no disk or write code. The
upstream files are unmodified. `src/rar.zig` is the only user. ZIP stays with
`src/zip.zig`.

It is a build option, `-Dcbr`, on by default for Linux and off elsewhere
(`config.h` is written for Linux).

## Alternatives
- **unrar:** the official source, but its license forbids using it to recreate
  the compression method; not free software, and a poor fit with the LGPL.
- **A decompressor in Zig:** no C code, but a large job with more room for
  bugs than a library that has been attacked for years.
- **Not reading CBR:** leaves the maintainer's comics unread.

## Consequences
- With `-Dcbr` the library links libc and contains C code that parses
  untrusted input. Programs that must be pure Zig use `-Dcbr=false`.
- libarchive allocates with `malloc`, outside the caller's allocator and
  limits. Its RAR windows and PPMd model can take some hundreds of MiB.
- **libarchive ends the process** (`exit`) if some of its own small
  allocations fail. No `error.OutOfMemory` can come back from those.
- Its RAR 4 reader returns end-of-file before its own checksum test, so
  `src/rar.zig` reads the checksums from the file headers and checks them.
- Not read: encrypted entries, split volumes, solid RAR 4.
- Binaries must carry libarchive's BSD notices (`vendor/libarchive/COPYING`,
  and the University of California notice in `archive_entry.c`).
- A static C library (`-Dcapi`) is two files: `libebook_static.a` and
  `libebook_archive.a` (the shared library is `libebook.so`; the names differ
  so that `dep.artifact("ebook")` and `dep.artifact("ebook_static")` each
  name one library).
- Security fixes in libarchive reach users only when we update the copy.
