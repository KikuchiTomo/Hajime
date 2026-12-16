#!/bin/sh
# Linux 版の GNOME(Wayland)の通しの試験．画面の無い GNOME Shell で IBus・エンジン・GNOME Shell の拡張・GTK の入力欄を動かし，
# キーを打って，確定した文字と，入力位置に出る候補ウィンドウ(拡張が貼る，候補ウィンドウと同じ画像)を確かめる．
# Hajime IME は入れてあること(パッケージ．拡張は /usr/share/gnome-shell/extensions)．GNOME Shell は logind を使うので，
# システムの D-Bus と logind の代役を先に動かしておく(tools/linux/verify_gnome.sh)．
#
# 使い方: tools/linux/e2e/run-gnome.sh <画面を書き出すフォルダ>
#   HAJIME_E2E_ENABLE_BY_ENGINE  空でなければ，拡張を IBus のエンジンに有効にさせる(初めて使うときの動き)
#   HAJIME_E2E_SCALE  画面の拡大率(既定は 1)
#   HAJIME_E2E_ANNOUNCE  空でなければ，候補の読み上げの知らせ(AT-SPI)が届くことも確かめる(python3 の Atspi が要る)
#   HAJIME_E2E_EDITOR  入力欄の種類(gtk か qt．既定は gtk)．qt は PyQt6 が要り，マウスで選ぶ手順は確かめない
set -eu
here=$(cd "$(dirname "$0")" && pwd)
shots=$1
mkdir -p "$shots"
shots=$(cd "$shots" && pwd)

# セッションの D-Bus の中で続きを動かす(このスクリプトを，印を付けて呼び直す)
if [ -z "${HAJIME_E2E_WORK:-}" ]; then
  work=$(mktemp -d)
  export HAJIME_E2E_WORK=$work
  # 設定などのフォルダーは，HOME から決まる既定の場所にする．古い GNOME Shell(42)は IBus を HOME だけ渡して起動するので，
  # 別の場所を指すと，GNOME Shell と IBus が互いのつなぐ先(設定のフォルダーに書く)を見つけられない
  export HOME=$work/home XDG_RUNTIME_DIR=$work/run
  export XDG_CONFIG_HOME=$HOME/.config XDG_DATA_HOME=$HOME/.local/share XDG_CACHE_HOME=$HOME/.cache
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/gnome-shell/extensions" "$XDG_CACHE_HOME"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=GNOME NO_AT_BRIDGE=1
  unset DISPLAY GTK_IM_MODULE QT_IM_MODULE XMODIFIERS WAYLAND_DISPLAY
  # 画面を撮れるようにする試験用の拡張は，この試験の利用者のフォルダーにだけ置く
  # (GNOME Shell 45 以降の作りのものと，42〜44 の作りのもの．GNOME Shell は自分の版に合うほうだけを動かす)
  cp -r "$here/gnome/hajime-e2e@haji.men" "$here/gnome/hajime-e2e-legacy@haji.men" "$XDG_DATA_HOME/gnome-shell/extensions/"
  exec dbus-run-session -- "$0" "$shots"
fi
work=$HAJIME_E2E_WORK

