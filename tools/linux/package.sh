#!/bin/sh
# Linux 版の配布物(.deb・.rpm・Arch 向けの tar)を作る．apps/linux/packaging/Dockerfile の環境の中で動かす
# (tools/linux/package-in-docker.sh が，その環境を作って中でこれを動かす)．
# 作る実行ファイルは 1 組で，distro ごとのパッケージには同じものを入れる．違うのは Fcitx 5 のアドオンの置き場所だけ:
#   Debian 系  /usr/lib/x86_64-linux-gnu/fcitx5   RedHat 系  /usr/lib64/fcitx5   Arch  /usr/lib/fcitx5
#
# 使い方: tools/linux/package.sh <出力の場所>
#   MODELS_DIR  Zenzai のモデルと辞書の置き場所(無ければ取得する．既定: リポジトリの 1 つ上の models/)
#   WORK_DIR    ビルドの作業の場所(既定: build/linux-package)
#   HAJIME_OWN_ENGINE=1  azooKey の fork と llama.cpp を組み込まず，自作のかな漢字変換のエンジンと自作の推論エンジンだけで作る．
#                        辞書(HJCD)は CONVERTER_DICTIONARY(既定: MODELS_DIR/hajime-converter-dictionary-0.6.2/dictionary.hjcd)
#
# バージョン(tools/release/version.sh linux)がリリース候補(0.5.0-rc1)のときは，パッケージの道具が正式版 0.5.0 より前と比べる形にする:
#   .deb・.rpm の Version  0.5.0~rc1(dpkg と rpm は「~」を何よりも前に並べる)
#   Arch の pkgver         0.5.0rc1(pacman の vercmp は 0.5.0rc1 < 0.5.0．pkgver にハイフンは使えない)
# ファイルの名前には「~」を使わず，0.5.0-rc1 にする(配る Worker が配れる文字だけ．tools/release/checksums.sh)．正式版はどれも 0.5.0
set -eu
output=${1:?"使い方: tools/linux/package.sh <出力の場所>"}
root=$(cd "$(dirname "$0")/../.." && pwd)
work=${WORK_DIR:-"$root/build/linux-package"}
models=${MODELS_DIR:-"$root/../models"}
version=$("$root/tools/release/version.sh" linux)
number=$("$root/tools/release/version.sh" linux number)
label=$("$root/tools/release/version.sh" linux label)
package_version=$number${label:+~$label}
arch_version=$number$label
packaging=$root/apps/linux/packaging
# 入れる先．エンジン・候補ウィンドウ・llama.cpp のライブラリ・モデル・辞書をまとめて置く
prefix=/usr/lib/hajime-ime
mkdir -p "$output" "$work"
output=$(cd "$output" && pwd)

case "$(uname -m)" in
  x86_64) deb_arch=amd64 rpm_arch=x86_64 multiarch=x86_64-linux-gnu ;;
  *) echo "この CPU の配布物はまだ作れません: $(uname -m)" >&2; exit 1 ;;
esac

