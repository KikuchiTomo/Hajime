#!/bin/sh
# 自前のモデル nihongoKit(自作の推論エンジンで動かし，変換の候補を選び直す)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# モデルはリポジトリの外(tools/models/fetch_models.sh の置き場所)にある．無ければ入れずに終わる(nihongoKit なしのかな漢字変換のエンジンだけで動く)
set -eu
destination="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/NihongoKit"
file=nihongoKit-matsu-mv6e-Q4_K_M.gguf
model="${SRCROOT}/../../../models/$file"
if [ -f "$model" ]; then
  mkdir -p "$destination"
  cp -f "$model" "$destination/"
  echo "nihongoKit を入れました: $file"
else
  echo "warning: nihongoKit がありません: ${file}．tools/models/fetch_models.sh で取得してください"
fi
