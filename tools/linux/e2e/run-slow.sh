#!/bin/sh
# Linux 版の通しの試験．仮想の画面(Xvfb)で Fcitx 5・エンジン・候補ウィンドウ・GTK の入力欄を動かし，
# キーを打って，確定した文字と画面を確かめる．tools/linux/dev.sh の中で動かす．
#
# 使い方: tools/linux/e2e/run.sh <配布物を集めたフォルダ(stage.sh の出力)> <アドオンを入れたフォルダ(DESTDIR)> <画面を書き出すフォルダ>
#         tools/linux/e2e/run.sh --installed <画面を書き出すフォルダ>   パッケージで入れたものを確かめる
#   HAJIME_E2E_FRAMEWORK  入力の枠組み(fcitx5 か ibus．既定は fcitx5)
#   HAJIME_E2E_ANNOUNCE   空でなければ，候補の読み上げの知らせ(AT-SPI)が届くことも確かめる(python3 の Atspi と gsettings が要る)
#   HAJIME_IBUS_ENGINE    入れていない IBus のエンジン(ibus-engine-hajime)の場所．IBus で確かめるときに渡す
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
framework=${HAJIME_E2E_FRAMEWORK:-fcitx5}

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

# Fcitx 5 は，既定ではパスワードの入力欄で入力メソッドを止める．使う設定にしても Hajime IME が変換しないことを確かめる(R-34)
cat > "$XDG_CONFIG_HOME/fcitx5/config" <<CONFIG
[Behavior]
AllowInputMethodForPassword=True
CONFIG

# 入れていないアドオンを確かめるときは，Fcitx 5 にその場所も探させる
if [ -n "$addon" ]; then
  libdir=$(dirname "$(find "$addon" -name hajime.so)")
  export FCITX_ADDON_DIRS="$libdir:$(pkg-config --variable=libdir Fcitx5Core)/fcitx5"
  export XDG_DATA_DIRS="$addon/usr/share:/usr/local/share:/usr/share"
fi
export DISPLAY=:99 NO_AT_BRIDGE=1
if [ "$framework" = ibus ]; then
  export GTK_IM_MODULE=ibus XMODIFIERS=@im=ibus
else
  export GTK_IM_MODULE=fcitx XMODIFIERS=@im=fcitx
fi

