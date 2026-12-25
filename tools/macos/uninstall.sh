#!/bin/sh
# 入れた入力メソッドを止めて消す．
#
# 使い方: tools/macos/uninstall.sh [Release|Dev] [--purge]
#   --purge: 学習データと設定(サンドボックスのコンテナ)も消す
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
. "$root/tools/macos/variant.sh"
variant "${1:-Dev}"
purge=${2:-}

if [ -d "$destination/$app_name.app" ]; then
  swift "$root/tools/macos/input_source.swift" disable "$destination/$app_name.app"
fi
pkill -x "$app_name" 2>/dev/null || true
sudo rm -rf "$destination/$app_name.app"
unlink_command
echo "消しました: $destination/$app_name.app"

if [ "$purge" = "--purge" ]; then
  # 別のアプリのデータの置き場所は macOS が守っていて，ターミナルからは消せないことがある
  if [ ! -d "$(container_path)" ]; then
    echo "学習データと設定の置き場所はありませんでした: $(container_path)"
  elif rm -rf "$(container_path)"; then
    echo "学習データと設定も消しました: $(container_path)"
  else
    echo "学習データと設定の置き場所 $(container_path) を消し切れませんでした(一部は消えたかもしれません)．残りを Finder でゴミ箱に入れてください" >&2
    exit 1
  fi
fi
