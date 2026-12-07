# Dependencies

All dependencies are vendored under `vendor/` and pinned; no build step uses the
network (AGENT.md §11).

| Name | Purpose | License | Version | Location |
|---|---|---|---|---|
| xml-zig | XML parsing and writing (EPUB package/nav/NCX, XHTML as XML, SMIL, DAISY) | MIT | 0.3.0 (tag `v0.3.0`), commit `ad59dc5a9177b6def7fca7b2ce3b902dc9cddce4` (`vendor/xml-zig/VENDORED_REVISION`) | `vendor/xml-zig` (first-party, BearzRobotics) |
| css-parsing-tests | Test data only: CSS syntax conformance cases | CC0-1.0 | commit `203ce36` | `tests/css-parsing-tests` |
| Zig standard library | DEFLATE (`std.compress.flate`), hashing, `std.Io` | MIT (Zig) | 0.17.1 | toolchain |

Evaluated and not adopted for now: libarchive (decision 0002).
Candidates for later milestones (SPEC §5.2), none adopted: Hubbub, LibDOM,
LibCSS, FreeType, HarfBuzz, FriBidi, FFmpeg.

To update xml-zig: copy the new revision over `vendor/xml-zig` and change
`VENDORED_REVISION`; run `zig build test`.
