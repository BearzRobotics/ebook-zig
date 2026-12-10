#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
# Downloads the public test corpus into tests/corpus/ (ignored by git). Sources
# and licenses are listed in tests/corpus/README.md.
#   tests/fetch-corpus.sh [gutenberg|idpf|w3c|epubcheck|daisy|libmobi ...]   (default: all)
# Needs rsync, curl, jq, git and zip. Re-running skips what is already there.
set -eu
corpus=$(cd "$(dirname "$0")/corpus" && pwd)
public=$corpus/public
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

get() { # URL FILE
  [ -s "$2" ] && return 0
  curl -fsSL --retry 3 -o "$2.part" "$1" && mv "$2.part" "$2"
}

# Zips an unpacked publication: `mimetype` first and stored, as OCF requires.
# -y stores symbolic links as links, so a repository cannot pull in local files.
pack() { # DIR OUTPUT
  (
    cd "$1"
    rm -f "$2"
    if [ -f mimetype ]; then zip -qXy0 "$2" mimetype; fi
    zip -qXyr9 "$2" . -x mimetype
  )
}

# Project Gutenberg: its mirror's rsync service, one connection. Files are
# regenerated monthly, so hashes change between runs on different dates.
gutenberg() {
  mkdir -p "$public/gutenberg"
  while read -r id _; do
    for f in "pg$id.epub" "pg$id-images-3.epub" "pg$id-images.mobi" "pg$id-images-kf8.mobi"; do
      echo "$id/$f"
    done
  done <"$corpus/gutenberg-ids.txt" >"$work/files"
  # 23: some books lack some formats.
  rsync -t --no-relative --max-size=40m --files-from="$work/files" \
    aleph.gutenberg.org::gutenberg-epub "$public/gutenberg/" || [ $? -eq 23 ]
}

# IDPF EPUB 3 samples, release 20230704.
idpf() {
  mkdir -p "$public/idpf"
  curl -fsS https://api.github.com/repos/IDPF/epub3-samples/releases/tags/20230704 |
    jq -r '.assets[] | select(.name | endswith(".epub")) | .browser_download_url' |
    while read -r url; do get "$url" "$public/idpf/${url##*/}"; done
}

# W3C EPUB 3.3 reading-system tests: one unpacked publication per directory.
w3c() {
  mkdir -p "$public/w3c-epub-tests"
  git clone -q --depth 1 https://github.com/w3c/epub-tests "$work/w3c"
  for d in "$work"/w3c/tests/*/; do
    [ -d "$d/META-INF" ] || continue
    pack "$d" "$public/w3c-epub-tests/$(basename "$d").epub"
  done
}

# EPUBCheck's test publications. Many are invalid on purpose.
epubcheck() {
  mkdir -p "$public/epubcheck"
  git -c advice.detachedHead=false clone -q --depth 1 --branch v5.4.0 https://github.com/w3c/epubcheck "$work/epubcheck"
  root=$work/epubcheck/src/test/resources
  find "$root" -type d -name META-INF | while read -r meta; do
    d=${meta%/META-INF}
    pack "$d" "$public/epubcheck/$(echo "${d#"$root"/}" | tr '/' '_').epub"
  done
  find "$root" -type f -name '*.epub' | while read -r f; do
    cp "$f" "$public/epubcheck/$(echo "${f#"$root"/}" | tr '/' '_')"
  done
}

# DAISY Consortium sample files.
daisy() {
  mkdir -p "$corpus/daisy"
  for p in 202toc-only/light-man.zip 202toc-only/mountains_skip.zip \
    3full-text-full-audio/1Brochure-DAISY-Consortium.zip \
    202full-text-full-audio/fire-safety.zip 202full-text-full-audio/gon-ruby-mp3.zip \
    202full-text-full-audio/frontpage-202-complete.zip 202full-text-full-audio/valentin-hauy.zip \
    202text-only/wipo-treaty-d202-text-only.zip 3full-text-full-audio/are-you-ready-z3986.zip \
    dtbook-xml/great-painters-dtbook-2005-3.zip epub/valentin-hauy.epub; do
    get "https://dl.daisy.org/samples/$p" "$corpus/daisy/${p##*/}"
  done
}

# Two of libmobi's test books: the same text compressed with HUFF/CDIC and not
# compressed. LGPL-3.0, so they are fetched and never committed.
libmobi() {
  mkdir -p "$public/libmobi"
  for f in sample-unicode-huffdic.mobi sample-unicode-uncompressed.mobi; do
    get "https://raw.githubusercontent.com/bfabiszewski/libmobi/906274205c11944b628da1c553b255acb1af7c55/tests/samples/$f" "$public/libmobi/$f"
  done
}

[ $# -gt 0 ] || set -- gutenberg idpf w3c epubcheck daisy libmobi
for source in "$@"; do
  echo "fetching $source"
  "$source"
done

(cd "$corpus" && find public daisy -type f ! -name SHA256SUMS ! -name '*.part' -print0 |
  LC_ALL=C sort -z | xargs -0 sha256sum >SHA256SUMS)
