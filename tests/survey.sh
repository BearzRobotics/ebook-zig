#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
# Runs ebooksurvey over every publication under DIR and counts the words it
# prints. Nothing from the books themselves is printed.
#   tests/survey.sh DIR [EXT...]      (default extensions: epub mobi azw3)
# Needs `zig build` first. The corpus is never copied or modified.
set -eu
dir=${1:?usage: survey.sh DIR [EXT...]}
shift || true
exts=${*:-epub mobi azw3}
bin=$(dirname "$0")/../zig-out/bin/ebooksurvey
[ -x "$bin" ] || { echo "build first: zig build" >&2; exit 1; }
for e in $exts; do
  find "$dir" -type f -iname "*.$e" -print0 2>/dev/null || true
done | xargs -0 -n1 "$bin" | tr ' ' '\n' | grep -v '^$' | sort | uniq -c | sort -rn
