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
  # 入れたものは，PATH の通った場所のリンクから使えることも確かめる
  command=hajime-ime
  addon=
  shots=$2
else
  stage=$(cd "$1" && pwd)
  command=$stage/hajime-ime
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
expect_text "今日はいい天気ですね" "確定した文字が違う"
if [ -n "${HAJIME_E2E_ANNOUNCE:-}" ]; then
  # 変換して候補を出したので，選んでいる候補の読み上げが届いている
  grep -q "今日" "$work/announcements" || fail "候補の読み上げの知らせが届かない: $(tr '\n' '/' < "$work/announcements")"
  echo "読み上げの知らせ: $(wc -l < "$work/announcements") 件"
fi

# 2. 英数に切り替えると，打った字がそのまま入る(半角/全角キー)
xdotool key Zenkaku_Hankaku
sleep 0.3
xdotool type --delay 40 "abc"
sleep 0.5
expect_text "今日はいい天気ですねabc" "英数で打った文字が違う"
xdotool key Zenkaku_Hankaku
sleep 0.3

# 3. 候補ウィンドウをマウスで押して選ぶ．候補の並びは文脈で変わるので，いつも同じ場所に同じ字が出る「種類」の行のカタカナを押す．
# 押す場所は，出ている候補ウィンドウの左上からの位置で決める(入力欄の書体は distro で違うが，候補ウィンドウの書体は配布物に入れたものなので同じ)
xdotool key Return
sleep 0.3
xdotool type --delay 40 "kisha"
xdotool key space
sleep 0.5
xdotool key space
sleep 1
shot 04-click-before
panel=
for window in $(xdotool search --onlyvisible --class hajime-candidate-ui 2>/dev/null); do
  eval "$(xdotool getwindowgeometry --shell "$window")"
  # 候補のウィンドウ(分岐図)は，いっしょに出る吹き出しなどのウィンドウより幅が広い
  if [ "$WIDTH" -gt 300 ]; then panel="$X $Y"; fi
done
[ -n "$panel" ] || fail "候補ウィンドウが出ていない"
set -- $panel
xdotool mousemove $(($1 + 131)) $(($2 + 33)) click 1
sleep 1
shot 05-click-after
xdotool key Return
sleep 0.5
expect_last "キシャ" "マウスで選んだ候補が違う"
# 4. 設定の「キー配列」を Dvorak にすると，キーの位置で打つ(QWERTY の v・a・l・a の位置は，Dvorak の k・a・n・a)．
# エンジンは設定のファイルの変化を数秒おきに見ている
xdotool key Return
mkdir -p "$XDG_CONFIG_HOME/haji.men/IME"
printf '{"keyboardLayout":"dvorak"}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
# アドオンは，エンジンの返事で今の配列を知る．配列を変えてから最初のキーは前の配列で打たれるので，何もしないキーを先に送る
xdotool key Escape
sleep 0.3
xdotool type --delay 40 "vala"
sleep 0.5
xdotool key Return
sleep 0.5
expect_last "かな" "キー配列(Dvorak)で打った文字が違う"

