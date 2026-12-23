#!/bin/sh
# かな漢字変換の辞書の本文(louds/・cb/・p/ の約 2 万のファイル)を 1 つのファイル(dictionary.pack)にまとめ，配る形の辞書のディレクトリを作る．
# 辞書の本文を作り，索引を足した(add_reading_index.sh)あと，配る前の最後に動かす．元の辞書は書き換えない．
# 道具は，まとめたものを引いた結果が元の辞書のすべてのノードと一致することを確かめてから書く．同じ辞書からは同じ中身になる．
#
# 使い方: tools/dictionary/pack.sh <元の Dictionary> <作る Dictionary> [hajime-playground の場所(既定: core/.build/release/hajime-playground)]
set -eu
export LC_ALL=C
usage="使い方: tools/dictionary/pack.sh <元の Dictionary> <作る Dictionary> [hajime-playground]"
root=$(cd "$(dirname "$0")/../.." && pwd)
source=${1:?"$usage"}
output=${2:?"$usage"}
playground=${3:-"$root/core/.build/release/hajime-playground"}
[ -f "$source/louds/charID.chid" ] || { echo "辞書の本文がありません: $source" >&2; exit 1; }
# まとめたあとは索引を作れない(作るには louds/ が要る)
for index in reading-index.bin surface-index.bin; do
  [ -f "$source/$index" ] || { echo "索引($index)がありません．先に tools/dictionary/add_reading_index.sh を動かしてください" >&2; exit 1; }
done
[ ! -e "$output" ] || { echo "もうあります: $output" >&2; exit 1; }
(cd "$source" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "元の辞書の SHA256SUMS とファイルが合いません" >&2; exit 1; }

mkdir -p "$output"
"$playground" --pack-dictionary "$source" --output "$output/dictionary.pack"
for file in "$source"/*; do
  if [ -f "$file" ] && [ "$(basename "$file")" != SHA256SUMS ]; then cp "$file" "$output/"; fi
done
(cd "$output" && find . -type f ! -name SHA256SUMS | sed 's|^\./||' | sort | while IFS= read -r file; do shasum -a 256 "$file"; done > SHA256SUMS)
chmod 644 "$output"/*
echo "作りました: $output"
echo "SHA256SUMS の SHA-256: $(shasum -a 256 "$output/SHA256SUMS" | awk '{ print $1 }')"