# 起動したプロセスは番号を覚えておいて止める(シェルによっては，終わるときに jobs -p が何も返さない)．
# 止め残すと，続けて動かす次の試験(IBus)が前の試験の入力欄と混ざる
pids=
started() { pids="$pids $!"; }
cleanup() {
  if [ "$framework" = ibus ]; then ibus exit >/dev/null 2>&1 || true; fi
  # エンジンは Fcitx 5 のアドオンや IBus のエンジンが起動し直すことがあるので，枠組みを止めてから名前でも止める
  kill $pids 2>/dev/null || true
  pkill -u "$(id -u)" -f "$stage/hajime-" 2>/dev/null || true
  if [ -n "${DBUS_SESSION_BUS_PID:-}" ]; then kill "$DBUS_SESSION_BUS_PID" 2>/dev/null || true; fi
  sleep 1
  # 終わりかけの Fcitx 5 が設定を書くことがあるので，消せなくても試験の結果は変えない
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

Xvfb :99 -screen 0 1280x800x24 >/dev/null 2>&1 &
started
sleep 1
eval "$(dbus-launch --sh-syntax)"
openbox >/dev/null 2>&1 &
started
# エンジンは，アドオンが起こす(HAJIME_ENGINE_PATH)．ここでは先に起こして，モデルを読み終えるのを待つ
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # スクリーンリーダーの代わりに，読み上げの知らせを聞く．エンジンが起こす候補ウィンドウだけ，読み上げの API(AT-SPI)につながせる
  python3 "$here/announcements.py" "$work/announcements" 2>"$work/announcements.log" &
  started
  for _ in $(seq 50); do [ -e "$work/announcements" ] && break; sleep 0.1; done
  [ -e "$work/announcements" ] || { cat "$work/announcements.log" >&2; echo "読み上げの知らせを聞けません" >&2; exit 1; }
  # 読み上げるのは，スクリーンリーダーを使う設定のときだけ．設定は，この試験のフォルダーのファイルに置く(GSETTINGS_BACKEND=keyfile)
  GSETTINGS_BACKEND=keyfile gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled true \
    || { echo "スクリーンリーダーを使う設定にできません" >&2; exit 1; }
  env -u NO_AT_BRIDGE GSETTINGS_BACKEND=keyfile "$stage/hajime-engine-host" 2>"$work/engine.log" &
else
  "$stage/hajime-engine-host" 2>"$work/engine.log" &
fi
started
if [ "$framework" = ibus ]; then
  ibus-daemon --daemonize --replace --panel disable >"$work/fcitx.log" 2>&1
  sleep 2
  # 入れていないエンジンは，手で起動して IBus に登録する(入れてあれば，IBus が起動する)
  if [ -n "${HAJIME_IBUS_ENGINE:-}" ]; then
    "$HAJIME_IBUS_ENGINE" >>"$work/fcitx.log" 2>&1 &
    started
    sleep 1
  fi
else
  fcitx5 --disable=wayland,waylandim -D >"$work/fcitx.log" 2>&1 &
  started
  sleep 3
fi
python3 "$here/editor.py" "$work/text" &
started
sleep 2
xdotool search --name hajime-e2e windowactivate --sync
if [ "$framework" = ibus ]; then
  # 切り替えられても 0 でない値で終わることがあるので，切り替わったかは今のエンジンの名前で確かめる
  ibus engine hajime >/dev/null 2>&1 || true
  sleep 1
  [ "$(ibus engine 2>/dev/null)" = hajime ] || { echo "IBus のエンジンを Hajime IME に切り替えられません" >&2; exit 1; }
else
  fcitx5-remote -o
fi

shot() { import -window root "$shots/$1.png"; }
text() { cat "$work/text" 2>/dev/null || true; }
# 入力欄の文字が期待どおりになるまで待つ．機械が混んでいるとエンジンの返事が遅れて，反映が数秒あとになることがある
# (固定の待ちで比べると，遅れただけで失敗になる)．10 秒待っても違えば失敗にする．使い方: expect_text <期待する文字> <失敗の説明>
expect_text() {
  for _ in $(seq 20); do
    if [ "$(text)" = "$1" ]; then return 0; fi
    sleep 0.5
  done
  fail "$2: $(text)"
}
# 入力欄の最後の行について，expect_text と同じ
expect_last() {
  for _ in $(seq 20); do
    if [ "$(text | tail -n 1)" = "$1" ]; then return 0; fi
    sleep 0.5
  done
  fail "$2: $(text | tail -n 1)"
}
fail() {
  echo "失敗: $1" >&2
  shot failure
  # 少し待ってからもう一度撮る(反映が遅れただけか，届いていないのかを見分ける)
  sleep 2
  shot failure-later
  echo "2 秒後の文字: $(text | tail -n 1)" >&2
  tail -20 "$work/fcitx.log" >&2
  # エンジンの記録は llama.cpp の読み込みの行が多いので，それを除いて出す(入力の中身は書かれない)
  grep -v '^llama\|^ggml\|^load\|^print_info\|^init\|^llm_\|^sched\|^graph\|^common\|^create_tensor\|^done_get\|^set_abort\|^\.' "$work/engine.log" | tail -10 >&2
  pgrep -a hajime >&2 || true
  exit 1
}

# 遅いエンジン: 打ってすぐ Enter を押し，返事が遅くても文が失われないか．絞るのはコンテナの外(cgroup)なので，頼んで待つ
echo "$HAJIME_SLOW" > "$shots/limit"
for _ in $(seq 100); do [ -e "$shots/limited" ] && break; sleep 0.1; done
[ -e "$shots/limited" ] || { echo "絞れません" >&2; exit 1; }
start=$(date +%s%N)
since() { echo $((($(date +%s%N) - start) / 1000000)); }
xdotool type --delay 60 "kyouhaiitenkidesune"
echo "+$(since) ms	打った: $(text | tr '\n' '/')"
xdotool key Return
echo "+$(since) ms	Enter: $(text | tr '\n' '/')"
last=
while [ "$(since)" -lt 240000 ]; do
  now=$(text | tr '\n' '/')
  if [ "$now" != "$last" ]; then echo "+$(since) ms	$now"; last=$now; fi
  case "$now" in *ですね*) break ;; esac
  sleep 0.1
done
shot "slow-$framework"
echo "+$(since) ms	待った: $(text | tr '\n' '/')"
xdotool key a; xdotool key Return
sleep 60
echo "+$(since) ms	次の字のあと: $(text | tr '\n' '/')"
