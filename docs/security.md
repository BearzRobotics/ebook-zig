# Security

Publications are untrusted input. This says what is bounded, how that was
tested and what is left. It is not a guarantee.

## What the library does and does not do

- Takes bytes; no network access. It reads files only through
  `openDirectory`, which does not follow symbolic links or leave the directory.
- Never writes files, runs scripts or fetches remote resources. A remote
  reference is reported, not followed.
- Refuses archive names that could leave the publication (`..`, absolute,
  backslash, drive letters).
- Does not expand XML entities declared in a DTD, or fetch external ones.
- Does not circumvent DRM.

An application that extracts resources to disk, renders XHTML in a browser
engine or follows links takes on risks the library does not address.

## Limits

`Limits` (`src/limits.zig`) sets the bounds a caller can change: file size,
archive entries, size per resource, total decompression, XML depth and size,
CSS size, depth and parser memory (128 MiB), package entries and references per
document, and playback segments per timeline (262,144; the largest of 29 real
DAISY books has 28,273). Lower them for
a server or a small device. Internal bounds, not configurable: 1024 bytes per
resolved path, 32 steps of manifest fallback, 131,072 index entries and
268 million HUFF/CDIC steps in a MOBI book,
1,000 validation findings, and for one document's blocks: 64 style sheets of
2 MiB together (the most found in a real book was 291 KB), no more linked
sheets once 8 MiB have been read, 20,000 selectors, 20 million steps of
selector matching (after which the book's rules stop applying; the work of
reading rules, `:empty`, `@container` preludes and `var()` values is counted
in them), 4,096 component values for a `var()` value (counted as a tree, as
parts of it are shared), 262,144 units for all the custom properties of a
document (a unit is a value, or sixteen bytes of text), 256 bytes for a font
family name and 512 levels of elements. The declarations a rule comes to
(`all` is some three hundred) count against the parser memory above, and a rule
that would go over it is dropped. A sheet over a bound styles nothing. The text that style sheets generate
(`content`) is 256 KiB for a document, charged before it is made, and its scratch
memory is given back at the end of each element; a marker is 256 bytes.

Under the default limits a hostile file can still cost hundreds of megabytes of
memory and several seconds. Building the timeline of a 31 MB SMIL (about
100 KB zipped, a million `par`s) took about 3 s of CPU and 1.2 GB beyond what
`open` needed, nearly all of it parsing the SMIL (the XML tree is some 35 times
its size, bounded by `max_xml_bytes`); the timeline keeps at most
`max_timeline_segments` segments, and the end of each structure is found in
time linear in the segments, not in segments times nesting depth. A 64 KB archive that asks for the same large entry
repeatedly runs for about nine seconds before the 4 GiB decompression limit
stops it. That limit covers `open`, validation and timelines; afterwards each
`read` is bounded by itself, so an application decides how often to ask.

## Review of 2026-12-07

A separate model-run review of `src/` (not a human audit) found no reachable
panic, out-of-bounds access or unbounded recursion, and 16 ways to waste memory
or time, six with proof-of-concept files. All 16 were changed;
`src/hardening_test.zig` covers some, and the proof-of-concept files were run
again afterwards. Not reviewed: `vendor/xml-zig`, Zig's `std.compress.flate`,
32-bit targets, file system races under `openDirectory`.

## Review of blocks and styling, 2026-12-07

A second model-run review, of the code added since the first. It found no panic,
out-of-bounds access, race or leak in the library. It did find files of a few KB
that cost gigabytes of memory or minutes in `blocks`, and an anchor that could
point past the end of `text`. These were fixed, with tests, and its files now
each finish within a second and 140 MB. It did not measure MOBI conversion at
open, or run KF8 or DAISY through `blocks`.

Ids and link fragments (`Anchor.id`, `Note.id`, `Target.fragment`) are given as
the book wrote them, so that they match each other. The `Target.fragment` of
an EPUB's contents, landmarks and collections has its percent escapes decoded
(so it equals the id it names); that of `Publication.resolve` is as written in
the link. They can hold control characters: do not show them to a user
unfiltered.

## Review of MOBI, AZW3 and DAISY, 2026-12-07

A third model-run review, of what the second left out. No crash, out-of-bounds
access or leak reachable from a file. Small files could cost minutes (timeline
building, a DAISY 3 spine naming one file, MOBI index tags) or gigabytes (MOBI
conversion, shared contents labels). Fixed: tag lists are worked out once per
container, DAISY 3 lists are bounded, a MOBI index may define 256 tags, a tag
may have 256 attributes, and MOBI text is bounded by `Limits.max_mobi_text`
(64 MiB; converting that much can still take about 1.1 GB). Entries of an
index may point into one string record at many places, so the labels of one
table of contents may add up to 8 MiB, each entry counted for itself; labels
past that are left out and the book reports an index problem. That bound is
by reading the code, not measured.

Still expensive: an XHTML document of nothing but elements costs the XML tree
and the block list many times its size (16 MiB of `<br>` took about 1 GB),
bounded only by `max_xml_bytes`.

