# 0008: License

Status: decided by the maintainer, 2026-12-07.

LGPL-2.1-or-later with a static linking exception, replacing GPL-2.0-or-later.
Releases up to 0.1.0-rc.4 stay under the GPL.

The wording of the exception is the OCaml project's, with the names changed,
under its SPDX identifier `OCaml-LGPL-linking-exception`. A program may link the
library statically, which is how Zig builds, and ship under its own terms
without clause 6 of the LGPL; changes to the library stay under the LGPL.

All first-party history has one author, BearzRobotics. Vendored xml-zig stays
MIT and the Unicode tables stay under Unicode-3.0.

Reviewed by the maintainer, 2026-12-07: keep the exception wording, and keep the
parts that relied on GPL projects. Those are Adobe font deobfuscation, written
from calibre's source (`src/formats/epub/obfuscation.zig`), and MOBI/AZW3
reading, which follows how calibre and KindleUnpack describe those undocumented
formats.