# 5. 設定の「入力中の読みを表示」をオンにすると，変換して見せている文字の読みが，入力位置の行の上の小さなウィンドウに出る(R-31)．
# 変換して候補ウィンドウを出しても，読みのウィンドウは行の上，候補ウィンドウは行の下にあって重ならない．確定すると消える
xdotool key Return
printf '{"showsReadingWindow":true}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
xdotool key Escape
sleep 0.3
# 出ている候補ウィンドウのプロセスのウィンドウのうち，読みのウィンドウ(1 行だけの低いウィンドウ)と候補のウィンドウ(幅の広いウィンドウ)の「左 上 右 下」
reading=
panel=
windows() {
  reading=
  panel=
  for window in $(xdotool search --onlyvisible --class hajime-candidate-ui 2>/dev/null); do
    eval "$(xdotool getwindowgeometry --shell "$window")"
    if [ "$HEIGHT" -lt 70 ]; then
      reading="$X $Y $((X + WIDTH)) $((Y + HEIGHT))"
    elif [ "$WIDTH" -gt 300 ]; then
      panel="$X $Y $((X + WIDTH)) $((Y + HEIGHT))"
    fi
  done
}
# 変換は機械が混んでいると遅れるので，ウィンドウが出る(消える)まで少しずつ待つ
await() {
  for _ in $(seq 20); do
    windows
    if "$@"; then return 0; fi
    sleep 0.5
  done
  return 1
}
shown() { eval "[ -n \"\$$1\" ]"; }
hidden() { eval "[ -z \"\$$1\" ]"; }
xdotool type --delay 40 "kyouhaiitenkidesune"
sleep 1
await shown reading || fail "読みのウィンドウが出ていない"
shot 06-reading
[ -z "$panel" ] || fail "打っているあいだに候補ウィンドウが出ている"
xdotool key space
sleep 1
await shown panel || fail "候補ウィンドウが出ていない"
shot 07-reading-converted
[ -n "$reading" ] || fail "変換したあとに読みのウィンドウが出ていない"
set -- $reading $panel
# 読みのウィンドウの下の端が，候補ウィンドウの上の端より上にある(ウィンドウのまわりの影の余白は重なってよいので，ウィンドウの縦の真ん中で比べる)
[ $((($2 + $4) / 2)) -lt "$6" ] || fail "読みのウィンドウが候補ウィンドウより上に無い: 読み $reading 候補 $panel"
echo "読みのウィンドウ: $reading，候補ウィンドウ: $panel"
xdotool key Return
sleep 1
await hidden reading || fail "確定したあとも読みのウィンドウが出ている"
shot 08-reading-committed
expect_last "今日はいい天気ですね" "読みのウィンドウを出して確定した文字が違う"

# 6. 設定の「入力方式」をかな入力にすると，キーの位置で JIS かな配列のかなが入る(QWERTY の t・u の位置は「か」「な」)
xdotool key Return
printf '{"inputStyle":"kana"}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
xdotool key Escape
sleep 0.3
xdotool type --delay 40 "tu"
sleep 0.5
xdotool key Return
sleep 0.5
expect_last "かな" "かな入力で打った文字が違う"

# 6b. 設定の「入力方式」を親指シフト入力にすると，文字のキーと親指キーを同時に打って，1 つのキーの 3 つの文字を打ち分けられる．
# QWERTY の w の位置は，単独で「か」，右の親指キー(ここでは Space)と同時で「が」．親指キーを先に押しても同じ(e の位置なら「だ」)．
# 打ち分けた文字をそのまま比べるので，ライブ変換は切る(「だか」が「高」になると，「たか」と打てたのかと見分けられない)．
# 打つ間隔は xdotool の 1 回の呼び出しの中で決める．IBus はキーの時刻を知らせず届いた時刻で判定するので，判定時間は長いほうの端にする
xdotool key Return
printf '{"inputStyle":"thumbShift","thumbShiftKeys":"muhenkanSpace","thumbShiftWindow":200,"liveConversion":false}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
xdotool key Escape
sleep 0.3
xdotool keydown w sleep 0.03 keydown space sleep 0.06 keyup w keyup space
sleep 0.5
xdotool keydown space sleep 0.03 keydown e sleep 0.06 keyup space keyup e
sleep 0.5
xdotool key w
sleep 0.5
xdotool key Return
sleep 0.5
expect_last "がだか" "親指シフト入力で打った文字が違う"
# 単独の親指キー(Space)は，元の働き(変換)をする．打ってすぐ Enter を押しても，決まっていない文字を落とさない
xdotool key Return
xdotool key w
sleep 0.5
xdotool key space
sleep 1
shot 08b-thumb-shift
xdotool key Escape
sleep 0.3
xdotool key w Return
sleep 0.5
expect_last "かか" "親指シフト入力で，単独の親指キーのあとに打った文字が違う"

# 7. パスワードの入力欄では，打ったとおりの文字が入り，Space でも変換しない．候補のウィンドウも出ない(R-34)
printf '{}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
python3 "$here/password.py" "$work/password" &
started
sleep 2
xdotool search --name hajime-password windowactivate --sync
sleep 1
xdotool type --delay 40 "kyouha"
sleep 0.5
xdotool key space
sleep 1
windows
shot 09-password
[ -z "$reading$panel" ] || fail "パスワードの入力欄で，候補か読みのウィンドウが出ている"
xdotool type --delay 40 "Aa1"
sleep 0.5
[ "$(cat "$work/password" 2>/dev/null)" = "kyouha Aa1" ] || fail "パスワードの入力欄に，打ったとおりの文字が入っていない"
# ほかの入力欄に戻ると，また日本語を打てる
xdotool search --name hajime-e2e windowactivate --sync
sleep 1
xdotool key Return
xdotool type --delay 40 "kyouha"
sleep 1
xdotool key Return
sleep 0.5
expect_last "今日は" "パスワードの入力欄から戻ったあとの文字が違う"

