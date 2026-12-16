#!/bin/sh
# Linux 版の Wayland の通しの試験．画面の無い Wayland のコンポジター(sway)で Fcitx 5・エンジン・GTK の入力欄(text-input-v3)を動かし，
# キーを打って，確定した文字と，入力位置に出る候補のウィンドウ(アドオンが描く，候補ウィンドウと同じ画像)を確かめる．
# 入力位置のウィンドウを出せる sway は 1.10 から(1.9 までは入力メソッドのウィンドウを出さない)．Ubuntu 24.04 の sway は 1.9 なので，
# tools/linux/Dockerfile の環境ではなく，新しい sway のある distro のコンテナで動かす(tools/linux/verify_wayland.sh)．
#
# 使い方: tools/linux/e2e/run-wayland.sh <配布物を集めたフォルダ(stage.sh の出力)> <アドオンを入れたフォルダ(DESTDIR)> <画面を書き出すフォルダ>
#         tools/linux/e2e/run-wayland.sh --installed <画面を書き出すフォルダ>   パッケージで入れたものを確かめる
#   HAJIME_E2E_SCALE  画面の拡大率(既定は 1)
#   HAJIME_E2E_ANNOUNCE  空でなければ，候補の読み上げの知らせ(AT-SPI)が届くことも確かめる(XWayland と python3 の Atspi が要る)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
if [ "$1" = "--installed" ]; then
  stage=/usr/lib/hajime-ime
  addon=
  shots=$2
else
  stage=$(cd "$1" && pwd)
  addon=$(cd "$2" && pwd)
  shots=$3
fi
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)
scale=${HAJIME_E2E_SCALE:-1}
# 画面の画素の数と，論理ピクセルでの大きさ
pixels_x=1280
pixels_y=800
width=$((pixels_x / scale))
height=$((pixels_y / scale))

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

# 入れていないアドオンを確かめるときは，Fcitx 5 にその場所も探させる．Fcitx 5 のアドオンの場所は，Fcitx 5 の本体の隣
if [ -n "$addon" ]; then
  libdir=$(dirname "$(find "$addon" -name hajime.so)")
  system=$(dirname "$(find /usr/lib /usr/lib64 -name libclassicui.so 2>/dev/null | head -n 1)")
  export FCITX_ADDON_DIRS="$libdir:$system"
  export XDG_DATA_DIRS="$addon/usr/share:/usr/local/share:/usr/share"
fi
export NO_AT_BRIDGE=1
# X11 の画面と入力モジュール(GTK_IM_MODULE)は使わない．GTK は Wayland の text-input-v3 でコンポジターの入力メソッドと話す
unset DISPLAY GTK_IM_MODULE QT_IM_MODULE XMODIFIERS WAYLAND_DISPLAY SWAYSOCK

