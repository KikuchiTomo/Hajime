#!/bin/sh
# かな漢字変換の辞書(hajime-dictionary)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# 辞書はリポジトリの外(tools/dictionary/fetch_dictionary.sh の置き場所)にある．無ければ入れずに終わる(azooKey に同梱の辞書で動く)
set -eu
dictionary="${SRCROOT}/../../../models/hajime-dictionary-0.6.2/Dictionary"
# 自作のかな漢字変換のエンジンだけで組むとき(tools/macos/package.sh の HAJIME_OWN_ENGINE)は，自作のエンジンの辞書の束
# (Mozc を土台にした HJCD と索引．tools/dictionary/fetch_converter_dictionary.sh の置き場所)を入れる
if [ "${HAJIME_OWN_ENGINE:-0}" = 1 ]; then
  dictionary="${SRCROOT}/../../../models/hajime-converter-dictionary-0.7.0/Dictionary"
fi
destination="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Dictionary"
if [ -f "$dictionary/SHA256SUMS" ]; then
  rm -rf "$destination"
  mkdir -p "$destination"
  cp -R "$dictionary/" "$destination/"
  echo "かな漢字変換の辞書を入れました"
else
  rm -rf "$destination"
  echo "warning: かな漢字変換の辞書がありません．tools/dictionary/fetch_dictionary.sh で取得すると Mozc の語を足した辞書を使います"
fi
