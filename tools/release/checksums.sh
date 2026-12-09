#!/bin/sh
# 配布物(macOS の .pkg，Windows の .msi，Linux の .deb・.rpm・Arch 向けの tar)の SHA-256 の一覧を，配布物の置き場所に SHA256SUMS.txt として書く．
# どれかの OS の配布物が無ければ止まる
# 使い方: tools/release/checksums.sh <配布物の置き場所>
set -eu
dist=$1
for pattern in '*.pkg' '*.msi' '*.deb' '*.rpm' '*.tar.zst'; do
  if [ -z "$(find "$dist" -maxdepth 1 -type f -name "$pattern")" ]; then
    echo "配布物($pattern)がありません: $dist" >&2
    exit 1
  fi
done
files=$(find "$dist" -maxdepth 1 -type f \( -name '*.pkg' -o -name '*.msi' -o -name '*.deb' -o -name '*.rpm' -o -name '*.tar.zst' \) -exec basename {} \; | sort)
# shellcheck disable=SC2086 # ファイル名に空白は無い(Hajime-IME-<バージョン>.pkg・.msi，hajime-ime_<バージョン>_amd64.deb など)
(cd "$dist" && sha256sum $files > SHA256SUMS.txt)