# 起動したプロセスは番号を覚えておいて止める
pids=
started() { pids="$pids $!"; }
cleanup() {
  kill $pids 2>/dev/null || true
  # エンジンは Fcitx 5 のアドオンが起動し直すことがあるので，Fcitx 5 を止めてから名前でも止める
  pkill -u "$(id -u)" -f "$stage/hajime-" 2>/dev/null || true
  if [ -n "${DBUS_SESSION_BUS_PID:-}" ]; then kill "$DBUS_SESSION_BUS_PID" 2>/dev/null || true; fi
  sleep 1
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

shot() { grim "$shots/$1.png"; }
text() { cat "$work/text" 2>/dev/null || true; }
fail() {
  echo "失敗: $1" >&2
  shot failure || true
  tail -20 "$work/fcitx.log" >&2
  tail -5 "$work/sway.log" >&2
  exit 1
}
# 前に撮った画面と違うか(候補のウィンドウが出た・変わった・消えたことを確かめる)
differs() { [ "$(compare -metric AE "$shots/$1.png" "$shots/$2.png" null: 2>&1 || true)" != 0 ]; }

# ウィンドウは枠なしで画面いっぱいに置く(入力欄の中の位置が，そのまま画面の上の位置になる)
cat > "$work/sway.conf" <<CONFIG
output HEADLESS-1 resolution ${pixels_x}x${pixels_y} scale $scale
output * bg #808080 solid_color
default_border none
focus_follows_mouse no
CONFIG
# 画面も入力の機器も無い機械で動かす(描くのは CPU)．GPU は使わないので，Nvidia のドライバーの機械でも起動させる
WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway --unsupported-gpu --config "$work/sway.conf" >"$work/sway.log" 2>&1 &
started
socket=
for _ in $(seq 50); do
  socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' | head -n 1)
  if [ -n "$socket" ]; then break; fi
  sleep 0.1
done
[ -n "$socket" ] || { echo "sway を起動できません" >&2; cat "$work/sway.log" >&2; exit 1; }
WAYLAND_DISPLAY=$(basename "$socket")
SWAYSOCK=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'sway-ipc.*.sock' | head -n 1)
export WAYLAND_DISPLAY SWAYSOCK

eval "$(dbus-launch --sh-syntax)"
# エンジンは，アドオンが起こす(HAJIME_ENGINE_PATH)．ここでは先に起こして，モデルを読み終えるのを待つ
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # スクリーンリーダーの代わりに，読み上げの知らせを聞く．Fcitx 5 は読み上げの API を持たないので，アドオンは読み上げを
  # 候補ウィンドウのプロセス(エンジンが起こす．XWayland につなぐ)に頼む．そのプロセスだけ，読み上げの API(AT-SPI)につながせる
  python3 "$here/announcements.py" "$work/announcements" 2>"$work/announcements.log" &
  started
  for _ in $(seq 50); do [ -e "$work/announcements" ] && break; sleep 0.1; done
  [ -e "$work/announcements" ] || { cat "$work/announcements.log" >&2; echo "読み上げの知らせを聞けません" >&2; exit 1; }
  # 読み上げるのは，スクリーンリーダーを使う設定のときだけ．設定は，この試験のフォルダーのファイルに置く(GSETTINGS_BACKEND=keyfile)
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled true \
    || { echo "スクリーンリーダーを使う設定にできません" >&2; exit 1; }
  # sway が XWayland のために開けた画面の名前
  x11=$(find /tmp/.X11-unix -maxdepth 1 -name 'X*' -user "$(id -u)" 2>/dev/null | head -n 1)
  [ -n "$x11" ] || { echo "XWayland の画面がありません" >&2; exit 1; }
  env -u NO_AT_BRIDGE GSETTINGS_BACKEND=keyfile DISPLAY=":${x11##*/X}" "$stage/hajime-engine-host" 2>"$work/engine.log" &
else
  "$stage/hajime-engine-host" 2>"$work/engine.log" &
fi
started
fcitx5 --disable=xcb,xim -D >"$work/fcitx.log" 2>&1 &
started
sleep 3
GDK_BACKEND=wayland python3 "$here/editor.py" "$work/text" &
started
sleep 2
fcitx5-remote -o || fail "Fcitx 5 に入力メソッドを有効にさせられない"
# 打ち始めのキーは，Fcitx 5 がキーボードを受け取り始める前に届くと入力欄に素通りする．何もしないキーを先に送って待つ
sleep 1
wtype -k Escape
sleep 0.5
shot 00-empty

