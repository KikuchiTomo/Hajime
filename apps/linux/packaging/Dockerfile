# Linux 版の配布物をビルドする環境(docs/dev/adr/0012-linux.md)．
# 対応する distro のうち，いちばん古い glibc と Fcitx 5 を持つ Ubuntu 22.04 でビルドする．ここで作った実行ファイルは，
# それより新しい glibc の distro(Debian 12 以降・Fedora・Arch など)でも動く．.deb・.rpm・Arch のパッケージには同じ実行ファイルを入れる
FROM swift:6.3.3-jammy@sha256:8346ae8fdc6f1dcd4c2b228b9eb7e55ef98743a4abead5765b806b0bcae74de5

ARG RUST_VERSION=1.90.0
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install --yes --no-install-recommends \
        ca-certificates curl git make cmake ninja-build g++ pkg-config python3 perl file xz-utils zstd \
        libfcitx5core-dev libfcitx5config-dev libfcitx5utils-dev fcitx5-modules-dev libwayland-dev \
        libgtk-3-dev libibus-1.0-dev \
        dpkg-dev fakeroot rpm \
    && rm -rf /var/lib/apt/lists/*

# Rust は共通の場所に入れ，どの利用者の番号で動かしても使えるようにする
ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
    && chmod -R a+rwX /opt/rustup /opt/cargo
WORKDIR /work