pids=
started() { pids="$pids $!"; }
cleanup() {
  kill $pids 2>/dev/null || true
  pkill -u "$(id -u)" -f "/usr/lib/hajime-ime/hajime-" 2>/dev/null || true
  pkill -u "$(id -u)" ibus-daemon 2>/dev/null || true
  sleep 1
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

shot() {
  gdbus call --session --dest org.gnome.Shell.Screenshot --object-path /org/gnome/Shell/Screenshot \
    --method org.gnome.Shell.Screenshot.Screenshot false false "$shots/$1.png" >/dev/null
}
text() { cat "$work/text" 2>/dev/null || true; }
fail() {
  echo "失敗: $1" >&2
  shot failure || true
  gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell \
    --method org.gnome.Shell.Extensions.GetExtensionInfo hajime-ime@haji.men >&2 || true
  gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell \
    --method org.gnome.Shell.Extensions.GetExtensionInfo hajime-ime-legacy@haji.men >&2 || true
  tail -5 "$work/engine.log" >&2 || true
  cat "$work/ibus.log" >&2 || true
  tail -5 "$work/editor.log" >&2 || true
  ls -la "$XDG_CONFIG_HOME/ibus/bus" >&2 || true
  env -u WAYLAND_DISPLAY ibus engine >&2 || true
  pgrep -a -u "$(id -u)" "ibus|hajime" >&2 || true
  grep -v "dbus-daemon\|^$" "$work/shell.log" | grep -i -A6 "hajime\|JS ERROR" | tail -30 >&2 || true
  exit 1
}
differs() { [ "$(compare -metric AE "$shots/$1.png" "$shots/$2.png" null: 2>&1 || true)" != 0 ]; }
# キーを送る(gnome/keys.py が開いたままにしているセッションに頼み，済むまで待つ)
keys() { echo "$*" > "$work/keys"; read -r _ < "$work/keys.done"; }

# 入力ソースを Hajime IME だけにし，拡張を有効にする
gsettings set org.gnome.desktop.input-sources sources "[('ibus', 'hajime')]"
# 画面の拡大率(1 論理ピクセルの画素の数)．画面は，論理ピクセルで 1280x800 になる大きさにする
scale=${HAJIME_E2E_SCALE:-1}
gsettings set org.gnome.desktop.interface scaling-factor "$scale"
# ポインタが画面の隅に行っても「アクティビティ」を開かせない
gsettings set org.gnome.desktop.interface enable-hot-corners false
gsettings set org.gnome.shell disable-user-extensions false
# HAJIME_E2E_ENABLE_BY_ENGINE が空でなければ，Hajime IME の拡張は有効にしないでおき，IBus のエンジンが有効にするのを確かめる
if [ -n "${HAJIME_E2E_ENABLE_BY_ENGINE:-}" ]; then
  gsettings set org.gnome.shell enabled-extensions "['hajime-e2e@haji.men', 'hajime-e2e-legacy@haji.men']"
else
  gsettings set org.gnome.shell enabled-extensions "['hajime-ime@haji.men', 'hajime-ime-legacy@haji.men', 'hajime-e2e@haji.men', 'hajime-e2e-legacy@haji.men']"
fi
gsettings set org.gnome.shell welcome-dialog-last-shown-version "999" 2>/dev/null || true

# GNOME Shell は IBus を systemd のユニットで起動する．systemd の無いここでは，GNOME Shell より先に手で起動しておく
# (候補の一覧は GNOME Shell が受け持つ)．GNOME Shell と同じ環境(WAYLAND_DISPLAY なし)で起動する: IBus は，つなぐ先を書いた
# ファイルの名前を画面の名前から決めるので，違う環境で起動すると GNOME Shell が IBus を見つけられない
ibus-daemon --panel disable --daemonize >"$work/ibus.log" 2>&1
# エンジンは，IBus のエンジンが起こす．ここでは先に起こして，モデルを読み終えるのを待つ
/usr/lib/hajime-ime/hajime-engine-host 2>"$work/engine.log" &
started
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # スクリーンリーダーを使う設定にして，GNOME Shell を読み上げの API(AT-SPI)につながせる
  gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled true
  env -u NO_AT_BRIDGE gnome-shell --headless --wayland --no-x11 --virtual-monitor "$((1280 * scale))x$((800 * scale))" >"$work/shell.log" 2>&1 &
else
  gnome-shell --headless --wayland --no-x11 --virtual-monitor "$((1280 * scale))x$((800 * scale))" >"$work/shell.log" 2>&1 &
fi
started
ready=
for _ in $(seq 100); do
  if gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell \
      --method org.freedesktop.DBus.Properties.Get org.gnome.Shell ShellVersion >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.3
done
[ -n "$ready" ] || { echo "GNOME Shell を起動できません" >&2; tail -20 "$work/shell.log" >&2; exit 1; }
socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' | head -n 1)
export WAYLAND_DISPLAY=$(basename "$socket")
# 拡張が D-Bus の名前を取るまで待つ
owned=
for _ in $(seq 100); do
  if gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
      --method org.freedesktop.DBus.NameHasOwner men.haji.IME.Shell 2>/dev/null | grep -q true; then
    owned=1
    break
  fi
  sleep 0.3
done
[ -n "$owned" ] || fail "GNOME Shell の拡張(hajime-ime@haji.men か hajime-ime-legacy@haji.men)が動いていない"
# 起動のあとの「アクティビティ」の画面を閉じる(入力欄にキーを届ける)．起動の途中では閉じないことがあるので，閉じたのを確かめるまでくり返す
# (開いたまま入力欄のウィンドウを出すと，フォーカスが入らず，打ったキーが届かない)
for _ in $(seq 50); do
  if gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell --method org.gnome.Shell.Eval \
      'Main.overview.hide(); !Main.layoutManager._startingUp && !Main.overview.visible' 2>/dev/null | grep -q "'true'"; then
    break
  fi
  sleep 0.2
done

editor=${HAJIME_E2E_EDITOR:-gtk}
if [ "$editor" = qt ]; then
  # Qt は，Wayland の入力のプロトコル(text-input)でコンポジターの入力メソッドと話す
  QT_QPA_PLATFORM=wayland python3 "$here/editor_qt.py" "$work/text" 2>"$work/editor.log" &
else
  GDK_BACKEND=wayland GTK_IM_MODULE=wayland python3 "$here/editor.py" "$work/text" 2>"$work/editor.log" &
fi
started
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # スクリーンリーダーの代わりに，読み上げの知らせを聞く
  python3 "$here/announcements.py" "$work/announcements" 2>"$work/announcements.log" &
  started
  for _ in $(seq 50); do [ -e "$work/announcements" ] && break; sleep 0.1; done
  [ -e "$work/announcements" ] || { cat "$work/announcements.log" >&2; fail "読み上げの知らせを聞けません"; }
fi
sleep 3
# キーボードをつなぐ(つなぐと入力欄にフォーカスが入り，IBus が Hajime IME を入力先にする)
mkfifo "$work/keys" "$work/keys.done"
python3 "$here/gnome/keys.py" "$work/keys" 2>"$work/keys.log" &
started
sleep 3
shot 00-empty

# ローマ字を打つと入力中の文字が出て，Space で変換すると入力位置に分岐図が出る．Space で候補が替わり，Enter で確定する
keys key:Escape text:kyouhaiitenkidesune
sleep 1.5
shot 01-typing
keys key:space
sleep 2
shot 02-converted
differs 01-typing 02-converted || fail "変換しても画面が変わらない"
keys key:space
sleep 1
shot 03-candidates
differs 02-converted 03-candidates || fail "Space で候補が替わらない"
keys key:Escape
sleep 0.3
keys key:Return
sleep 1
shot 04-committed
[ "$(text)" = "今日はいい天気ですね" ] || fail "確定した文字が違う: $(text)"
differs 03-candidates 04-committed || fail "確定しても候補ウィンドウが消えない"
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # 変換して候補を出したので，選んでいる候補の読み上げが届いている
  grep -q "今日" "$work/announcements" || fail "候補の読み上げの知らせが届かない: $(tr '\n' '/' < "$work/announcements")"
  echo "読み上げの知らせ: $(wc -l < "$work/announcements") 件"
fi

if [ "$editor" = qt ]; then
  echo "GNOME の通しの試験が通りました(Qt): $(text | tr '\n' ' ')"
  exit 0
fi

# 候補ウィンドウをマウスで押して選ぶ．候補の並びは文脈で変わるので，いつも同じ場所に同じ字が出る「種類」の行のカタカナを押す．
# 画像は入力中の文字の頭のすぐ下に出る．入力欄が書き出す入力位置(入力欄の中の位置)と，GNOME Shell に聞いたウィンドウの位置から，押す場所を求める
keys key:Return
# 改行のあとの入力位置がエンジンに届くのを待つ(届く前に打ち始めると，前の行の位置が入力中の文字の頭になる)
sleep 0.5
keys text:kisha key:space
sleep 0.5
keys key:space
sleep 1
shot 05-click-before
read -r caret_x caret_y _ caret_height < "$work/text.caret" || fail "入力欄が入力位置を書き出していない"
# 入力欄の中身の左上の，画面の上の位置(画素)．ウィンドウの枠(タイトルバーを含む)の下の端から，中身の高さ(editor.py が決める 240)だけ上
origin=$(gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell --method org.gnome.Shell.Eval \
  "const r = global.display.focus_window.get_frame_rect(); \`\${r.x} \${r.y + r.height - 240 * $scale}\`" | sed -n "s/.*'\"\([0-9-]*\) \([0-9-]*\)\"'.*/\1 \2/p")
[ -n "$origin" ] || fail "ウィンドウの位置が分からない"
set -- $origin
origin_y=$2
# ウィンドウの位置は画素，入力欄の中の位置と画像の中の位置は論理ピクセル
target_x=$(($1 + (caret_x + 131) * scale))
target_y=$(($2 + (caret_y + caret_height + 23) * scale))
# ポインタは今の位置からの差で動かす．動く量は GNOME の版と設定で変わることがあるので，着いた位置を見て寄せ直す
pointer() {
  gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell --method org.gnome.Shell.Eval \
    'const [x, y] = global.get_pointer(); `${Math.round(x)} ${Math.round(y)}`' | sed -n "s/.*'\"\([0-9-]*\) \([0-9-]*\)\"'.*/\1 \2/p"
}
near_x=1
near_y=1
for _ in 1 2 3 4 5; do
  at=$(pointer)
  [ -n "$at" ] || fail "ポインタの位置が分からない"
  set -- $at
  near_x=$(((target_x - $1) / scale))
  near_y=$(((target_y - $2) / scale))
  if [ "$near_x" = 0 ] && [ "$near_y" = 0 ]; then break; fi
  # 動かす量は論理ピクセルで頼む(割り切れない分は，次の回で寄せる)
  keys "move:$(((target_x - $1) / scale)),$(((target_y - $2) / scale))"
  sleep 0.2
done
[ "$near_x" = 0 ] && [ "$near_y" = 0 ] || fail "ポインタを動かせない: $(pointer)(行き先は $target_x $target_y)"
keys click:
sleep 1
shot 06-click-after
differs 05-click-before 06-click-after || fail "候補ウィンドウを押しても画面が変わらない"
keys key:Return
sleep 0.5
[ "$(text | tail -n 1)" = "キシャ" ] || fail "マウスで選んだ候補が違う: $(text | tail -n 1)"

# 設定の「入力中の読みを表示」をオンにすると，変換して見せている文字の読みが，入力位置に貼る画像のいちばん上に帯として出る(R-31)．
# 画像は行のすぐ下に出るので，打つ前と打ったあとで，行のすぐ下の帯の高さの範囲を見比べる(設定がオフのあいだは，打っているだけでは何も出ない)．
# エンジンは設定のファイルの変化を数秒おきに見ている
keys key:Return
# 古い GNOME Shell(42)が起動した IBus のエンジンは HOME だけを受け取り，変換のエンジンは設定の場所を XDG_CONFIG_HOME ではなく
# 利用者の登録のホーム(この試験の HOME とは別)から決める．どちらのエンジンにも届くよう，両方の場所に書く
for config in "$XDG_CONFIG_HOME" "$(getent passwd "$(id -u)" | cut -d: -f6)/.config"; do
  mkdir -p "$config/haji.men/IME"
  printf '{"showsReadingWindow":true}' > "$config/haji.men/IME/settings.json"
done
sleep 4
keys key:Escape
sleep 0.5
read -r caret_x caret_y _ caret_height < "$work/text.caret" || fail "入力欄が入力位置を書き出していない"
# 行のすぐ下の範囲(画素)を切り出す
below() {
  convert "$shots/$1.png" -crop "x$((20 * scale))+0+$((origin_y + (caret_y + caret_height + 3) * scale))" +repage "$shots/$1-below.png"
}
shot 07-reading-before
keys text:kyouhaiitenkidesune
sleep 1.5
shot 08-reading
below 07-reading-before
below 08-reading
differs 07-reading-before-below 08-reading-below || fail "読みの帯が入力位置の行の下に出ていない"
keys key:space
sleep 2
shot 09-reading-converted
differs 08-reading 09-reading-converted || fail "読みの帯を出したまま変換しても画面が変わらない"
keys key:Return
sleep 1
shot 10-reading-committed
below 10-reading-committed
differs 08-reading-below 10-reading-committed-below || fail "確定しても読みの帯が消えない"
[ "$(text | tail -n 1)" = "今日はいい天気ですね" ] || fail "読みの帯を出して確定した文字が違う: $(text | tail -n 1)"

echo "GNOME の通しの試験が通りました: $(text | tr '\n' ' ')"
