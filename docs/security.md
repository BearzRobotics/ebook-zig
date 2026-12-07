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
CSS size and depth, package entries and references per document. Lower them for
a server or a small device. Internal bounds, not configurable: 1024 bytes per
resolved path, 32 steps of manifest fallback, 131,072 index entries and
268 million HUFF/CDIC steps in a MOBI book, 1,048,576 playback segments,
1,000 validation findings, and for one document's blocks: 64 style sheets of
16 MiB together, 20,000 selectors, 20 million steps of selector matching (after
which the book's rules stop applying) and 512 levels of elements.

Under the default limits a hostile file can still cost hundreds of megabytes of
memory and several seconds. A 64 KB archive that asks for the same large entry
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

## Fuzzing

- Randomized tests run with `zig build test` (ZIP, MOBI, markup, CSS).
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

HUFF/CDIC and KF8 font records are only covered by constructed data: no real
sample was available.

## Reporting

Report problems to the maintainer privately if they can crash or hang an
application that opens a downloaded book.
