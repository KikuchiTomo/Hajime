#!/bin/sh
# 漢字のパレットのデータ(data/palette/kanji.tsv)を作り直す．Unicode の漢字のデータベース(Unihan)を取ってきてハッシュを確かめ，
# tools/palette/kanji.py でデータのファイルにする．部首の字と名前の読みは tools/palette/radicals.txt に書く．
# バージョンを上げるときは version と sha256 を書き換え，差分を PR にする．
#
# 使い方: tools/palette/update-kanji.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
version="18.0.0"
sha256="4c93ea9c1f636451729a840978f1667a53886af37ba854fdcce109721c63d43e"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl -sL --fail -o "$work/Unihan.zip" "https://www.unicode.org/Public/$version/ucd/Unihan.zip"
if command -v sha256sum >/dev/null 2>&1; then
    echo "$sha256  $work/Unihan.zip" | sha256sum -c - >/dev/null
else
    echo "$sha256  $work/Unihan.zip" | shasum -a 256 -c - >/dev/null
fi

mkdir -p "$root/data/palette"
python3 -I "$root/tools/palette/kanji.py" "$work/Unihan.zip" "$root/tools/palette/radicals.txt" "$version" "$root/data/palette/kanji.tsv"
echo "書きました: data/palette/kanji.tsv"
