#!/bin/sh
# Linux 版の通しの試験．仮想の画面(Xvfb)で Fcitx 5・エンジン・候補ウィンドウ・GTK の入力欄を動かし，
# キーを打って，確定した文字と画面を確かめる．tools/linux/dev.sh の中で動かす．
#
# 使い方: tools/linux/e2e/run.sh <配布物を集めたフォルダ(stage.sh の出力)> <アドオンを入れたフォルダ(DESTDIR)> <画面を書き出すフォルダ>
set -eu
stage=$(cd "$1" && pwd)
addon=$(cd "$2" && pwd)
shots=$3
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)

work=$(mktemp -d)
export HOME=$work/home XDG_RUNTIME_DIR=$work/run XDG_CONFIG_HOME=$work/config XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
mkdir -p "$HOME" "$XDG_CONFIG_HOME/fcitx5" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"
mkdir -m 700 "$XDG_RUNTIME_DIR"
# 入力メソッドを Hajime IME だけにする
cat > "$XDG_CONFIG_HOME/fcitx5/profile" <<PROFILE
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=hajime

[Groups/0/Items/0]
Name=hajime
Layout=

[GroupOrder]
0=Default
PROFILE

libdir=$(dirname "$(find "$addon" -name hajime.so)")
export FCITX_ADDON_DIRS="$libdir:$(pkg-config --variable=libdir Fcitx5Core)/fcitx5"
export XDG_DATA_DIRS="$addon/usr/share:/usr/local/share:/usr/share"
export DISPLAY=:99 GTK_IM_MODULE=fcitx XMODIFIERS=@im=fcitx NO_AT_BRIDGE=1

cleanup() {
  kill $(jobs -p) 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

Xvfb :99 -screen 0 1280x800x24 >/dev/null 2>&1 &
sleep 1
eval "$(dbus-launch --sh-syntax)"
openbox >/dev/null 2>&1 &
# エンジンは，アドオンが起こす(HAJIME_ENGINE_PATH)．ここでは先に起こして，モデルを読み終えるのを待つ
"$stage/hajime-engine-host" 2>"$work/engine.log" &
fcitx5 --disable=wayland,waylandim -D >"$work/fcitx.log" 2>&1 &
sleep 3
python3 "$here/editor.py" "$work/text" &
sleep 2
xdotool search --name hajime-e2e windowactivate --sync
fcitx5-remote -o

shot() { import -window root "$shots/$1.png"; }
text() { cat "$work/text" 2>/dev/null || true; }
fail() {
  echo "失敗: $1" >&2
  shot failure
  tail -20 "$work/fcitx.log" >&2
  exit 1
}

# 1. ローマ字を打つと入力中の文字が出て，Space で変換し，Enter で確定する
xdotool type --delay 40 "kyouhaiitenkidesune"
sleep 1
shot 01-typing
xdotool key space
sleep 1
shot 02-converted
xdotool key space
sleep 1
shot 03-candidates
xdotool key Escape
sleep 0.3
xdotool key Return
sleep 0.5
[ "$(text)" = "今日はいい天気ですね" ] || fail "確定した文字が違う: $(text)"

# 2. 英数に切り替えると，打った字がそのまま入る(半角/全角キー)
xdotool key Zenkaku_Hankaku
sleep 0.3
xdotool type --delay 40 "abc"
sleep 0.5
[ "$(text)" = "今日はいい天気ですねabc" ] || fail "英数で打った文字が違う: $(text)"
xdotool key Zenkaku_Hankaku
sleep 0.3

# 3. 候補ウィンドウをマウスで押して選ぶ．候補の並びは文脈で変わるので，いつも同じ場所に同じ字が出る「種類」の行のカタカナを押す．
# 窓は入力位置の下に出る．行の頭から打てば，画面の上の場所は決まっている(仮想の画面と入力欄の大きさを固定してある)
xdotool key Return
sleep 0.3
xdotool type --delay 40 "kisha"
xdotool key space
sleep 0.5
xdotool key space
sleep 1
shot 04-click-before
xdotool mousemove 232 191 click 1
sleep 1
shot 05-click-after
xdotool key Return
sleep 0.5
[ "$(text | tail -n 1)" = "キシャ" ] || fail "マウスで選んだ候補が違う: $(text | tail -n 1)"
echo "通しの試験が通りました: $(text)"
