# Linux 版を手元でビルドして確かめる環境(docs/dev/adr/0012-linux.md)．CI Linux と同じ Swift のイメージに，
# Rust(版は rust-toolchain.toml)と Fcitx 5 の開発用ファイル，画面の無い機械で動かして確かめる道具(Xvfb など)を足す．
#   tools/linux/dev.sh <コマンド>     このリポジトリを /work に見せて，中でコマンドを動かす
FROM swift:6.3.3-noble@sha256:c2f3ac2eb806ce43f68859c3d52bd3bb1cfc88672fb3a948b76e136d98e39278

ARG RUST_VERSION=1.90.0
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install --yes --no-install-recommends \
        ca-certificates curl git make cmake ninja-build g++ pkg-config python3 file zip unzip xz-utils \
        libfcitx5core-dev libfcitx5config-dev libfcitx5utils-dev fcitx5 fcitx5-frontend-gtk3 fcitx5-modules \
        libcairo2-dev libpango1.0-dev libxcb1-dev libxcb-shape0-dev libxcb-xfixes0-dev libxcb-randr0-dev libxcb-render0-dev \
        libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev wayland-protocols libhunspell-dev hunspell-en-us \
        libvulkan-dev glslc \
        xvfb xauth xdotool x11-utils x11-xserver-utils dbus dbus-x11 imagemagick openbox \
        libgtk-3-0 libgtk-3-bin gir1.2-gtk-3.0 python3-gi \
        fonts-noto-cjk fonts-noto-color-emoji \
        dpkg-dev fakeroot rpm lintian \
    && rm -rf /var/lib/apt/lists/*

# 候補ウィンドウと設定の画面(GTK 3)の開発用ファイルと，IBus のエンジンの開発用ファイル(通しの試験のために IBus そのものも入れる)
RUN apt-get update && apt-get install --yes --no-install-recommends libgtk-3-dev at-spi2-core libibus-1.0-dev ibus ibus-gtk3 libzinnia0 tegaki-zinnia-japanese \
    && rm -rf /var/lib/apt/lists/*

# Wayland の入力欄に候補のウィンドウを出す機能(apps/linux/fcitx5/src/waylandpopup.cpp)の開発用ファイル(Fcitx 5 の wayland のモジュールのヘッダー)と，
# 画面の無い機械で Wayland の通しの試験(tools/linux/e2e/run-wayland.sh)を動かす道具(sway・画面を撮る grim・キーを打つ wtype)
RUN apt-get update && apt-get install --yes --no-install-recommends fcitx5-modules-dev sway grim wtype \
    && rm -rf /var/lib/apt/lists/*

# Rust は利用者ごとの場所ではなく共通の場所に入れ，どの利用者の番号で動かしても使えるようにする
ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" --component rustfmt,clippy \
    && chmod -R a+rwX /opt/rustup /opt/cargo
WORKDIR /work
