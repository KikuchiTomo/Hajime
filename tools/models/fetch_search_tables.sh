#!/bin/sh
# 探索のデータと並べ直しの重み(R-25)を取得して，大きさと SHA-256 を確かめる．ファイルの名前・大きさ・ハッシュ・取得元は search-tables.tsv にある．
# 取得元がまだ無い(source が「-」)あいだは，HAJIME_SEARCH_TABLES_SOURCE に手元の置き場所を渡したときだけ写す．
# 使い方: fetch_search_tables.sh <models/ の場所>              取得して <models/>/hajime-search-tables/ に置く
#         fetch_search_tables.sh --install <models/ の場所> <入れる先>  置いたものを配布物の中へ写す(1 つも無く，取得元も無ければ何もしない)
set -eu
list=$(cd "$(dirname "$0")" && pwd)/search-tables.tsv
install=
if [ "${1:-}" = --install ]; then install=${3:?"入れる先を渡してください"}; shift; fi
store=${1:?"models/ の場所を渡してください"}/hajime-search-tables
tab=$(printf '\t')
source=$(awk -F"$tab" '$1 == "source" { print $2 }' "$list")
files() { grep -v "^#\|^source$tab" "$list"; }

# 大きさと SHA-256 が一覧と合うか
verify() {
  [ "$(wc -c < "$1" | tr -d ' ')" = "$2" ] && [ "$(shasum -a 256 "$1" | awk '{ print $1 }')" = "$3" ]
}

if [ -n "$install" ]; then
  if [ "$source" = - ] && [ ! -d "$store" ]; then
    echo "探索のデータは入れません(取得元がまだ無く，手元にもありません)"
    exit 0
  fi
  mkdir -p "$install"
  files | while IFS="$tab" read -r kind name size sha; do
    verify "$store/$name" "$size" "$sha" || { echo "探索のデータが無いか，一覧と合いません: $name" >&2; exit 1; }
    cp -fL "$store/$name" "$install/$name"
  done
  echo "探索のデータを入れました: $install"
  exit 0
fi

local_source=${HAJIME_SEARCH_TABLES_SOURCE:-}
if [ "$source" = - ] && [ -z "$local_source" ]; then
  echo "探索のデータは取得しません(取得元がまだありません)"
  exit 0
fi
mkdir -p "$store"
files | while IFS="$tab" read -r kind name size sha; do
  if [ ! -f "$store/$name" ]; then
    if [ -n "$local_source" ]; then cp -L "$local_source/$name" "$store/$name.download"
    else curl -sL --fail -o "$store/$name.download" "$source/$name" || { echo "取得できませんでした: $name" >&2; exit 1; }
    fi
    mv "$store/$name.download" "$store/$name"
  fi
  if ! verify "$store/$name" "$size" "$sha"; then
    echo "大きさか SHA-256 が一致しません．ファイルを消します: $name" >&2
    rm -f "$store/$name"
    exit 1
  fi
  echo "確かめました: $store/$name"
done
