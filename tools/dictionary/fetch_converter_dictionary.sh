#!/bin/sh
# 自作のかな漢字変換のエンジンの辞書(HJCD．hajime-dictionary を詰め直したもの)を取得し，SHA-256 を確かめて展開する．リポジトリの外に置く．
# 版とハッシュを変えるときは，tools/linux/stage.sh の既定の置き場所も一緒に変える．
#
# 使い方: tools/dictionary/fetch_converter_dictionary.sh [置き場所(既定: リポジトリの 1 つ上の models/)]
# 置き場所の hajime-converter-dictionary-<版>/dictionary.hjcd に展開する
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
destination=${1:-"$root/../models"}
version="0.6.2"
# https://github.com/KikuchiTomo/Hajime の Releases(先行版)
url="https://github.com/KikuchiTomo/Hajime/releases/download/models%2Fhajime-converter-dictionary-$version-hjcd2/hajime-converter-dictionary-$version.tar.gz"
expected="bb543bfca2455ed05548778df2b9ced43760b06e9ef8caa84bdaae7779682fa7"
# 展開した dictionary.hjcd の SHA-256
dictionary="8689ca05ef638b29e7132e4dd632d881d8274fee5836fe47315aaf967093950a"

directory="$destination/hajime-converter-dictionary-$version"
if [ -f "$directory/dictionary.hjcd" ] && echo "$dictionary  $directory/dictionary.hjcd" | shasum -a 256 -c - >/dev/null 2>&1; then
  echo "確かめました: $directory/dictionary.hjcd"
  exit 0
fi
mkdir -p "$destination"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -sL --fail -o "$work/dictionary.tar.gz" "$url"
echo "$expected  $work/dictionary.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "自作のエンジンの辞書の SHA-256 が一致しません" >&2; exit 1; }
tar -xzf "$work/dictionary.tar.gz" -C "$work"
echo "$dictionary  $work/hajime-converter-dictionary-$version/dictionary.hjcd" | shasum -a 256 -c - >/dev/null \
  || { echo "自作のエンジンの辞書(dictionary.hjcd)の SHA-256 が一致しません" >&2; exit 1; }
rm -rf "$directory"
mv "$work/hajime-converter-dictionary-$version" "$directory"
echo "確かめました: $directory/dictionary.hjcd"