# 8. 右の Alt の単独押しに切り替えを割り当てると，日本語と英数が入れ替わる．ほかのキーと組み合わせたときは切り替わらない(R-09)
xdotool key Return
printf '{"keymap":[{"state":"anywhere","key":"RightAlt","command":"toggleMode"},{"state":"anywhere","key":"Enter","command":"commit"}]}' \
  > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
# 割り当てたことは，エンジンの返事でアドオンに届く．何もしないキーを先に送る
xdotool key Escape
sleep 0.3
xdotool key Alt_R
sleep 0.5
xdotool type --delay 40 "abc"
sleep 0.5
xdotool key Alt_R
sleep 0.5
xdotool keydown Alt_R key F3 keyup Alt_R
sleep 0.5
xdotool type --delay 40 "kana"
sleep 0.5
xdotool key Return
sleep 0.5
expect_last "abcかな" "右の Alt で切り替えて打った文字が違う"

# 9. コマンド hajime-ime で，外から入力モード・設定・ユーザー辞書を変えられる(R-40)
printf '{}' > "$XDG_CONFIG_HOME/haji.men/IME/settings.json"
sleep 4
[ "$("$command" mode)" = japanese ] || fail "コマンドで読んだ入力モードが違う: $("$command" mode 2>&1)"
xdotool key Return
"$command" mode direct || fail "コマンドで英数に切り替えられない"
xdotool type --delay 40 "abc"
sleep 0.5
"$command" mode toggle || fail "コマンドで日本語に切り替えられない"
xdotool type --delay 40 "kana"
sleep 0.5
xdotool key Return
sleep 0.5
expect_last "abcかな" "コマンドで切り替えて打った文字が違う"
# 組み立て中に切り替えると，入力中の文字は確定する(切り替えのキーと同じ)．もうそのモードなら，組み立てを続ける
xdotool key Return
xdotool type --delay 40 "ka"
sleep 0.5
"$command" mode japanese || fail "もう日本語のときに，コマンドが失敗する"
xdotool type --delay 40 "na"
sleep 0.5
"$command" mode direct || fail "組み立て中に，コマンドで英数に切り替えられない"
xdotool type --delay 40 "x"
sleep 0.5
expect_last "かなx" "組み立て中にコマンドで切り替えた文字が違う"
"$command" mode japanese || fail "コマンドで日本語に戻せない"
"$command" status --json | grep -q '"mode":"japanese","running":true' || fail "コマンドの status が違う: $("$command" status --json 2>&1)"
[ "$("$command" status | sed -n 's/^version	//p')" = "$("$command" version)" ] || fail "コマンドとエンジンのバージョンが違う"
# 登録した語は，次の変換から候補の先頭に出る
printf 'つうしけん\t通試験\n' | "$command" dictionary add - || fail "コマンドでユーザー辞書に追加できない"
"$command" settings set liveConversion false || fail "コマンドで設定を変えられない"
[ "$("$command" settings get liveConversion)" = false ] || fail "コマンドで変えた設定が残っていない"
xdotool key Return
xdotool type --delay 40 "tuushikenn"
sleep 0.5
xdotool key space
sleep 1
xdotool key Return
sleep 0.5
expect_last "通試験" "コマンドで登録した語に変換できない"
"$command" dictionary remove つうしけん 通試験 || fail "コマンドでユーザー辞書から削除できない"
if "$command" dictionary list | grep -q つうしけん; then fail "コマンドで削除した語が残っている"; fi
# エンジンは，コマンドの実行ファイルからの頼みだけを受ける．写したものからは受けない
cp "$(readlink -f "$(command -v "$command")")" "$work/copied"
if "$work/copied" settings get liveConversion >/dev/null 2>&1; then fail "別の場所に写したコマンドから，設定を読めてしまう"; fi

echo "通しの試験が通りました: $(text)"
