#!/bin/sh
# リポジトリに書いた OS ごとのバージョンを出す(docs/dev/adr/0008-versioning.md)．
# Linux 版は Windows 版と同じ Rust のワークスペースの値を使う．
#
# バージョンは X.Y.Z(正式版)か X.Y.Z-rcN(リリース候補．N は 1 から)．正式版は同じ X.Y.Z のリリース候補より新しい．
# 書いてある場所は OS ごとに 1 か所:
#   macOS    apps/macos/project.yml の MARKETING_VERSION(X.Y.Z．CFBundleShortVersionString は数字しか書けない)と
#            HAJIME_VERSION_LABEL(rcN．正式版は空)．アプリは Info.plist の HajimeVersionLabel から印を読む
#   Windows  apps/windows/Cargo.toml の workspace.package.version(X.Y.Z か X.Y.Z-rcN．semver の pre-release の形)
#
# 使い方: tools/release/version.sh macos|windows|linux [full|number|label]
#   full    0.5.0-rc1 か 0.5.0(既定)
#   number  数字だけ(0.5.0)
#   label   印だけ(rc1．正式版は空の行)
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
usage() { echo "使い方: $0 macos|windows|linux [full|number|label]" >&2; exit 2; }
case "${1:-}" in
  macos)
    number=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' "$root/apps/macos/project.yml")
    label=$(sed -n 's/^ *HAJIME_VERSION_LABEL: "\(.*\)"/\1/p' "$root/apps/macos/project.yml")
    # CFBundleShortVersionString にする MARKETING_VERSION は数字だけ．印は HAJIME_VERSION_LABEL に分ける
    case "$number" in
      *[!0-9.]* | "") echo "macOS の MARKETING_VERSION は数字だけ(X.Y.Z)にしてください: $number" >&2; exit 1 ;;
    esac
    full=$number${label:+-$label}
    ;;
  windows | linux)
    full=$(sed -n '/^\[workspace.package\]/,/^\[/s/^version = "\(.*\)"/\1/p' "$root/apps/windows/Cargo.toml")
    ;;
  *) usage ;;
esac
# 書き方の違うもの(印が rcN でない・0 で始まる数・行が 2 つある など)は出さずに止める．タグや配布物の名前に使うため
if [ "$(printf '%s\n' "$full" | wc -l)" -ne 1 ] || ! printf '%s\n' "$full" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?'; then
  echo "$1 のバージョンの書き方が読めません: $full" >&2
  exit 1
fi
case "${2:-full}" in
  full) printf '%s\n' "$full" ;;
  number) printf '%s\n' "${full%%-*}" ;;
  label) case "$full" in *-*) printf '%s\n' "${full#*-}" ;; *) echo ;; esac ;;
  *) usage ;;
esac
