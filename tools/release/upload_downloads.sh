#!/bin/sh
# 作った配布物を Cloudflare R2 に置き，https://haji.men/download/ から配布する(apps/docs-site/worker/downloads.js)．
# バージョンのフォルダ(v<バージョン>/)に配布物と SHA256SUMS.txt を置いてから，最新のバージョン(latest.json)を書き換える．
# latest.json はアプリの「更新を確認」も読む(https://haji.men/download/latest.json)．配布物の場所と SHA-256，
# CHANGELOG.md の新しい節(更新を勧めるときに変更点として出す)を書く
# 使い方: tools/release/upload_downloads.sh <バージョン> <配布物の置き場所>
#   バージョンは 0.5.0 か 0.5.0-rc1(tools/release/check_tag.sh の version)
#
# リリース候補(0.5.0-rc1)もふつうの版と同じく latest.json に書き，アプリの「更新を確認」で全員に勧める．
# 配布済みの 0.4.x のアプリが読めるよう，次のようにする:
#   - "version" はいつも数字だけ(0.5.0)．0.4.x は X.Y.Z しか読めず，読めなければ更新を見つけない．候補の印は "label": "rc1" に分ける
#     (0.4.x は知らない鍵を無視する．新しいアプリは (数字, 印) で比べ，label の無いものを正式版とする)
#   - 配布物は数字のフォルダ v0.5.0/ に置き，名前に印を入れる(Hajime-IME-0.5.0-rc1.msi)．0.4.x はフォルダの版が "version" と
#     同じときだけ取り，配る Worker(apps/docs-site/worker/downloads.js)も v<数字>/<名前> しか配らない．正式版 0.5.0 の配布物も
#     同じフォルダに並ぶが，名前が違うので重ならない
#   - 同じフォルダで名前の重なる SHA256SUMS.txt と PKGBUILD は，候補では SHA256SUMS-0.5.0-rc1.txt・PKGBUILD-0.5.0-rc1 の名前で置く
#     (バージョンのフォルダの中身は，あとから変えない決まりで，ずっと覚えさせている)
#   - releases の候補の節も "version" は数字にし，"label" を足す(changelog.py recent)．0.4.x では v0.5.0 の変更点として見える
# 正式版の latest.json は前と同じ形のまま(label を書かない)
# R2 の S3 互換 API に AWS CLI で送る．AWS_ACCESS_KEY_ID と AWS_SECRET_ACCESS_KEY(このバケットだけに書ける R2 のアクセスキー)と
# CLOUDFLARE_ACCOUNT_ID が要る
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
version=$1
dist=$(cd "$2" && pwd)
if [ "$(printf '%s\n' "$version" | wc -l)" -ne 1 ] || ! printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?'; then
  echo "バージョンは X.Y.Z か X.Y.Z-rcN にしてください: $version" >&2
  exit 1
