#!/bin/sh
# macOS と Windows(Linux も同じ値を使う)のバージョンの PATCH か MINOR をそろえて 1 つ上げ，ビルド番号も 1 つ上げる(docs/dev/adr/0008-versioning.md)．
# MINOR を上げるときは PATCH を 0 に戻す．両方のバージョンは同じでなければならない．
# CHANGELOG.md の「未リリース」に書いた変更点は，新しいバージョンの節に移す(空なら上げない)
# 使い方: tools/release/bump_version.sh [patch|minor]
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
level=${1:-patch}
case "$level" in
  patch|minor) ;;
  *) echo "使い方: $0 [patch|minor]" >&2; exit 2 ;;
esac

version=$("$root/tools/release/version.sh" macos)
windows=$("$root/tools/release/version.sh" windows)
if [ "$version" != "$windows" ]; then
  echo "macOS($version)と Windows($windows)のバージョンが違います．そろえてから上げてください" >&2
  exit 1
fi
major=${version%%.*}; rest=${version#*.}; minor=${rest%%.*}; patch=${rest#*.}
case "$major$minor$patch" in *[!0-9]*|"") echo "バージョンの書き方が読めません: $version" >&2; exit 1 ;; esac
if [ "$level" = minor ]; then next="$major.$((minor + 1)).0"; else next="$major.$minor.$((patch + 1))"; fi

# ファイルを書き換える．macOS と GNU の sed で -i の書き方が違うので，どちらでも動く形(控えを作って消す)にする
rewrite() {
  sed -i.bak "$1" "$2"
  rm "$2.bak"
}

# ビルド番号は OS ごとに数える．読めなければ何も変えずに止まるよう，書き換える前に両方を読む
macos_file="$root/apps/macos/project.yml"
macos_build=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' "$macos_file")
case "$macos_build" in *[!0-9]*|"") echo "macOS のビルド番号が読めません: $macos_build" >&2; exit 1 ;; esac
windows_file="$root/apps/windows/Cargo.toml"
windows_build=$(sed -n '/^\[workspace.metadata.hajime\]/,/^\[/s/^build = \([0-9]*\)/\1/p' "$windows_file")
case "$windows_build" in *[!0-9]*|"") echo "Windows のビルド番号が読めません: $windows_build" >&2; exit 1 ;; esac

# リリースノートになる変更点が書いてあるかを確かめてから移す(書いていなければ何も変えずに止まる)
python3 -I "$root/tools/release/changelog.py" release "$next" "$(date +%Y-%m-%d)"

rewrite "s/MARKETING_VERSION: \"$version\"/MARKETING_VERSION: \"$next\"/; s/CURRENT_PROJECT_VERSION: \"$macos_build\"/CURRENT_PROJECT_VERSION: \"$((macos_build + 1))\"/" "$macos_file"
rewrite "/^\[workspace.package\]/,/^\[/s/^version = \"$version\"/version = \"$next\"/; /^\[workspace.metadata.hajime\]/,/^\[/s/^build = $windows_build/build = $((windows_build + 1))/" "$windows_file"
# Cargo.lock の自分の crate のバージョンも合わせる(CI は --locked でビルドする)．
# Linux の Fcitx 5 のブリッジもこのワークスペースの crate を使うので，そのロックファイルにも同じ並びを当てる(入っていない crate は何も変わらない)．
# 合わせ残しがあると，ブリッジを --locked でビルドできず，Linux の配布物を作れない
for lock in "$root/apps/windows/Cargo.lock" "$root/apps/linux/fcitx5/bridge/Cargo.lock"; do
  for crate in candidate-ui installer-actions ipc linux-ui settings tokens tsf; do
    rewrite "/^name = \"$crate\"$/{n;s/^version = \"$version\"/version = \"$next\"/;}" "$lock"
  done
done

for platform in macos windows; do
  if [ "$("$root/tools/release/version.sh" "$platform")" != "$next" ]; then
    echo "$platform のバージョンを書き換えられませんでした" >&2
    exit 1
  fi
done
echo "v${version} → v${next}．タグは v${next}"
