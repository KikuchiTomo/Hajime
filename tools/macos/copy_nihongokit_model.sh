#!/bin/sh
# 自前のモデル nihongoKit(仲裁役．Zenzai を使わない変換で古典エンジンの上位の候補を選び直す)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# モデルはリポジトリの外(tools/models/fetch_zenzai.sh の置き場所)にある．無ければ入れずに終わる(nihongoKit なしの古典エンジンだけで動く)
set -eu
destination="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/NihongoKit"
file=nihongoKit-matsu-ema48000-Q4_K_M.gguf
model="${SRCROOT}/../../../models/$file"
if [ -f "$model" ]; then
  mkdir -p "$destination"
  cp -f "$model" "$destination/"
  echo "nihongoKit を入れました: $file"
else
  echo "warning: nihongoKit がありません: ${file}．tools/models/fetch_zenzai.sh で取得してください"
fi