fi
number=${version%%-*}
case "$version" in *-*) label=${version#*-} ;; *) label="" ;; esac
site="$root/apps/docs-site"
# latest.json に載せる変更点の数(古いバージョンから上げる人にも，飛ばしたバージョンの変更点を見せる)
recent_releases=10
# バケットの名前は Worker の設定(wrangler.jsonc の r2_buckets)と同じものを使う
bucket=$(sed -n 's/^ *"bucket_name": *"\([^"]*\)".*/\1/p' "$site/wrangler.jsonc")
if [ -z "$bucket" ] || [ "$(printf '%s\n' "$bucket" | wc -l | tr -d ' ')" -ne 1 ]; then
  echo "wrangler.jsonc から R2 のバケットを 1 つに決められません" >&2
  exit 1
fi

endpoint="https://${CLOUDFLARE_ACCOUNT_ID:?CLOUDFLARE_ACCOUNT_ID が要ります}.r2.cloudflarestorage.com"
put() {
  aws s3api put-object --endpoint-url "$endpoint" --region auto \
    --bucket "$bucket" --key "$1" --body "$2" --content-type "$3" --output text --query ETag > /dev/null
}

"$root/tools/release/checksums.sh" "$dist"
pkg=$(find "$dist" -maxdepth 1 -type f -name '*.pkg')
msi=$(find "$dist" -maxdepth 1 -type f -name '*.msi')
deb=$(find "$dist" -maxdepth 1 -type f -name '*.deb')
rpm=$(find "$dist" -maxdepth 1 -type f -name '*.rpm')
tar=$(find "$dist" -maxdepth 1 -type f -name '*.tar.zst')
for file in "$pkg" "$msi" "$deb" "$rpm" "$tar" "$dist/PKGBUILD" "$dist/SHA256SUMS.txt"; do
  if [ ! -f "$file" ] || [ "$(printf '%s\n' "$file" | wc -l | tr -d ' ')" -ne 1 ]; then
    echo "配布物がそろっていません: $dist" >&2
    exit 1
  fi
done
folder="v$number"
# 名前が配布物ごとに違わないものは，候補ではバージョンを付けて，同じフォルダの正式版と重ならないようにする
if [ -n "$label" ]; then
  sums_key="$folder/SHA256SUMS-$version.txt" pkgbuild_key="$folder/PKGBUILD-$version"
else
  sums_key="$folder/SHA256SUMS.txt" pkgbuild_key="$folder/PKGBUILD"
fi
for file in "$pkg" "$msi" "$deb" "$rpm" "$tar"; do
  case "$(basename "$file")" in
    # 正式版 0.5.0 で候補の Hajime-IME-0.5.0-rc1.msi を，rc1 で rc10 を取り違えない
    *"$version".* | *"$version"_* | *"$version"-[!r]*) ;;
    *) echo "配布物の名前にバージョン($version)がありません: $(basename "$file")" >&2; exit 1 ;;
  esac
done
put "$folder/$(basename "$pkg")" "$pkg" application/octet-stream
put "$folder/$(basename "$msi")" "$msi" application/x-msi
put "$folder/$(basename "$deb")" "$deb" application/vnd.debian.binary-package
put "$folder/$(basename "$rpm")" "$rpm" application/x-rpm
put "$folder/$(basename "$tar")" "$tar" application/zstd
put "$pkgbuild_key" "$dist/PKGBUILD" "text/plain; charset=utf-8"
put "$sums_key" "$dist/SHA256SUMS.txt" "text/plain; charset=utf-8"

# 配布物をすべて置いてから最新のバージョンを切り替える(途中で失敗しても，前のバージョンへの転送が残る)
latest="$dist/latest.json"
digest() { (cd "$dist" && sha256sum "$(basename "$1")" | cut -d ' ' -f 1); }
releases=$(python3 -I "$root/tools/release/changelog.py" recent "$version" "$recent_releases")
jq -n --arg version "$number" --arg label "$label" \
  --arg macos "$folder/$(basename "$pkg")" --arg windows "$folder/$(basename "$msi")" \
  --arg deb "$folder/$(basename "$deb")" --arg rpm "$folder/$(basename "$rpm")" --arg tar "$folder/$(basename "$tar")" \
  --arg macos_sha256 "$(digest "$pkg")" --arg windows_sha256 "$(digest "$msi")" \
  --arg deb_sha256 "$(digest "$deb")" --arg rpm_sha256 "$(digest "$rpm")" --arg tar_sha256 "$(digest "$tar")" \
  --argjson releases "$releases" \
  '{version: $version}
    + (if $label == "" then {} else {label: $label} end)
    + {
    files: {macos: $macos, windows: $windows, "linux-deb": $deb, "linux-rpm": $rpm, "linux-tar": $tar},
    sha256: {macos: $macos_sha256, windows: $windows_sha256, "linux-deb": $deb_sha256, "linux-rpm": $rpm_sha256, "linux-tar": $tar_sha256},
    releases: $releases}' \
  > "$latest"
put latest.json "$latest" application/json
echo "置きました: https://haji.men/download/$folder/"
