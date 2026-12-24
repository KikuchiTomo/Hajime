#!/bin/sh
# 作ったパッケージを distro のコンテナに入れ，通しの試験(tools/linux/e2e/run.sh)を Fcitx 5 と IBus のそれぞれで動かす．
# 使い方: tools/linux/verify_package.sh <distro> <配布物の置き場所> <画面を書き出すフォルダ>
#   distro: ubuntu-22.04 ubuntu-24.04 debian-12 fedora archlinux
set -eu
distro=${1:?"使い方: tools/linux/verify_package.sh <distro> <配布物の置き場所> <画面を書き出すフォルダ>"}
dist=$(cd "$2" && pwd)
mkdir -p "$3"
shots=$(cd "$3" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)

# 通しの試験に要るもの(仮想の画面・ウィンドウの管理・キーを打つ道具・GTK の入力欄)と，パッケージの入れ方
apt_tools="xvfb xauth xdotool openbox dbus-x11 imagemagick python3-gi gir1.2-gtk-3.0 fcitx5 fcitx5-frontend-gtk3 ibus ibus-gtk3 fonts-noto-cjk fonts-noto-color-emoji procps"
case "$distro" in
  ubuntu-22.04) image=ubuntu:22.04 ;;
  ubuntu-24.04) image=ubuntu:24.04 ;;
  debian-12) image=debian:12 ;;
  fedora) image=fedora:latest ;;
  archlinux) image=archlinux:latest ;;
  *) echo "知らない distro: $distro" >&2; exit 2 ;;
esac
case "$distro" in
  ubuntu-* | debian-*)
    install="export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq --no-install-recommends /dist/hajime-ime_*.deb $apt_tools >/dev/null"
    again="/e2e/reinstall.sh 'apt-get remove -y hajime-ime' 'apt-get install -y --no-install-recommends /dist/hajime-ime_*.deb'"
    ;;
  fedora)
    install="dnf install -y -q /dist/hajime-ime-*.rpm xorg-x11-server-Xvfb xdotool openbox dbus-x11 ImageMagick python3-gobject gtk3 fcitx5 fcitx5-gtk ibus ibus-gtk3 google-noto-sans-cjk-fonts google-noto-color-emoji-fonts procps-ng >/dev/null"
    again="/e2e/reinstall.sh 'rpm -e hajime-ime' 'dnf install -y /dist/hajime-ime-*.rpm'"
    ;;
  archlinux)
    # PKGBUILD は GitHub のリリースから tar を取る．ここでは作ったばかりの tar を隣に置いて使わせる(makepkg は root では動かない)
    install="pacman -Syu --noconfirm --needed base-devel xorg-server-xvfb xdotool openbox imagemagick python-gobject gtk3 fcitx5 fcitx5-gtk ibus noto-fonts-cjk noto-fonts-emoji procps-ng >/dev/null && useradd -m builder && cp /dist/PKGBUILD /dist/*.tar.zst /home/builder/ && chown -R builder /home/builder && su builder -c 'cd /home/builder && makepkg --noconfirm >/dev/null' && pacman -U --noconfirm /home/builder/hajime-ime-bin-*.pkg.tar.zst >/dev/null"
    again="/e2e/reinstall.sh 'pacman -R --noconfirm hajime-ime-bin' 'pacman -U --noconfirm /home/builder/hajime-ime-bin-*.pkg.tar.zst'"
    ;;
esac

# コンテナには D-Bus の機械の番号が無いことがある(Fcitx 5 は D-Bus が要る)．無ければ作ってから，ふつうの利用者で試験を動かす
docker run --rm \
  --volume "$dist:/dist:ro" --volume "$root/tools/linux/e2e:/e2e:ro" --volume "$shots:/shots" \
  "$image" sh -c "$install && $again && useradd -m tester 2>/dev/null; (dbus-uuidgen --ensure=/etc/machine-id || true) && chmod 777 /shots && su tester -c '/e2e/run.sh --installed /shots && HAJIME_E2E_FRAMEWORK=ibus /e2e/run.sh --installed /shots/ibus'"
