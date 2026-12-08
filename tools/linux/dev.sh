#!/bin/sh
# Linux 版を手元でビルドして確かめる環境(tools/linux/Dockerfile)の中でコマンドを動かす．
# リポジトリを /work に，リポジトリの 1 つ上の models/(make fetch-models の置き場所)を /models に見せる．
# 作ったファイルが手元の利用者のものになるよう，手元と同じ利用者の番号で動かす．
#
# 使い方: tools/linux/dev.sh [コマンド ...](省くとシェルを開く)
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
image=hajime-linux-dev
docker build --quiet --tag "$image" --file "$root/tools/linux/Dockerfile" "$root/tools/linux" >/dev/null
mkdir -p "$root/../models" "$root/build/linux-home"
tty=
if [ -t 0 ]; then tty=--tty; fi
exec docker run --rm --interactive $tty \
    --user "$(id -u):$(id -g)" \
    --env HOME=/work/build/linux-home \
    --env MODELS_DIR=/models \
    --volume "$root:/work" \
    --volume "$(cd "$root/../models" && pwd):/models" \
    --workdir /work \
    "$image" "${@:-bash}"
