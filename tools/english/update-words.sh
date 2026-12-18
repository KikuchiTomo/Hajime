#!/bin/sh
# 英単語のデータ(data/english/english-words.txt)を作り直す．英語の語彙のデータベース SCOWL を取ってきてハッシュを確かめ，
# SCOWL の道具で語の一覧を出して，tools/english/words.py でデータのファイルにする．
# バージョンを上げるときは version と sha256 を書き換え，差分を PR にする．
# 要るもの: python3，sqlite3，make
#
# 使い方: tools/english/update-words.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
version="2026.02.25"
sha256="74e7cc3e9e03e609c1c74bb7e8862fcd988cdd64768dcbee4611581b7e633852"
# 語彙の大きさ(SCOWL の size)．60 は Hunspell の標準の英語の辞書と同じ
size=60
# 綴りの種類．A はアメリカ，B はイギリス(-ise)，Z はイギリス(-ize)
spellings="A,B,Z"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl -sL --fail -o "$work/scowl.tar.gz" "https://github.com/en-wl/wordlist/archive/refs/tags/rel-$version.tar.gz"
if command -v sha256sum >/dev/null 2>&1; then
    echo "$sha256  $work/scowl.tar.gz" | sha256sum -c - >/dev/null
else
    echo "$sha256  $work/scowl.tar.gz" | shasum -a 256 -c - >/dev/null
fi
mkdir "$work/scowl"
tar -xzf "$work/scowl.tar.gz" -C "$work/scowl" --strip-components=1
(cd "$work/scowl" && make >/dev/null 2>&1 && ./scowl word-list "$size" "$spellings" 1 2>/dev/null > "$work/words.txt")

python3 -I "$root/tools/english/words.py" "$work/words.txt" "$version" "$size" "$spellings" "$root/data/english/english-words.txt"
echo "書きました: data/english/english-words.txt"
