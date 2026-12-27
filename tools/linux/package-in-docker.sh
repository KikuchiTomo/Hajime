#!/bin/sh
# Linux 版の配布物を，ビルド用の環境(apps/linux/packaging/Dockerfile．Ubuntu 22.04)の中で作る．
# 使い方: tools/linux/package-in-docker.sh [出力の場所(既定: build/linux-package/dist)]
#   WORK_SUBDIR  ビルドの作業の場所(リポジトリからの相対．既定: build/linux-package)
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
output=${1:-"$root/build/linux-package/dist"}
image=hajime-linux-package
docker build --quiet --tag "$image" "$root/apps/linux/packaging" >/dev/null
mkdir -p "$root/../models" "$root/build/linux-package/home" "$output"
output=$(cd "$output" && pwd)
exec docker run --rm \
    --user "$(id -u):$(id -g)" \
    --env HOME=/work/build/linux-package/home \
    --env MODELS_DIR=/models \
    --env WORK_DIR="/work/${WORK_SUBDIR:-build/linux-package}" \
    --volume "$root:/work" \
    --volume "$(cd "$root/../models" && pwd):/models" \
    --volume "$output:/dist" \
    --workdir /work \
    "$image" tools/linux/package.sh /dist
