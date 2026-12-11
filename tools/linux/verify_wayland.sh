#!/bin/sh
# 作った .deb を Debian 13 のコンテナに入れ，Wayland の通しの試験(tools/linux/e2e/run-wayland.sh)を動かす．
# 入力位置に入力メソッドのウィンドウを出せる sway は 1.10 からなので，それを持つ distro で確かめる(Ubuntu 24.04 の sway は 1.9)．
# 使い方: tools/linux/verify_wayland.sh <配布物の置き場所> <画面を書き出すフォルダ>
#   HAJIME_E2E_SCALE  画面の拡大率(既定は 1)
#   HAJIME_E2E_ANNOUNCE  空でなければ，候補の読み上げの知らせが届くことも確かめる
set -eu
dist=$(cd "${1:?"使い方: tools/linux/verify_wayland.sh <配布物の置き場所> <画面を書き出すフォルダ>"}" && pwd)
mkdir -p "$2"
shots=$(cd "$2" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
tools="sway xwayland grim wtype fcitx5 python3-gi gir1.2-gtk-3.0 gir1.2-atspi-2.0 at-spi2-core libglib2.0-bin gsettings-desktop-schemas dbus-x11 imagemagick procps fonts-noto-cjk fonts-noto-color-emoji"
# コンテナには D-Bus の機械の番号が無いことがある(Fcitx 5 は D-Bus が要る)．無ければ作ってから，ふつうの利用者で試験を動かす
docker run --rm \
  --env HAJIME_E2E_SCALE="${HAJIME_E2E_SCALE:-1}" --env HAJIME_E2E_ANNOUNCE="${HAJIME_E2E_ANNOUNCE:-}" \
  --volume "$dist:/dist:ro" --volume "$root/tools/linux/e2e:/e2e:ro" --volume "$shots:/shots" \
  debian:13 sh -c "export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq --no-install-recommends /dist/hajime-ime_*.deb $tools >/dev/null && useradd -m tester; mkdir -p /tmp/.X11-unix; chmod 1777 /tmp/.X11-unix; (dbus-uuidgen --ensure=/etc/machine-id || true) && chmod 777 /shots && su tester -c '/e2e/run-wayland.sh --installed /shots'"