## FictionBook and comics, 2026-12-08

Not separately reviewed. FictionBook input is bounded by `max_xml_bytes` and
the XML depth; sections, pictures and contents entries by
`max_package_entries`. It is tested with allocation failures and random byte
changes. CBZ archives go through the ZIP reader and its limits.

## CB7 and CBT, 2026-12-10

Not separately reviewed. The 7z, LZMA and tar readers are Zig (decision 0011).
Entry and folder counts follow `max_archive_entries`; headers are at most
64 MiB; a file, and the LZMA window, at most `max_entry_bytes`; what one read
decompresses at most `max_inflated_bytes`; what is kept of solid blocks at
most `max_solid_cache`. Tested with cut and changed files, changed headers with
right checksums, random input to the decoders and allocation failures. A read
of a solid block can cost as much time as decompressing the whole block.

Changed after a model-run audit of the containers, 2026-12-11: a 7z file
property that costs memory for every file (empty streams, names) may come once,
a folder has at most 64 coders and streams, and all folders together at most
`4 * max_archive_entries` coders; a folder of coders in a graph (BCJ2) counts
every stage against `max_inflated_bytes`, since it is decoded whole. The ZIP
central directory must hold exactly the entries the end record counts and end
where the end record begins, so that two readers see the same entries.

## More 7z methods and compressed tar, 2026-12-11

Not separately reviewed. BZip2 holds one table of 3.6 MB; PPMd the model
memory the archive asks for, refused beyond `max_entry_bytes`; a folder with
filters other than one Delta holds every stage, together at most twice
`max_entry_bytes`; a compressed tar is held unpacked while open, at most
`max_unpacked_tar`. The PPMd model is a translation of C that keeps links as
offsets; it is bounds-checked in Debug and ReleaseSafe builds only. Tested with
changed, cut and random data and allocation failures. gzip and Zstandard are
the standard library's decoders. What an XZ file says about its size does not
set the memory used to look into it: `Limits.max_unpacked_tar` bounds it, also
for detection (the audit found a 10 KB XZ file that said 2^40 bytes, with a
4 GiB dictionary, making detection allocate 4 GiB). A gzip file of several members
is read to its end; bytes after a member that are no member are left, as
`gzip` leaves them. Sparse tar files are left out, not read as their map.

## CBR and libarchive, 2026-12-08

C code now parses untrusted input when built with `-Dcbr` (decision 0009).
Only the RAR 4 and RAR 5 readers are registered, with no filters, from memory;
nothing is written to disk. Entry count, name length and unpacked size follow
`Limits`; memory libarchive takes itself does not (a RAR 4 PPMd model up to
256 MiB, a RAR 5 window up to 64 MiB for every read, which opens the archive
again), and it calls `exit` if some of its allocations fail. libarchive is
built in the optimize mode of the build, so what Zig does about undefined
behaviour in C code (checks in Debug and ReleaseSafe by default) follows it.

The file headers are also read in `src/rar.zig`, with bounds checks, beside
libarchive: the CRC-32 of each file is checked on `read` (libarchive does not
check it for RAR 4, nor for a stored RAR 5 file), and RAR 4 names in WinRAR's
Unicode form are decoded there, which does not depend on the locale of the
process. A header is used only if its unpacked size is the one libarchive
listed.

Checked once: the 131 RAR files of libarchive's own test suite, many of them
hostile, gave no crash through `src/rar.zig`, and no finding from
AddressSanitizer and UBSan on the vendored sources; random damage to the
smaller ones, eight processes for four minutes, found nothing. This is no
substitute for libarchive's updates.

## Fuzzing

- Randomized tests run with `zig build test` (ZIP, MOBI, markup, CSS).
- `src/fuzz_test.zig` generates well-formed documents and style sheets for
  `blocks`. `zig build test` tries 400; 200,000 were run once on 2026-12-07.
  `zig build test --fuzz -Doptimize=ReleaseSafe` searches guided by coverage
  (the default debug build gives no coverage with Zig 0.17.1). About
  509,000 inputs ran on 2026-12-07 without a failure; new coverage had nearly
  stopped appearing, so more would need a richer generator.
- `ebookfuzz` (`examples/ebookfuzz.zig`) damages real publications and runs
  validation, reading, blocks and playback on them, checking for leaks; build it with
  `-Doptimize=ReleaseSafe`. It is not coverage-guided.

On 2026-12-07, after the fixes above, it ran about 4.4 million damaged inputs
made from 19 small public books (EPUB, DAISY, MOBI 6 and KF8) with no crash,
panic or leak; the slowest input took 0.3 s with the machine loaded. Large
books, CSS-heavy books and the private library were not seeds.

After blocks and styling were added (not part of the review above), 40,000
inputs from 37 small public books, none of them DAISY, ran without a crash or
leak.

KF8 font records are covered only by constructed data. HUFF/CDIC has three real
books, none of them hostile.

## Reporting

Report problems to the maintainer privately if they can crash or hang an
application that opens a downloaded book.
