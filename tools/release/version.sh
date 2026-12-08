#!/bin/sh
# リポジトリに書いた OS ごとのバージョンを出す(docs/dev/adr/0008-versioning.md)．
# Linux 版は Windows 版と同じ Rust のワークスペースの値を使う．
# 使い方: tools/release/version.sh macos|windows|linux
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
case "${1:-}" in
  macos) sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' "$root/apps/macos/project.yml" ;;
  windows | linux) sed -n '/^\[workspace.package\]/,/^\[/s/^version = "\(.*\)"/\1/p' "$root/apps/windows/Cargo.toml" ;;
  *) echo "使い方: $0 macos|windows|linux" >&2; exit 2 ;;
esac
