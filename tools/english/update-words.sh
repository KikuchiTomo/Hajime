#!/bin/sh
# 英単語のデータ(data/english/english-words.txt)を作り直す．英語の語彙のデータベース SCOWL を取ってきてハッシュを確かめ，
# SCOWL の道具で size の段階ごとに語の一覧を出して，tools/english/words.py でデータのファイルにする．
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
# 語が初めて入る size を見分ける段階(SCOWL の size のうち，size までのもの)
levels="10 20 35 40 50 55 60"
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
(cd "$work/scowl" && make >/dev/null 2>&1)
# 語ごとに初めて入る size を求めるので，size までの段階ごとに一覧を出す(この版では 10 と 20 は 0 語)
lists=""
for level in $levels; do
    (cd "$work/scowl" && ./scowl word-list "$level" "$spellings" 1 2>/dev/null > "$work/words-$level.txt")
    lists="$lists $level=$work/words-$level.txt"
done

# shellcheck disable=SC2086
python3 -I "$root/tools/english/words.py" "$version" "$size" "$spellings" "$root/data/english/english-words.txt" $lists
echo "書きました: data/english/english-words.txt"
