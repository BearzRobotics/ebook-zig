#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception
# Downloads the public test corpus into tests/corpus/ (ignored by git). Sources
# and licenses are listed in tests/corpus/README.md.
#   tests/fetch-corpus.sh [gutenberg|idpf|w3c|epubcheck|daisy|libmobi|huffdic|
#                          comics|
#                          sevenz|daisy3|daisy3audio|fb2books ...]   (default: all)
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

# Two openly published dictionaries compressed with HUFF/CDIC.
huffdic() {
  d=$public/huffdic
  mkdir -p "$d"
  get "https://raw.githubusercontent.com/runehol/kindlearadict/b569430c57c7e984cb5210940ad71d724e0d541b/release/morphological_arabic_english_dict.mobi" "$d/morphological_arabic_english_dict.mobi"
  get "https://github.com/itayperl/lsj-kindle/releases/download/v1.0/lsj.prc" "$d/lsj.prc"
}

# A file of an Internet Archive item, one at a time with a pause. The name is
# percent-encoded by hand: these hold spaces, brackets and `&`.
ia() { # ITEM NAME DIRECTORY
  url=$(jq -rn --arg i "$1" --arg n "$2" '"https://archive.org/download/\($i)/\($n | split("/") | map(@uri) | join("/"))"')
  [ -s "$3/${2##*/}" ] || { get "$url" "$3/${2##*/}" && sleep 2; }
}

# Comics: public-domain scans, openly published webcomics, and two comics each
# offered by one uploader as CBR, CBZ (and CBT), to compare the readers.
comics() {
  d=$public/comics
  mkdir -p "$d"
  ia samandmax_webcomic 'clear & flat.cbt' "$d"
  ia samandmax_webcomic 'flat only.cbt' "$d"
  for e in cbr cbt cbz; do ia kipo_comic "jpg.$e" "$d"; done
  ia hank_test_item_2 manual.cbt "$d"
  for e in cbr cbz; do ia MiseryDepot "MiseryDepot2008papyrusComics.$e" "$d"; done
  ia mother-earth 'Mother Earth v02n04 (1907-06) (-covers Harvard DSR).cbr' "$d"
  ia spot-v-01n-02-1940-10.-country-press-darwination-mc-coy-ia 'Spot v01n02 1940-10.Country Press (Darwination-McCoy-IA).cbr' "$d"
  ia Top-notchMagazineFebruay1st1912 tn1912021.cbz "$d"
  for n in 01 02 03; do ia peppercarrot-en "peppercarrot_episode$n.cbz" "$d"; done
  # RAR 5.
  ia 14-poster-pinups '14 Poster_Pinups.cbr' "$d"
  ia art-deco-technicolor-poster-pinups-all-15-generations-david-mc-bride-web-p 'Art_Deco_Technicolor_Poster_Pinups_All_15_Generations_David_McBride_WebP.cbr' "$d"
  ia cagdas-sinema-1974 'Cagdas Sinema 1974 01 (Subat-Mart 1974).cbr' "$d"
  ia jef-morgan-burhan-yayinlari-1962 'Jef Morgan 001 - Burhan Yayinlari (22.10.1962).cbr' "$d"
  ia cocuk-alemi-resimli-masallar-1958 'Cocuk Alemi Haftalik Mecmua Resimli Masallar Serisi 001 - Aslan Basli Kral (15.02.1958).cbr' "$d"
  # These two keep their files in Git LFS.
  lfs=https://media.githubusercontent.com/media
  for f in bobby_make_believe_sample.cb7 bobby_make_believe_sample_dir.cb7; do
    get "$lfs/BriceCroix/cbx-converter/e94f9e572cf9065380fbc3f983345980f62a6bbf/tests/assets/$f" "$d/$f"
  done
  get "$lfs/frcooper/cbrXz/35fc2d5e58da5fc40a07ba68d1b28703f4a1cd38/tests/fixtures/testfile.cb7" "$d/testfile.cb7"
}

# py7zr's test archives (LGPL-2.1): every method and many ways of being broken.
sevenz() {
  mkdir -p "$public/sevenz"
  git clone -q --depth 1 https://github.com/miurahr/py7zr "$work/py7zr"
  find "$work/py7zr/tests/data" -maxdepth 1 -type f -name '*.7z' -exec cp {} "$public/sevenz/" \;
}

