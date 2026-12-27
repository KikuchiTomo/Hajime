#!/bin/sh
# かな漢字変換の辞書(hajime-converter-dictionary．Mozc を土台にした HJCD と索引)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# 辞書はリポジトリの外(tools/dictionary/fetch_converter_dictionary.sh の置き場所)にある．無ければ入れずに終わる(変換の辞書が無いので，かな漢字変換はできない)
set -eu
dictionary="${SRCROOT}/../../../models/hajime-converter-dictionary-0.7.0/Dictionary"
destination="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Dictionary"
if [ -f "$dictionary/SHA256SUMS" ]; then
  rm -rf "$destination"
  mkdir -p "$destination"
  cp -R "$dictionary/" "$destination/"
  echo "かな漢字変換の辞書を入れました"
else
  rm -rf "$destination"
  echo "warning: かな漢字変換の辞書がありません．tools/dictionary/fetch_converter_dictionary.sh で取得してください"
fi
