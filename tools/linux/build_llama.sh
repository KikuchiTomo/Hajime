#!/bin/sh
# Zenzai が使う llama.cpp の Linux 向けのビルドを，azooKey の llama.cpp(b9637-azookey.1)に Hajime IME の改変を足した版(b9637-azookey.1-hajime.1)のソースから作る．
# 公式のビルドは zenz の語の分け方(gpt2-small-japanese-char)を知らず，zenz のモデルを読めない．そのため azooKey の改変を含むソースからビルドする．
# エンジン(core)の AzooKeyKanaKanjiConverter は Linux では llama.cpp をシステムのライブラリとして探すので，
# 出力の場所をリンクの探す場所(swift build -Xlinker -L<場所>)と実行時の探す場所(エンジンと同じフォルダか LD_LIBRARY_PATH)に足して使う．
# CPU の命令ごとに libggml-cpu-*.so を作り，エンジンは libllama.so と同じ場所から合うものを実行時に選んで読む(GGML_BACKEND_DL)．
# OpenMP は使わない(ggml のスレッドプールを使い，OpenMP のランタイムを配らない)．作り方は Windows(tools/windows/build_llama.ps1)と同じ．
# 版を変えるときは，tools/windows/build_llama.ps1 と，AzooKeyKanaKanjiConverter の Sources/llama.cpp のヘッダーと，macOS で使う xcframework の版を合わせる．
# ソースには tools/llama/patches の差分を当てる．
#
# 使い方: tools/linux/build_llama.sh <出力の場所>
set -eu
output=${1:?"使い方: tools/linux/build_llama.sh <出力の場所>"}

# タグ b9637-azookey.1-hajime.1 のコミット(MIT．THIRD_PARTY_NOTICES.md の llama.cpp)
repository=https://github.com/KikuchiTomo/llama.cpp
commit=b3ae5413d9ed578b79a8baf2dfce4fb2212f9b15

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
source=$work/source
build=$work/build
mkdir -p "$source"

# タグは付け替えられるので，コミットの ID で取得し，取得したものがそのコミットかを確かめる
git -C "$source" init --quiet
git -C "$source" fetch --quiet --depth 1 "$repository" "$commit"
git -C "$source" checkout --quiet FETCH_HEAD
actual=$(git -C "$source" rev-parse HEAD)
if [ "$actual" != "$commit" ]; then
  echo "llama.cpp のコミットが違います: $actual" >&2
  exit 1
fi
# Hajime IME の追加の差分を当てる(tools/llama/patches．Windows と同じもの)．当たらなければここで失敗する
patches=$(CDPATH= cd -- "$(dirname -- "$0")/../llama/patches" && pwd)
for patch in "$patches"/*.patch; do
  echo "差分を当てます: $(basename "$patch")"
  git -C "$source" apply "$patch"
done

# 実行時にほかのライブラリを，自分と同じ場所から探す($ORIGIN)．エンジンと同じフォルダに置けば，LD_LIBRARY_PATH は要らない
cmake -S "$source" -B "$build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_BUILD_RPATH_USE_ORIGIN=ON \
  -DCMAKE_INSTALL_RPATH='$ORIGIN' \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
  -DBUILD_SHARED_LIBS=ON \
  -DGGML_NATIVE=OFF \
  -DGGML_BACKEND_DL=ON \
  -DGGML_CPU_ALL_VARIANTS=ON \
  -DGGML_OPENMP=OFF \
  -DGGML_RPC=OFF \
  -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_APP=OFF \
  -DLLAMA_BUILD_UI=OFF \
  -DLLAMA_OPENSSL=OFF
cmake --build "$build"

mkdir -p "$output"
# 版の付いた名前(libllama.so.0 など)とその別名も，そのまま写す
find "$build/bin" -maxdepth 1 \( -type f -o -type l \) -name '*.so*' -exec cp -P {} "$output/" \;
for file in libllama.so libggml.so libggml-base.so libggml-cpu-x64.so libggml-cpu-sandybridge.so libggml-cpu-haswell.so; do
  if [ ! -e "$output/$file" ]; then
    echo "$file がありません" >&2
    exit 1
  fi
done
echo "ビルドしました: $output"
ls -l "$output"
