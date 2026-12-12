#!/bin/sh
# 作った配布物を Cloudflare R2 に置き，https://haji.men/download/ から配布する(apps/docs-site/worker/downloads.js)．
# バージョンのフォルダ(v<バージョン>/)に配布物と SHA256SUMS.txt を置いてから，最新のバージョン(latest.json)を書き換える．
# latest.json はアプリの「更新を確認」も読む(https://haji.men/download/latest.json)．配布物の場所と SHA-256，
# CHANGELOG.md の新しい節(更新を勧めるときに変更点として出す)を書く
# 使い方: tools/release/upload_downloads.sh <バージョン> <配布物の置き場所>
# R2 の S3 互換 API に AWS CLI で送る．AWS_ACCESS_KEY_ID と AWS_SECRET_ACCESS_KEY(このバケットだけに書ける R2 のアクセスキー)と
# CLOUDFLARE_ACCOUNT_ID が要る
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
version=$1
dist=$(cd "$2" && pwd)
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
folder="v$version"
put "$folder/$(basename "$pkg")" "$pkg" application/octet-stream
put "$folder/$(basename "$msi")" "$msi" application/x-msi
put "$folder/$(basename "$deb")" "$deb" application/vnd.debian.binary-package
put "$folder/$(basename "$rpm")" "$rpm" application/x-rpm
put "$folder/$(basename "$tar")" "$tar" application/zstd
put "$folder/PKGBUILD" "$dist/PKGBUILD" "text/plain; charset=utf-8"
put "$folder/SHA256SUMS.txt" "$dist/SHA256SUMS.txt" "text/plain; charset=utf-8"

# 配布物をすべて置いてから最新のバージョンを切り替える(途中で失敗しても，前のバージョンへの転送が残る)
latest="$dist/latest.json"
digest() { (cd "$dist" && sha256sum "$(basename "$1")" | cut -d ' ' -f 1); }
releases=$(python3 -I "$root/tools/release/changelog.py" recent "$version" "$recent_releases")
jq -n --arg version "$version" \
  --arg macos "$folder/$(basename "$pkg")" --arg windows "$folder/$(basename "$msi")" \
  --arg deb "$folder/$(basename "$deb")" --arg rpm "$folder/$(basename "$rpm")" --arg tar "$folder/$(basename "$tar")" \
  --arg macos_sha256 "$(digest "$pkg")" --arg windows_sha256 "$(digest "$msi")" \
  --arg deb_sha256 "$(digest "$deb")" --arg rpm_sha256 "$(digest "$rpm")" --arg tar_sha256 "$(digest "$tar")" \
  --argjson releases "$releases" \
  '{version: $version,
    files: {macos: $macos, windows: $windows, "linux-deb": $deb, "linux-rpm": $rpm, "linux-tar": $tar},
    sha256: {macos: $macos_sha256, windows: $windows_sha256, "linux-deb": $deb_sha256, "linux-rpm": $rpm_sha256, "linux-tar": $tar_sha256},
    releases: $releases}' \
  > "$latest"
put latest.json "$latest" application/json
echo "置きました: https://haji.men/download/$folder/"