own=${HAJIME_OWN_ENGINE:-0}
# 1. llama.cpp とモデルと辞書(自作のエンジンだけで作るときは llama.cpp と AI のモデルを使わない)
if [ "$own" != 1 ]; then
  # 前に作ったものは，作り方と差分が同じときだけ使う(差分を足したのに，古いライブラリを配らないように)
  llama_recipe=$(cat "$root/tools/linux/build_llama.sh" "$root"/tools/llama/patches/*.patch | sha256sum | cut -d' ' -f1)
  if [ ! -e "$work/llama/libllama.so" ] || [ "$(cat "$work/llama/recipe.sha256" 2>/dev/null)" != "$llama_recipe" ]; then
    "$root/tools/linux/build_llama.sh" "$work/llama"
    echo "$llama_recipe" > "$work/llama/recipe.sha256"
  fi
fi
# 自作のエンジンだけで作るときは，Zenzai と Jinen のモデルを取らない(nihongoKit・言語モデル・探索のデータは取る)．
# 辞書は自作のエンジンの辞書の束(Mozc を土台にしたもの)
HAJIME_SKIP_AI_MODELS="$own" "$root/tools/models/fetch_zenzai.sh" "$models"
if [ "$own" = 1 ]; then
  "$root/tools/dictionary/fetch_converter_dictionary.sh" "$models"
else
  "$root/tools/dictionary/fetch_dictionary.sh" "$models"
fi

# 2. エンジン．Swift のランタイムは実行ファイルに入れ，入れた先に Swift が無くても動くようにする
# C++ との相互運用のライブラリ(libswiftCxx.a・libswiftCxxStdlib.a)は，静的なライブラリの場所ではなく，ふつうのライブラリの場所にだけある．
# その場所も探させる(ほかのライブラリは，先に探す静的なライブラリの場所で見つかる)
swift_lib=$(dirname "$(dirname "$(command -v swift)")")/lib/swift/linux
# エンジンと，ほかの道具から操作するコマンド(R-40)
if [ "$own" = 1 ]; then
  # azooKey の fork を組み込まない(Package.swift の trait AzooKey と Zenzai を切る)
  traits=--disable-default-traits
  llama_flags=
else
  traits=
  llama_flags="-Xlinker -L$work/llama"
fi
for product in hajime-engine-host hajime-ime; do
  # shellcheck disable=SC2086 # traits と llama_flags は空か，分けて渡す引数
  swift build --package-path "$root/core" --scratch-path "$work/swift" -c release --static-swift-stdlib $traits \
    --product "$product" $llama_flags -Xlinker "-L$swift_lib"
done
# shellcheck disable=SC2086
swift_bin=$(swift build --package-path "$root/core" --scratch-path "$work/swift" -c release $traits --show-bin-path)

# 3. 候補ウィンドウ・設定の画面と，Fcitx 5 のアドオン・IBus のエンジン
(cd "$root/apps/windows" && CARGO_TARGET_DIR="$work/target" cargo build --locked --release -p candidate-ui -p settings)
cmake -S "$root/apps/linux/fcitx5" -B "$work/fcitx5" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
  -DHAJIME_ENGINE_PATH="$prefix/hajime-engine-host" -DHAJIME_VERSION="$version"
cmake --build "$work/fcitx5"
# IBus のエンジン(GNOME など，IBus を入力の枠組みにしているデスクトップで使う)
cmake -S "$root/apps/linux/ibus" -B "$work/ibus" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
  -DHAJIME_PREFIX="$prefix" -DHAJIME_VERSION="$version"
cmake --build "$work/ibus"

# 4. 配布物の中身を集める
HAJIME_OWN_ENGINE="$own" LLAMA_DIR="$work/llama" MODELS_DIR="$models" RUST_TARGET_DIR="$work/target" SWIFT_BIN_DIR="$swift_bin" \
  "$root/tools/linux/stage.sh" "$work/stage"
strip --strip-unneeded "$work/stage/hajime-candidate-ui" "$work/stage/hajime-settings" "$work/stage/hajime-engine-host" "$work/stage/hajime-ime"
addon=$work/fcitx5/hajime.so
ibus=$work/ibus/ibus-engine-hajime
strip --strip-unneeded "$addon" "$ibus"

# distro ごとの置き場所に並べる．$1 は並べる先，$2 は Fcitx 5 のアドオンの置き場所，$3 はライセンスの置き場所
layout() {
  tree=$1 addon_dir=$2 license_dir=$3
  rm -rf "$tree"
  mkdir -p "$tree$prefix" "$tree$addon_dir" "$tree/usr/share/fcitx5/addon" "$tree/usr/share/fcitx5/inputmethod" "$tree$license_dir"
  cp -R "$work/stage/." "$tree$prefix/"
  install -m 755 "$packaging/finish-install" "$packaging/install-id" "$tree$prefix/"
  # コマンドを PATH の通った場所から使えるようにする．エンジンは実行ファイルの場所で見分けるので，写さずにリンクにする
  mkdir -p "$tree/usr/bin"
  ln -s "../lib/hajime-ime/hajime-ime" "$tree/usr/bin/hajime-ime"
  # ライセンスの表示は distro の決まった場所に置く
  mv "$tree$prefix/LICENSE.txt" "$tree$license_dir/LICENSE"
  # 謝辞は，設定の画面の「情報」が自分と同じフォルダから読むので，両方に置く
  cp "$tree$prefix/THIRD_PARTY_NOTICES.md" "$tree$license_dir/"
  install -m 644 "$addon" "$tree$addon_dir/hajime.so"
  sed "s/@VERSION@/$version/" "$root/apps/linux/fcitx5/conf/addon.conf" > "$tree/usr/share/fcitx5/addon/hajime.conf"
  install -m 644 "$root/apps/linux/fcitx5/conf/inputmethod.conf" "$tree/usr/share/fcitx5/inputmethod/hajime.conf"
  install -m 755 "$ibus" "$tree$prefix/ibus-engine-hajime"
  install -D -m 644 "$work/ibus/hajime.xml" "$tree/usr/share/ibus/component/hajime.xml"
  # GNOME の Wayland で候補ウィンドウを出す GNOME Shell の拡張(IBus のエンジンが，初めて使うときに有効にする)．GNOME Shell 45 以降の作り
  mkdir -p "$tree/usr/share/gnome-shell/extensions"
  cp -r "$root/apps/linux/gnome-shell/hajime-ime@haji.men" "$tree/usr/share/gnome-shell/extensions/"
  # GNOME Shell 42〜44 は拡張の作りが違うので，同じ中身を古い作りに直したものも入れる(GNOME Shell は自分の版に合うほうだけを動かす)
  python3 "$root/tools/linux/legacy_extension.py" "$root/apps/linux/gnome-shell/hajime-ime@haji.men" \
    "$tree/usr/share/gnome-shell/extensions/hajime-ime-legacy@haji.men"
  chmod -R u=rwX,go=rX "$tree/usr/share/gnome-shell/extensions"
  # アプリの一覧から設定の画面を開けるようにする
  install -D -m 644 "$packaging/hajime-ime-settings.desktop" "$tree/usr/share/applications/hajime-ime-settings.desktop"
  # ログインのたびにエンジンを起動しておき(最初のキーでモデルを読み込むのを待たせない)，初期設定が済んでいなければウィザードを出す
  # (Windows の HKLM の Run と同じ役．ADR 0015)．エンジンはもう動いていればすぐ終わり，ウィザードは済んでいればウィンドウを出さずに終わる
  install -D -m 644 "$packaging/hajime-ime-engine.desktop" "$tree/etc/xdg/autostart/hajime-ime-engine.desktop"
  install -D -m 644 "$packaging/hajime-ime-setup.desktop" "$tree/etc/xdg/autostart/hajime-ime-setup.desktop"
  for size in 48 128 256; do
    install -D -m 644 "$root/apps/linux/icons/hajime-ime-$size.png" "$tree/usr/share/icons/hicolor/${size}x${size}/apps/hajime-ime.png"
  done
  # SwiftPM のリソースには書き込めないファイルがある．パッケージの中身は持ち主が書き込める権限にそろえる
  chmod -R u+w,go-w "$tree"
  find "$tree" -type d -exec chmod 755 {} +
}

# 5. .deb
deb=$work/deb
layout "$deb" "/usr/lib/$multiarch/fcitx5" /usr/share/doc/hajime-ime
mkdir -p "$deb/DEBIAN"
# /etc の下のファイルは，管理者が書き換えたものを更新で上書きしない
(cd "$deb" && find etc -type f | sed 's|^|/|' | sort) > "$deb/DEBIAN/conffiles"
size=$(du -sk "$deb" | cut -f1)
sed -e "s/@VERSION@/$package_version/" -e "s/@ARCH@/$deb_arch/" -e "s/@SIZE@/$size/" "$packaging/deb/control" > "$deb/DEBIAN/control"
install -m 755 "$packaging/deb/postinst" "$packaging/deb/prerm" "$packaging/deb/postrm" "$deb/DEBIAN/"
dpkg-deb --root-owner-group --build "$deb" "$output/hajime-ime_${version}_${deb_arch}.deb" >/dev/null

# 6. .rpm(作った中身をそのまま入れる)
rpm=$work/rpm
layout "$rpm/root" /usr/lib64/fcitx5 /usr/share/licenses/hajime-ime
rm -rf "$rpm/out"
rpmbuild -bb --quiet --define "_topdir $rpm/build" --define "hajime_version $package_version" --define "hajime_root $rpm/root" \
  --define "_rpmdir $rpm/out" --target "$rpm_arch" "$packaging/rpm/hajime-ime.spec"
# rpmbuild の付ける名前(hajime-ime-0.5.0~rc1-1.x86_64.rpm)の「~」を外す
cp "$rpm/out/$rpm_arch/hajime-ime-$package_version-1.$rpm_arch.rpm" "$output/hajime-ime-$version-1.$rpm_arch.rpm"

# 7. Arch 向けの中身(tar)．PKGBUILD(apps/linux/packaging/arch)がこれを取ってきてパッケージにする
arch=$work/arch
layout "$arch" /usr/lib/fcitx5 /usr/share/licenses/hajime-ime
install -D -m 644 -t "$arch/usr/share/libalpm/hooks" "$packaging/arch/hajime-ime-verify.hook" "$packaging/arch/hajime-ime-forget.hook" "$packaging/arch/hajime-ime-login.hook"
tar --zstd --owner=0 --group=0 --numeric-owner -C "$arch" -cf "$output/hajime-ime-${version}-linux-x86_64.tar.zst" usr etc
sum=$(sha256sum "$output/hajime-ime-${version}-linux-x86_64.tar.zst" | cut -d' ' -f1)
sed -e "s/@PKGVER@/$arch_version/" -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sum/" "$packaging/arch/PKGBUILD.in" > "$output/PKGBUILD"

echo "作りました: $output"
ls -l "$output"
