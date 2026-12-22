#!/bin/sh
# かな漢字変換の辞書に，予測に使う読みの索引(reading-index.bin)を足し，SHA256SUMS を書き直す．辞書の本文(louds/)を変えたら，配る前に必ずもう一度動かす．
# 索引は，アプリが索引の無い辞書で起動のあとに作るものと同じコード(ReadingIndex)で作る．同じ辞書からは同じ中身になる．
#
# 使い方: tools/dictionary/add_reading_index.sh <hajime-dictionary-<版>/Dictionary> [hajime-playground の場所(既定: core/.build/release/hajime-playground)]
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/../.." && pwd)
dictionary=${1:?"使い方: tools/dictionary/add_reading_index.sh <辞書のディレクトリ> [hajime-playground]"}
playground=${2:-"$root/core/.build/release/hajime-playground"}
name=reading-index.bin
[ -f "$dictionary/SHA256SUMS" ] || { echo "SHA256SUMS がありません: $dictionary" >&2; exit 1; }

"$playground" --write-reading-index "$dictionary"
sha=$(shasum -a 256 "$dictionary/$name" | awk '{ print $1 }')
work=$(mktemp "$dictionary/.sums.XXXXXX")
trap 'rm -f "$work"' EXIT
# 新しいファイルに書いて置き換える(元のファイルが，ほかの場所とハードリンクで共有されていても書き換えない)
{ awk -v name="$name" 'substr($0, 67) != name' "$dictionary/SHA256SUMS"; printf '%s  %s\n' "$sha" "$name"; } | sort -k 2 > "$work"
chmod 644 "$work"
mv "$work" "$dictionary/SHA256SUMS"
trap - EXIT
(cd "$dictionary" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "SHA256SUMS とファイルが合いません" >&2; exit 1; }
echo "足しました: $dictionary/$name"
echo "SHA256SUMS の SHA-256: $(shasum -a 256 "$dictionary/SHA256SUMS" | awk '{ print $1 }')"
