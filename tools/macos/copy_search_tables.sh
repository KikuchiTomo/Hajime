#!/bin/sh
# 探索のデータと並べ直しの重み(R-25)をビルドしたアプリの中に入れる．Xcode のビルドの最後に呼ばれる．
# データはリポジトリの外(tools/models/fetch_search_tables.sh の置き場所)にある．取得元も手元のデータも無ければ入れずに終わる(探索のデータを使わない変換で動く)
set -eu
exec "${SRCROOT}/../../tools/models/fetch_search_tables.sh" --install "${SRCROOT}/../../../models" \
  "${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/SearchTables"
