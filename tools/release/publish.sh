#!/bin/sh
# 作った macOS・Windows・Linux の配布物を，GitHub の 1 つのリリースに置く．配布物の SHA-256 の一覧(SHA256SUMS.txt)も一緒に置く．
# 説明は，CHANGELOG.md のそのバージョンの節(変更点)，前のリリースのタグからマージした PR の一覧(GitHub が作る What's Changed．畳んでおく)，
# コントリビューター(その間のコミットの作者．ボットを除く)をメンションした一覧にする．
# 使い方: tools/release/publish.sh <タグ> <バージョン> <配布物の置き場所>
#   タグとバージョンは tools/release/check_tag.sh の tag と version(v0.5.0-rc1 と 0.5.0-rc1，正式版は v0.5.0 と 0.5.0)
# リリース候補も prerelease にせず，最新のリリース(--latest)にする．利用者の決定で，リリース候補もふつうの版と同じく全員に勧めるため．
# prerelease にすると releases/latest が前の正式版のままになり，アプリの「ダウンロードページを開く」・Linux の「更新を確認」
# (DefaultSettings.latestReleaseURL)・公式サイトのダウンロードのボタン(apps/docs-site の latest-release.html)が前の版を指す
# GH_TOKEN が要る(GitHub Actions の github.token)
set -eu
tag=$1
version=$2
dist=$3
root="$(cd "$(dirname "$0")/../.." && pwd)"
"$(dirname "$0")/checksums.sh" "$dist"
# Linux は .deb・.rpm と，Arch 向けの tar とそれを入れる PKGBUILD
files=$(find "$dist" -maxdepth 1 -type f \( -name '*.pkg' -o -name '*.msi' -o -name '*.deb' -o -name '*.rpm' -o -name '*.tar.zst' -o -name 'PKGBUILD' \) | sort)
repository=${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}
# 前のタグ．sort -V は v0.5.0-rc1 を v0.5.0 より後ろに並べるので使わず，(X, Y, Z, 正式版か, 候補の番号)の数で並べる．
# 正式版は同じ X.Y.Z の候補より後ろ(v0.4.22 < v0.5.0-rc1 < v0.5.0-rc2 < v0.5.0)．形の違うタグは数えない
previous=$(git ls-remote --tags --refs origin 'refs/tags/v*' | sed 's|.*refs/tags/||' | "$root/tools/release/sort_tags.sh" | awk -v tag="$tag" '$0 == tag { print last; exit } { last = $0 }')
if [ -n "$previous" ]; then
  logins=$(gh api --paginate "repos/$repository/compare/$previous...$tag" --jq '.commits[].author.login // empty')
  changes=$(gh api "repos/$repository/releases/generate-notes" -f tag_name="$tag" -f previous_tag_name="$previous" --jq .body)
else
  logins=$(gh api --paginate "repos/$repository/commits?sha=$tag" --jq '.[].author.login // empty')
  changes=$(gh api "repos/$repository/releases/generate-notes" -f tag_name="$tag" --jq .body)
fi
mentions=$(printf '%s\n' "$logins" | grep -v '\[bot\]$' | grep -v '^$' | sort -u | sed 's/^/@/' | paste -sd ' ' -)
section=$(python3 -I "$root/tools/release/changelog.py" section "$version")
notes=$(printf '%s\n\n<details>\n<summary>マージした PR</summary>\n\n%s\n\n</details>\n' "$section" "$changes")
if [ -n "$mentions" ]; then notes=$(printf '%s\n\n## コントリビューター\n\n%s\n' "$notes" "$mentions"); fi
# shellcheck disable=SC2086
gh release create "$tag" --verify-tag --latest \
  --title "v$version" --notes "$notes" \
  $files "$dist/SHA256SUMS.txt"
echo "置きました: $tag"
