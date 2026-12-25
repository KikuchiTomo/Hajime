#!/bin/sh
# macOS と Windows(Linux も同じ値を使う)のバージョンをそろえて上げ，ビルド番号も 1 つ上げる(docs/dev/adr/0008-versioning.md)．
# 両方のバージョンは同じでなければならない．
# CHANGELOG.md の「未リリース」に書いた変更点は，新しいバージョンの節に移す(空なら上げない)
#
# 使い方: tools/release/bump_version.sh [patch|minor|rc-patch|rc-minor|rc|final]
#   patch     正式版の PATCH を上げる(0.4.22 → 0.4.23)．既定
#   minor     正式版の MINOR を上げ，PATCH を 0 に戻す(0.4.22 → 0.5.0)
#   rc-patch  次の PATCH のリリース候補を始める(0.4.22 → 0.4.23-rc1)
#   rc-minor  次の MINOR のリリース候補を始める(0.4.22 → 0.5.0-rc1)
#   rc        次のリリース候補にする(0.5.0-rc1 → 0.5.0-rc2)
#   final     リリース候補を正式版にする(0.5.0-rc2 → 0.5.0)．正式版の節にも「未リリース」の変更点が要る
# patch・minor・rc-patch・rc-minor は正式版からだけ，rc・final はリリース候補からだけ上げられる．
# タグは出力の最後に出す(v0.5.0-rc1 など．tools/release/check_tag.sh が確かめる)
#
# macOS の BSD sed でも GNU sed でも動くよう，sed -i は使わず，書き出したものを元のファイルに置き換える
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
level=${1:-patch}
case "$level" in
  patch|minor|rc-patch|rc-minor|rc|final) ;;
  *) echo "使い方: $0 [patch|minor|rc-patch|rc-minor|rc|final]" >&2; exit 2 ;;
esac

version=$("$root/tools/release/version.sh" macos)
windows=$("$root/tools/release/version.sh" windows)
if [ "$version" != "$windows" ]; then
  echo "macOS($version)と Windows($windows)のバージョンが違います．そろえてから上げてください" >&2
  exit 1
fi
# version.sh が X.Y.Z か X.Y.Z-rcN であることを確かめてある
number=${version%%-*}
case "$version" in *-rc*) candidate=${version#*-rc} ;; *) candidate="" ;; esac
major=${number%%.*}; rest=${number#*.}; minor=${rest%%.*}; patch=${rest#*.}
case "$level" in
  patch|minor|rc-patch|rc-minor)
    if [ -n "$candidate" ]; then
      echo "v$version はリリース候補です．次の候補は rc，正式版にするのは final で上げてください" >&2
      exit 1
    fi
    case "$level" in
      *minor) next_number="$major.$((minor + 1)).0" ;;
      *) next_number="$major.$minor.$((patch + 1))" ;;
    esac
    case "$level" in rc-*) next_label=rc1 ;; *) next_label="" ;; esac
    ;;
  rc|final)
    if [ -z "$candidate" ]; then
      echo "v$version は正式版です．リリース候補を始めるのは rc-patch か rc-minor です" >&2
      exit 1
    fi
    next_number=$number
    if [ "$level" = rc ]; then next_label="rc$((candidate + 1))"; else next_label=""; fi
    ;;
esac
next=$next_number${next_label:+-$next_label}

# sed の式の中で「.」を 1 文字の何でもに読ませない
quote() { printf '%s' "$1" | sed 's/\./\\./g'; }
# $1 の式で $2 を書き換える
edit() { sed "$1" "$2" > "$2.bump" && mv "$2.bump" "$2"; }

# リリースノートになる変更点が書いてあるかを最初に確かめる(書いていなければ何も変えずに止まる)
python3 -I "$root/tools/release/changelog.py" release "$next" "$(date +%Y-%m-%d)"

# ビルド番号は OS ごとに数える．リリース候補でも上げる(同じ X.Y.Z の候補と正式版を，ビルド番号で見分けて上書きする)
file="$root/apps/macos/project.yml"
build=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: "\(.*\)"/\1/p' "$file")
case "$build" in *[!0-9]*|"") echo "macOS のビルド番号が読めません: $build" >&2; exit 1 ;; esac
label=$("$root/tools/release/version.sh" macos label)
edit "s/MARKETING_VERSION: \"$(quote "$number")\"/MARKETING_VERSION: \"$next_number\"/; s/HAJIME_VERSION_LABEL: \"$label\"/HAJIME_VERSION_LABEL: \"$next_label\"/; s/CURRENT_PROJECT_VERSION: \"$build\"/CURRENT_PROJECT_VERSION: \"$((build + 1))\"/" "$file"

file="$root/apps/windows/Cargo.toml"
build=$(sed -n '/^\[workspace.metadata.hajime\]/,/^\[/s/^build = \([0-9]*\)/\1/p' "$file")
case "$build" in *[!0-9]*|"") echo "Windows のビルド番号が読めません: $build" >&2; exit 1 ;; esac
edit "/^\[workspace.package\]/,/^\[/s/^version = \"$(quote "$version")\"/version = \"$next\"/; /^\[workspace.metadata.hajime\]/,/^\[/s/^build = $build/build = $((build + 1))/" "$file"
# Cargo.lock の自分の crate のバージョンも合わせる(CI は --locked でビルドする)．
# Linux の Fcitx 5 のブリッジもこのワークスペースの crate を使うので，そのロックファイルにも同じ並びを当てる(入っていない crate は何も変わらない)．
# 合わせ残しがあると，ブリッジを --locked でビルドできず，Linux の配布物を作れない
for lock in "$root/apps/windows/Cargo.lock" "$root/apps/linux/fcitx5/bridge/Cargo.lock"; do
  for crate in candidate-ui command installer-actions ipc linux-ui settings tokens tsf; do
    edit "/^name = \"$crate\"$/{n;s/^version = \"$(quote "$version")\"/version = \"$next\"/;}" "$lock"
  done
done

for platform in macos windows; do
  if [ "$("$root/tools/release/version.sh" "$platform")" != "$next" ]; then
    echo "$platform のバージョンを書き換えられませんでした" >&2
    exit 1
  fi
done
echo "v${version} → v${next}．タグは v${next}"
