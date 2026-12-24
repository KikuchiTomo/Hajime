#!/bin/sh
# パッケージを削除して入れ直すと，入れたときの番号(/var/lib/hajime-ime/install-id)が変わることを確かめる(変わらないと，入れ直しても初期設定が出ない)．
# コンテナの中で root で動かす．使い方: reinstall.sh <削除するコマンド> <入れるコマンド>
set -eu
id=/var/lib/hajime-ime/install-id
first=$(cat "$id")
sh -c "$1" >/dev/null 2>&1
if [ -e "$id" ]; then echo "削除しても，入れたときの番号が残っています" >&2; exit 1; fi
sleep 1
sh -c "$2" >/dev/null 2>&1
second=$(cat "$id")
if [ -z "$first" ] || [ "$first" = "$second" ]; then echo "入れ直しても，番号が変わりません: $first $second" >&2; exit 1; fi
echo "入れ直すと番号が変わる: $first → $second"
