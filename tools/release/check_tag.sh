#!/bin/sh
# リリースのタグからバージョンを読み，リポジトリに書いた macOS と Windows のバージョンがどちらも同じかを確かめる．
# リリースノートにする CHANGELOG.md の節(「## v0.5.0-rc1 (日付)」など)があるかも確かめる．
#
# タグは正式版の vX.Y.Z(v0.5.0)か，リリース候補の vX.Y.Z-rcN(v0.5.0-rc1．N は 1 から)．
# リリース候補もふつうの版と同じく，アプリの「更新を確認」で全員に勧める(tools/release/upload_downloads.sh)．
#
# 出力は GitHub Actions の出力の形:
#   version=0.5.0-rc1   バージョン(タグから v を除いたもの)
#   number=0.5.0        数字だけのバージョン(macOS の CFBundleShortVersionString・MSI の Version・配布物のフォルダ v<数字>/)
#   label=rc1           リリース候補の印(正式版は空)
#   rc=true             リリース候補か(true か false)
#   tag=v0.5.0-rc1
# 使い方: tools/release/check_tag.sh <タグ>
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
tag=${1:-}
version=${tag#v}
# grep は行ごとに見るので，2 行にしたタグ(v0.5.0-rc1 と次の行)を通さないよう，1 行であることも確かめる
if [ "$tag" = "$version" ] || [ "$(printf '%s\n' "$version" | wc -l)" -ne 1 ] || ! printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?'; then
  echo "タグは vX.Y.Z か vX.Y.Z-rcN(N は 1 から)にしてください: $tag" >&2
  exit 1
fi
for platform in macos windows; do
  written=$("$root/tools/release/version.sh" "$platform")
  if [ "$written" != "$version" ]; then
    echo "タグのバージョン($version)と，リポジトリに書いた $platform のバージョン($written)が違います．tools/release/bump_version.sh で上げてからタグを付けてください" >&2
    exit 1
  fi
done
if ! python3 -I "$root/tools/release/changelog.py" section "$version" > /dev/null; then
  echo "CHANGELOG.md に v$version の節がありません．tools/release/bump_version.sh で上げると「未リリース」が移ります" >&2
  exit 1
fi
number=${version%%-*}
case "$version" in
  *-*) label=${version#*-} rc=true ;;
  *) label="" rc=false ;;
esac
printf 'version=%s\nnumber=%s\nlabel=%s\nrc=%s\ntag=%s\n' "$version" "$number" "$label" "$rc" "$tag"