# 1. ローマ字を打つと入力中の文字が出て，Space で変換すると入力位置に分岐図が出る．Space で候補が替わり，Enter で確定する
wtype -d 40 "kyouhaiitenkidesune"
sleep 1
shot 01-typing
wtype -k space
sleep 2
shot 02-converted
differs 01-typing 02-converted || fail "変換しても画面が変わらない"
wtype -k space
sleep 1
shot 03-candidates
differs 02-converted 03-candidates || fail "Space で候補が替わらない"
wtype -k Escape
sleep 0.3
wtype -k Return
sleep 0.5
shot 04-committed
[ "$(text)" = "今日はいい天気ですね" ] || fail "確定した文字が違う: $(text)"
differs 03-candidates 04-committed || fail "確定しても候補のウィンドウが消えない"
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # 変換して候補を出したので，選んでいる候補の読み上げが届いている
  grep -q "今日" "$work/announcements" || fail "候補の読み上げの知らせが届かない: $(tr '\n' '/' < "$work/announcements")"
  echo "読み上げの知らせ: $(wc -l < "$work/announcements") 件"
fi

# 2. 候補のウィンドウをマウスで押して選ぶ．候補の並びは文脈で変わるので，いつも同じ場所に同じ字が出る「種類」の行のカタカナを押す．
# ウィンドウは入力中の文字の頭のすぐ下に出る．入力欄が書き出す入力位置(ウィンドウの中の位置．ウィンドウは画面いっぱいなので画面の上の位置と同じ)から，
# ウィンドウの左上を求める．ウィンドウの中での「カタカナ」の位置は，候補のウィンドウの書体が配布物に入れたものなので distro によらない
wtype -k Return
sleep 0.3
wtype -d 40 "kisha"
wtype -k space
sleep 0.5
wtype -k space
sleep 1
shot 05-click-before
read -r caret_x caret_y caret_width caret_height < "$work/text.caret" || fail "入力欄が入力位置を書き出していない"
python3 "$here/pointer.py" $((caret_x + 131)) $((caret_y + caret_height + 23)) "$width" "$height" || fail "マウスを動かせない"
sleep 1
shot 06-click-after
differs 05-click-before 06-click-after || fail "候補のウィンドウを押しても画面が変わらない"
wtype -k Return
sleep 0.5
[ "$(text | tail -n 1)" = "キシャ" ] || fail "マウスで選んだ候補が違う: $(text | tail -n 1)"

# 3. 設定の「入力中の読みを表示」をオンにすると，変換して見せている文字の読みが，入力位置のウィンドウのいちばん上に帯として出る(R-31)．
# 入力位置のウィンドウは行のすぐ下に出るので，打つ前と打ったあとで，行のすぐ下の帯の高さの範囲を見比べる
# (設定がオフのあいだは，打っているだけでは行の下に何も出ない)．エンジンは設定のファイルの変化を数秒おきに見ている
wtype -k Return
mkdir -p "$XDG_CONFIG_HOME/haji.men/IME"
printf '{"showsReadingWindow":true}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
wtype -k Escape
sleep 0.5
read -r caret_x caret_y caret_width caret_height < "$work/text.caret" || fail "入力欄が入力位置を書き出していない"
# 行のすぐ下の範囲(画素)を切り出す
below() {
  convert "$shots/$1.png" -crop "${pixels_x}x$((20 * scale))+0+$(((caret_y + caret_height + 3) * scale))" +repage "$shots/$1-below.png"
}
shot 07-reading-before
wtype -d 40 "kyouhaiitenkidesune"
sleep 1
shot 08-reading
below 07-reading-before
below 08-reading
differs 07-reading-before-below 08-reading-below || fail "読みの帯が入力位置の行の下に出ていない"
wtype -k space
sleep 2
shot 09-reading-converted
differs 08-reading 09-reading-converted || fail "読みの帯を出したまま変換しても画面が変わらない"
wtype -k Return
sleep 1
shot 10-reading-committed
below 10-reading-committed
differs 08-reading-below 10-reading-committed-below || fail "確定しても読みの帯が消えない"
[ "$(text | tail -n 1)" = "今日はいい天気ですね" ] || fail "読みの帯を出して確定した文字が違う: $(text | tail -n 1)"

echo "Wayland の通しの試験が通りました: $(text | tr '\n' ' ')"
