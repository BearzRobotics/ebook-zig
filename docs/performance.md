# Performance and memory

Measured 2026-12-07 with `ebookbench` (`examples/ebookbench.zig`), built with
`-Doptimize=ReleaseFast`, Zig 0.17.1, on an AMD Ryzen 5 7600X with 29 GiB of
memory under Linux. One run per file with the files already in the page cache;
these are not statistically careful benchmarks. Nothing has been optimized
against them.

Each cell is **median / 95th percentile / worst**. "Peak" is the most memory
live in the library's allocator during the step, not counting the file itself,
which the caller holds in memory. "Read" is every resource once, one at a time.

| Corpus (books) | File MiB | Open ms | Open peak MiB | Read all ms | Validate ms | Validate peak MiB |
|---|---|---|---|---|---|---|
| EPUB, Gutenberg (391) | 0.2 / 1.9 / 14 | 0.25 / 2.2 / 11 | 0.2 / 1.7 / 7 | 2 / 8 / 48 | 7 / 27 / 142 | 0.8 / 2.9 / 20 |
| EPUB, IDPF samples (45) | 1.3 / 17 / 30 | 0.14 / 1.6 / 12 | 0.1 / 1.1 / 8 | 9 / 106 / 130 | 8 / 64 / 584 | 0.5 / 3.7 / 16 |
| EPUB, private library (219) | 1.4 / 18 / 225 | 0.32 / 2.1 / 5 | 0.3 / 1.7 / 3 | 11 / 115 / 691 | 19 / 137 / 729 | 1.8 / 6.1 / 22 |
| MOBI 6, Gutenberg (195) | 0.5 / 5.6 / 14 | 3.6 / 14 / 74 | 2.4 / 11 / 57 | 0.2 / 3 / 6 | 4 / 14 / 74 | 2.4 / 11 / 57 |
| MOBI, private library (47) | 0.6 / 3.7 / 31 | 11 / 35 / 331 | 4.7 / 17 / 171 | 0.3 / 1.4 / 17 | 11 / 36 / 333 | 4.7 / 17 / 171 |
| AZW3/KF8, Gutenberg (195) | 0.5 / 5.7 / 14 | 1.8 / 8 / 43 | 2.6 / 11 / 53 | 0.2 / 3 / 6 | 2 / 8 / 45 | 2.6 / 11 / 53 |
| DAISY samples (9) | 10 / 576 / 576 | 2 / 138 / 138 | 0.3 / 12 / 12 | 58 / 3561 / 3561 | 4 / 270 / 270 | 0.3 / 13 / 13 |

Notes:

- AZW3 is reassembled, and MOBI 6 converted and cut into parts, at `open`, so
  their cost is there. Opening the largest MOBI takes up to 171 MiB. The MOBI
  rows were measured again after this changed, and their validation is basic
  checks only.
- Reading a DAISY audio book is mostly decompression and checksums of audio.
- Peak while reading is the size of the largest resource, plus the book's own
  structures.
- Not measured: playback timelines, the CSS parser alone, other platforms.

## Blocks

`Publication.blocks` over every spine document, built with
`-Doptimize=ReleaseSafe` (so not comparable with the table): about 6 ms a
document on average in the private library (19,773 documents, worst 0.6 s) and
11 ms for Gutenberg (16,474, worst 0.4 s). Each call reads and parses the
document's style sheets again; nothing is cached, and memory was not measured.
