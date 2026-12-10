#!/bin/sh
# 文字 n-gram の言語モデルの表(R-25)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# 表はリポジトリの外(tools/models/fetch_zenzai.sh の置き場所)にある．無ければ入れずに終わる(Zenzai を使わない変換の並べ直しなしで動く)
set -eu
destination="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/LanguageModel"
file=hajime-language-model-0.1.0.bin
model="${SRCROOT}/../../../models/$file"
if [ -f "$model" ]; then
  mkdir -p "$destination"
  cp -f "$model" "$destination/"
  echo "言語モデルの表を入れました: $file"
else
  echo "warning: 言語モデルの表がありません: ${file}．tools/models/fetch_zenzai.sh で取得してください"
fi
