#!/bin/sh
# リリースの SHA256SUMS.txt から，Homebrew(cask)・winget・Scoop・AUR のマニフェストを作る．
# 通信はしない．SHA256SUMS.txt は先に手元に置く(gh release download v0.4.4 -p SHA256SUMS.txt -D <置き場所>)．
# 作ったものを外へ送る手順は含まない(tools/release/package-managers/README.md)．
#
# 使い方: tools/release/package-managers/render.sh <バージョン> <SHA256SUMS.txt のある場所> <出力の場所> [--product-code {GUID}] [--release-date YYYY-MM-DD]
#   --product-code  その版の .msi の ProductCode(winget に入れる．無ければ省く．wingetcreate update が .msi から読む)
#   --release-date  リリースの日付(winget の ReleaseDate．無ければ省く)
# 配布物がその版の SHA256SUMS.txt に無い登録先は，作らずに知らせる(例: Linux の tar は，Linux の配布物を載せた版から)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
[ $# -ge 3 ] || { sed -n '2,10p' "$0" >&2; exit 2; }
version=$1
sums=$2/SHA256SUMS.txt
out=$3
shift 3
product_code=
release_date=
while [ $# -gt 0 ]; do
  case $1 in
    --product-code) product_code=${2:?}; shift 2 ;;
    --release-date) release_date=${2:?}; shift 2 ;;
    *) echo "知らない引数: $1" >&2; exit 2 ;;
  esac
done
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "バージョンは X.Y.Z にしてください: $version" >&2; exit 1; }
[ -f "$sums" ] || { echo "SHA256SUMS.txt がありません: $sums" >&2; exit 1; }
if [ -n "$product_code" ]; then
  printf '%s\n' "$product_code" | grep -Eq '^\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}$' || { echo "ProductCode は {GUID} の形にしてください: $product_code" >&2; exit 1; }
fi
if [ -n "$release_date" ]; then
  printf '%s\n' "$release_date" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || { echo "日付は YYYY-MM-DD にしてください: $release_date" >&2; exit 1; }
fi

pkg_name="Hajime-IME-$version.pkg"
msi_name="Hajime-IME-$version.msi"
tar_name="hajime-ime-$version-linux-x86_64.tar.zst"

# SHA256SUMS.txt から，ファイル名に合う行のハッシュを出す．無ければ何も出さない
hash_of() {
  awk -v name="$1" '$2 == name || $2 == "*" name { print tolower($1); exit }' "$sums"
}
pkg_sha=$(hash_of "$pkg_name")
msi_sha=$(hash_of "$msi_name")
tar_sha=$(hash_of "$tar_name")
for h in "$pkg_sha" "$msi_sha" "$tar_sha"; do
  [ -z "$h" ] || printf '%s\n' "$h" | grep -Eq '^[0-9a-f]{64}$' || { echo "SHA-256 の形が正しくありません: $h" >&2; exit 1; }
done

# @名前@ を値に置き換える．値に / & \ を含まない前提(バージョン・16 進数・日付・GUID)
fill() {
  sed -e "s/@VERSION@/$version/g" -e "s/@PKG_SHA256@/$pkg_sha/g" -e "s/@MSI_SHA256@/$msi_sha/g" \
      -e "s/@MSI_SHA256_UPPER@/$(printf '%s' "$msi_sha" | tr 'a-f' 'A-F')/g" -e "s/@SHA256@/$tar_sha/g" "$1"
}

mkdir -p "$out"
made=
skipped=

if [ -n "$pkg_sha" ]; then
  mkdir -p "$out/homebrew"
  fill "$here/templates/homebrew/hajime-ime.rb.in" > "$out/homebrew/hajime-ime.rb"
  made="$made homebrew"
else
  skipped="$skipped homebrew($pkg_name)"
fi

if [ -n "$msi_sha" ]; then
  mkdir -p "$out/scoop" "$out/winget/$version"
  fill "$here/templates/scoop/hajime-ime.json.in" > "$out/scoop/hajime-ime.json"
  python3 -I -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$out/scoop/hajime-ime.json"
  for template in "$here"/templates/winget/*.in; do
    name=$(basename "$template" .in)
    fill "$template" | {
      if [ -n "$product_code" ]; then sed "s/@PRODUCT_CODE_LINE@/  ProductCode: '$product_code'/"; else sed '/@PRODUCT_CODE_LINE@/d'; fi
    } | {
      if [ -n "$release_date" ]; then sed "s/@RELEASE_DATE_LINE@/ReleaseDate: $release_date/"; else sed '/@RELEASE_DATE_LINE@/d'; fi
    } > "$out/winget/$version/$name"
  done
  made="$made scoop winget"
else
  skipped="$skipped scoop($msi_name) winget($msi_name)"
fi

if [ -n "$tar_sha" ]; then
  mkdir -p "$out/aur"
  fill "$root/apps/linux/packaging/arch/PKGBUILD.in" > "$out/aur/PKGBUILD"
  # .SRCINFO は makepkg が PKGBUILD から作る(AUR は .SRCINFO を見て一覧を作る)．makepkg は root では動かない
  if command -v makepkg >/dev/null 2>&1; then
    (cd "$out/aur" && makepkg --printsrcinfo > .SRCINFO)
  else
    echo "makepkg が無いので .SRCINFO は作っていません．Arch Linux で $out/aur に入り，makepkg --printsrcinfo > .SRCINFO を動かしてください" >&2
  fi
  made="$made aur"
else
  skipped="$skipped aur($tar_name)"
fi

echo "作りました:${made:- なし}"
if [ -n "$skipped" ]; then echo "作らなかった(SHA256SUMS.txt に配布物が無い):$skipped"; fi
[ -n "$made" ] || exit 1
