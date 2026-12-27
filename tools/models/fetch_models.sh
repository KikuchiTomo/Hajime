#!/bin/sh
# 自前のモデル nihongoKit と探索のデータを取得し，SHA-256 を確かめる．
# リポジトリには入れず，リポジトリの外に置く．
# 取得元とバージョンを変えるときは，core/Sources/HajimeEngine/NihongoKitModel.swift の値・tools/windows/fetch_models.ps1 を一緒に変える．
#
# 使い方: tools/models/fetch_models.sh [置き場所(既定: リポジトリの 1 つ上の models/)]
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
destination=${1:-"$root/../models"}
mkdir -p "$destination"

# 1 つのモデルを取って確かめる．取れないとき(止まっている，消えた)は，予備の取得元から取る．
# 予備の取得元が空なら，取れなかった時点で終わる
fetch() {
  file=$1 url=$2 mirror=$3 expected=$4
  if [ ! -f "$destination/$file" ]; then
    if ! curl -sL --fail -o "$destination/$file.download" "$url"; then
      [ -n "$mirror" ] || { echo "取得できませんでした: $file" >&2; exit 1; }
      echo "取得元から取れなかったので，予備の取得元から取ります: $file" >&2
      curl -sL --fail -o "$destination/$file.download" "$mirror"
    fi
    mv "$destination/$file.download" "$destination/$file"
  fi
  actual=$(shasum -a 256 "$destination/$file" | awk '{ print $1 }')
  if [ "$actual" != "$expected" ]; then
    echo "SHA-256 が一致しません．ファイルを消します: $file $actual" >&2
    rm -f "$destination/$file"
    exit 1
  fi
  echo "確かめました: $destination/$file"
}

# 自前のモデル nihongoKit(Hajime IME のために一から学習した，かな漢字変換の文字ごとのモデル．THIRD_PARTY_NOTICES.md)．
# 自作の推論エンジンで動かし，変換の候補を選び直す．Hajime の Releases にだけ置くので，予備の取得元は無い
fetch "nihongoKit-matsu-mv6e-Q4_K_M.gguf" \
  "https://github.com/KikuchiTomo/Hajime/releases/download/models%2FnihongoKit-matsu-mv6e/nihongoKit-matsu-mv6e-Q4_K_M.gguf" \
  "" \
  "05574a37e6bba7a2723d01c360234384b018d7d77d81a2ad480220598077773d"
# 探索のデータと並べ直しの重み(取得元とハッシュは search-tables.tsv)
"$root/tools/models/fetch_search_tables.sh" "$destination"