# DAISY 3 text books of public-domain works at the Internet Archive.
daisy3() {
  d=$public/daisy3
  mkdir -p "$d"
  ia ataleoftwocities00098gut old/2city12p_daisy.zip "$d"
  for p in mothersremedies17439gut:17439-doc thebrotherskaram28054gut:28054-pdf \
    simplesabotagefi26184gut:26184-images daemonologie25929gut:25929-pdf \
    relativitythespe30155gut:30155-doc thefoundationsof17384gut:17384-pdf; do
    ia "${p%:*}" "${p#*:}_daisy.zip" "$d"
  done
  for i in goodytwoshoes00newyiala meditationsofmar00marc newtonspmathema00newtrich \
    dictionaryhindus00shak toietmoi009014mbp; do
    ia "$i" "${i}_daisy.zip" "$d"
  done
}

# One directory of a GitHub repository at one commit, zipped as a book.
tree() { # REPOSITORY COMMIT DIRECTORY OUTPUT
  [ -s "$4" ] && return 0
  repo=$work/tree-${1##*/}
  [ -d "$repo" ] || {
    git init -q "$repo"
    git -C "$repo" remote add origin "https://github.com/$1"
    git -C "$repo" config core.sparseCheckout true
    git -C "$repo" fetch -q --depth 1 --filter=blob:none origin "$2"
  }
  printf '/%s/\n' "$3" | sed 's/ /\\ /g' >"$repo/.git/info/sparse-checkout"
  git -C "$repo" -c advice.detachedHead=false checkout -qf "$2"
  git -C "$repo" read-tree -mu HEAD
  pack "$repo/$3" "$4"
}

# DAISY 3 books with audio, from the test and sample folders of DAISY tools.
daisy3audio() {
  d=$public/daisy3audio
  mkdir -p "$d"
  c=654d9445b287267ca91549d3a9713b8f2f4f0bbc
  for b in great_painters mental_health; do
    tree daisy/pipeline1 $c "samples/input/dtb/z3986-2005/$b" "$d/$b.zip"
  done
  c=88d39392e9a3e10c1f55f1a82e5e7ea12b0b28b6
  tree daisy/pipeline-modules $c daisy3-to-daisy202/src/test/resources/Chimpanzee "$d/chimpanzee.zip"
  tree daisy/pipeline-modules $c daisy3-to-epub3/src/test/resources/input "$d/to-epub3-input.zip"
  tree daisy/pipeline-modules $c daisy202-to-daisy3/src/test/resources/daisy3/dontworrybehappy "$d/dontworrybehappy.zip"
  tree digital-preservation/PRONOM_Research a7122b99e8bb6eff914da0cb3e09eb084c689699 "Submissions/Complete/Daisy/Samples/DAISY3 Export" "$d/pronom-export.zip"
  tree howlshot/tts-talking-book 0cc3d68bab7905cc3f8e5977c51b6b057ee562cf sample/dtb "$d/tts-talking-book.zip"
}

# Whole FictionBook books: a calibre conversion and a long Russian magazine.
fb2books() {
  mkdir -p "$public/fb2books"
  gh=https://raw.githubusercontent.com
  get "$gh/jyliuu/rinky/01777153f7ce4da5458936eaf7653a6565dab79d/testdata/formats/alice-calibre.fb2" "$public/fb2books/alice-calibre.fb2"
  get "$gh/gr0grig/hacking_books_ru/d0821bed3c35d95d59b9e3906c5e891319d7e175/phrack/Phrack_RU_issue_004.fb2" "$public/fb2books/Phrack_RU_issue_004.fb2"
}

[ $# -gt 0 ] || set -- gutenberg idpf w3c epubcheck daisy libmobi huffdic comics sevenz daisy3 daisy3audio fb2books
for source in "$@"; do
  echo "fetching $source"
  "$source"
done

(cd "$corpus" && find public daisy -type f ! -name SHA256SUMS ! -name '*.part' -print0 |
  LC_ALL=C sort -z | xargs -0 sha256sum >SHA256SUMS)
