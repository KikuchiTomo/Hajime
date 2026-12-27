#!/bin/sh
# 自作のかな漢字変換のエンジンの辞書(hajime-converter-dictionary．Mozc を土台にした HJCD と索引)を取得し，SHA-256 を確かめて展開する．リポジトリの外に置く．
# 版とハッシュは fetch_converter_dictionary.ps1・core/Sources/HajimeEngine/BundledDictionary.swift(自作のエンジンの版)・tools/linux/stage.sh と同じ値にする．
#
# 使い方: tools/dictionary/fetch_converter_dictionary.sh [置き場所(既定: リポジトリの 1 つ上の models/)]
# 置き場所の hajime-converter-dictionary-<版>/Dictionary に展開する
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
destination=${1:-"$root/../models"}
version="0.7.0"
# https://github.com/KikuchiTomo/Hajime の Releases(先行版)
url="https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fhajime-converter-dictionary-$version/hajime-converter-dictionary-$version.tar.gz"
expected="b12d95dfd8accc72f319dbdb0938e9f70e8279af00a591ef450a815b8392e54e"
# 展開した Dictionary/SHA256SUMS の SHA-256(BundledDictionary.expectedManifestSHA256 の自作のエンジンの値と同じ)
manifest="47220f5df8506bdb9c9ad631b06f473a9fc8ea4a8c18418ce132714099cf9b03"

directory="$destination/hajime-converter-dictionary-$version"
if [ -f "$directory/Dictionary/SHA256SUMS" ] && echo "$manifest  $directory/Dictionary/SHA256SUMS" | shasum -a 256 -c - >/dev/null 2>&1 \
  && (cd "$directory/Dictionary" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1); then
  echo "確かめました: $directory/Dictionary"
  exit 0
fi
mkdir -p "$destination"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -sL --fail -o "$work/dictionary.tar.gz" "$url"
echo "$expected  $work/dictionary.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "自作のエンジンの辞書の SHA-256 が一致しません" >&2; exit 1; }
tar -xzf "$work/dictionary.tar.gz" -C "$work"
extracted="$work/hajime-converter-dictionary-$version"
echo "$manifest  $extracted/Dictionary/SHA256SUMS" | shasum -a 256 -c - >/dev/null || { echo "自作のエンジンの辞書の一覧の SHA-256 が一致しません" >&2; exit 1; }
(cd "$extracted/Dictionary" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "自作のエンジンの辞書のファイルの SHA-256 が一覧と一致しません" >&2; exit 1; }
rm -rf "$directory"
mv "$extracted" "$directory"
echo "確かめました: $directory/Dictionary"
