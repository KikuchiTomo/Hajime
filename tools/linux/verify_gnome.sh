#!/bin/sh
# 作った .deb を Ubuntu 24.04 のコンテナに入れ，GNOME(Wayland)の通しの試験(tools/linux/e2e/run-gnome.sh)を動かす．
# 画面の無い GNOME Shell の上で，IBus のエンジンと GNOME Shell の拡張が，入力位置に候補ウィンドウを出すことを確かめる．
# 使い方: tools/linux/verify_gnome.sh <配布物の置き場所> <画面を書き出すフォルダ>
#   HAJIME_GNOME_IMAGE  確かめる distro のイメージ(既定は ubuntu:24.04．Debian 系)
#   HAJIME_E2E_ENABLE_BY_ENGINE  空でなければ，拡張を IBus のエンジンに有効にさせる(初めて使うときの動き)
#   HAJIME_E2E_SCALE  画面の拡大率(既定は 1)
set -eu
dist=$(cd "${1:?"使い方: tools/linux/verify_gnome.sh <配布物の置き場所> <画面を書き出すフォルダ>"}" && pwd)
mkdir -p "$2"
shots=$(cd "$2" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
image=${HAJIME_GNOME_IMAGE:-ubuntu:24.04}
tools="gnome-shell ibus dbus-x11 dbus-daemon libglib2.0-bin dconf-service dconf-gsettings-backend gsettings-desktop-schemas python3-gi gir1.2-gtk-3.0 python3-dbusmock imagemagick procps fonts-noto-cjk"
# GNOME Shell は logind を使う．コンテナには無いので，システムの D-Bus と logind の代役(python-dbusmock)を動かしてから，
# ふつうの利用者で試験を動かす．拡張は，IBus のエンジンが初めて動いたときに有効にする(試験は先に有効にしておく)
docker run --rm --env LANG=C.UTF-8 --env HAJIME_E2E_ENABLE_BY_ENGINE="${HAJIME_E2E_ENABLE_BY_ENGINE:-}" --env HAJIME_E2E_SCALE="${HAJIME_E2E_SCALE:-1}" \
  --volume "$dist:/dist:ro" --volume "$root/tools/linux/e2e:/e2e:ro" --volume "$shots:/shots" \
  "$image" sh -c "export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq --no-install-recommends /dist/hajime-ime_*.deb $tools >/dev/null && useradd -m tester && (dbus-uuidgen --ensure=/etc/machine-id || true) && mkdir -p /tmp/.X11-unix /run/dbus && chmod 1777 /tmp/.X11-unix && dbus-daemon --system --fork && (python3 -m dbusmock --system --template logind >/dev/null 2>&1 &) && sleep 2 && chmod 777 /shots && su tester -c '/e2e/run-gnome.sh /shots'"
