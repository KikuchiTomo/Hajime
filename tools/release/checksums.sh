#!/bin/sh
# 配布物(macOS の .pkg，Windows の .msi，Linux の .deb・.rpm・Arch 向けの tar)の SHA-256 の一覧を，配布物の置き場所に SHA256SUMS.txt として書く．
# どれかの OS の配布物が無いか，名前に配れない文字があれば止まる．<バージョン> はリリース候補なら 0.5.0-rc1 の形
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
# 名前は配る Worker(apps/docs-site/worker/downloads.js)が配れる文字だけにする．deb と rpm のバージョンのリリース候補の「~」(0.5.0~rc1)は
# 名前に入れない(tools/linux/package.sh が 0.5.0-rc1 の名前にする)
for file in $files; do
  if ! printf '%s\n' "$file" | grep -Eqx '[A-Za-z0-9][A-Za-z0-9._-]*'; then
    echo "配布物の名前に使えない文字があります: $file" >&2
    exit 1
  fi
done
# shellcheck disable=SC2086 # ファイル名に空白は無い(Hajime-IME-<バージョン>.pkg・.msi，hajime-ime_<バージョン>_amd64.deb など．上で確かめた)
(cd "$dist" && sha256sum $files > SHA256SUMS.txt)
