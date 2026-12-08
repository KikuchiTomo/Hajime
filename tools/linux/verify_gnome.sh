#!/bin/sh
# 作った配布物(.deb．Fedora は .rpm)を Ubuntu 24.04 などのコンテナに入れ，GNOME(Wayland)の通しの試験(tools/linux/e2e/run-gnome.sh)を動かす．
# 画面の無い GNOME Shell の上で，IBus のエンジンと GNOME Shell の拡張が，入力位置に候補ウィンドウを出すことを確かめる．
# 使い方: tools/linux/verify_gnome.sh <配布物の置き場所> <画面を書き出すフォルダ>
#   HAJIME_GNOME_IMAGE  確かめる distro のイメージ(既定は ubuntu:24.04．Debian 系か Fedora)
#   HAJIME_E2E_ENABLE_BY_ENGINE  空でなければ，拡張を IBus のエンジンに有効にさせる(初めて使うときの動き)
#   HAJIME_E2E_SCALE  画面の拡大率(既定は 1)
#   HAJIME_VERIFY_VOLUMES・HAJIME_VERIFY_PREPARE  開発用．コンテナに足す docker の指定と，試験の前にコンテナの中で動かすコマンド
#     (入れた配布物の一部を，作業中のビルドに差し替えて確かめる)
#   HAJIME_E2E_EDITOR  入力欄の種類(gtk か qt．既定は gtk)
#   HAJIME_E2E_ANNOUNCE  空でなければ，候補の読み上げの知らせが届くことも確かめる
set -eu
dist=$(cd "${1:?"使い方: tools/linux/verify_gnome.sh <配布物の置き場所> <画面を書き出すフォルダ>"}" && pwd)
mkdir -p "$2"
shots=$(cd "$2" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
image=${HAJIME_GNOME_IMAGE:-ubuntu:24.04}
# 配布物の入れ方と，試験に要る道具は distro の系統で違う(Debian 系は .deb，Fedora は .rpm)
case "$image" in
  fedora*)
    install="dnf install -y -q /dist/hajime-ime-*.rpm gnome-shell ibus dbus-x11 dbus-daemon glib2 dconf gsettings-desktop-schemas python3-gobject gtk3 at-spi2-core python3-pyqt6 python3-dbusmock ImageMagick procps-ng google-noto-sans-cjk-fonts >/dev/null"
    ;;
  *)
    # Ubuntu の security の配信元は，パッケージの一覧と中身が食い違う時間がある(取りに行くと 404)．同じパッケージは本体の配信元にも
    # あるので，そちらから取る．それでも取れなければ，少し待って一覧を取り直してもう一度試す
    mirror="sed -i 's|http://security.ubuntu.com/ubuntu|http://archive.ubuntu.com/ubuntu|g' /etc/apt/sources.list /etc/apt/sources.list.d/*.sources 2>/dev/null || true"
    install="export DEBIAN_FRONTEND=noninteractive; $mirror; fetch() { apt-get update -qq && apt-get install -y -qq --no-install-recommends /dist/hajime-ime_*.deb gnome-shell ibus dbus-x11 dbus-daemon libglib2.0-bin dconf-service dconf-gsettings-backend gsettings-desktop-schemas python3-gi gir1.2-gtk-3.0 gir1.2-atspi-2.0 at-spi2-core \$(apt-cache show python3-pyqt6 >/dev/null 2>&1 && echo python3-pyqt6 qt6-wayland) python3-dbusmock imagemagick procps fonts-noto-cjk >/dev/null; }; fetch || { sleep 60; fetch; }"
    ;;
esac
# GNOME Shell は logind を使う．コンテナには無いので，システムの D-Bus と logind の代役(python-dbusmock)を動かしてから，
# ふつうの利用者で試験を動かす．拡張は，IBus のエンジンが初めて動いたときに有効にする(試験は先に有効にしておく)
docker run --rm --env LANG=C.UTF-8 --env HAJIME_E2E_ENABLE_BY_ENGINE="${HAJIME_E2E_ENABLE_BY_ENGINE:-}" --env HAJIME_E2E_SCALE="${HAJIME_E2E_SCALE:-1}" --env HAJIME_E2E_EDITOR="${HAJIME_E2E_EDITOR:-gtk}" --env HAJIME_E2E_ANNOUNCE="${HAJIME_E2E_ANNOUNCE:-}" \
  --volume "$dist:/dist:ro" --volume "$root/tools/linux/e2e:/e2e:ro" --volume "$shots:/shots" ${HAJIME_VERIFY_VOLUMES:-} \
  "$image" sh -c "$install && useradd -m tester && (dbus-uuidgen --ensure=/etc/machine-id || true) && mkdir -p /tmp/.X11-unix /run/dbus && chmod 1777 /tmp/.X11-unix && dbus-daemon --system --fork && (python3 -m dbusmock --system --template logind >/dev/null 2>&1 &) && sleep 2 && ${HAJIME_VERIFY_PREPARE:-true} && rm -f /shots/*.png && chmod 777 /shots && su tester -c '/e2e/run-gnome.sh /shots'"
