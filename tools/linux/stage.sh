#!/bin/sh
# Linux 版の配布物の中身を 1 つのフォルダに集める(Windows の tools/windows/stage.ps1 と同じ役)．
# エンジンは，実行ファイルと同じフォルダから nihongoKit のモデル・探索のデータ・辞書を読む．
# 先に core(swift build -c release)と apps/windows の候補ウィンドウ・設定の画面(cargo build --release)をビルドしておく．
#
# 使い方: tools/linux/stage.sh <出力の場所>
#   MODELS_DIR  make fetch-models の置き場所(既定: リポジトリの 1 つ上の models/)
#   RUST_TARGET_DIR  apps/windows のビルドの出力(既定: apps/windows/target)
#   SWIFT_BIN_DIR    core のビルドの出力(既定: swift build -c release の出力)
#   CONVERTER_DICTIONARY  かな漢字変換の辞書の束(既定: MODELS_DIR/hajime-converter-dictionary-0.7.0．
#                         tools/dictionary/fetch_converter_dictionary.sh の置き場所)．その Dictionary を入れる
set -eu
output=${1:?"使い方: tools/linux/stage.sh <出力の場所>"}
root=$(cd "$(dirname "$0")/../.." && pwd)
models=${MODELS_DIR:-"$root/../models"}
rust=${RUST_TARGET_DIR:-"$root/apps/windows/target"}
swift=${SWIFT_BIN_DIR:-$(swift build --package-path "$root/core" -c release --show-bin-path)}
converter_dictionary=${CONVERTER_DICTIONARY:-"$models/hajime-converter-dictionary-0.7.0"}

# 作り直すときは前の中身を消す．SwiftPM のリソースには書き込めないファイルがあるので，先に書き込めるようにする
if [ -d "$output" ]; then
  chmod -R u+w "$output"
  rm -rf "$output"
fi
mkdir -p "$output"
cp "$swift/hajime-engine-host" "$output/"
# ほかの道具から操作するコマンド(R-40)．エンジンは，自分と同じフォルダのこのコマンドからの頼みだけを受ける
cp "$swift/hajime-ime" "$output/"
# コマンドの version と status が答えるバージョン(core の InstallationLayout.versionFileName)
"$root/tools/release/version.sh" linux > "$output/version.txt"
# SwiftPM のリソースのフォルダ(あれば)
find "$swift" -maxdepth 1 -type d -name '*.resources' -exec cp -R {} "$output/" \;
cp "$rust/release/hajime-candidate-ui" "$output/"
# 設定の画面．エンジンと同じフォルダに置く(設定の画面はそこからエンジンを起動し，謝辞の THIRD_PARTY_NOTICES.md を読む)
cp "$rust/release/hajime-settings" "$output/"

# 自前のモデル nihongoKit(エンジンは NihongoKit/ から読み，ハッシュを確かめ直す．自作の推論エンジンで動かす)．THIRD_PARTY_NOTICES.md
mkdir -p "$output/NihongoKit"
cp "$models/nihongoKit-matsu-mv6e-Q4_K_M.gguf" "$output/NihongoKit/"
# 探索のデータと並べ直しの重み(エンジンは SearchTables/ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
"$root/tools/models/fetch_search_tables.sh" --install "$models" "$output/SearchTables"
# かな漢字変換の辞書(Mozc を土台にした HJCD と索引．エンジンは Dictionary/ から読み，ファイルごとのハッシュを確かめ直す)
cp -R "$converter_dictionary/Dictionary" "$output/Dictionary"

cp "$root/data/postal/postal-codes.tsv" "$root/data/thesaurus/wordnet-ja.tsv" "$output/"
cp "$root/data/usage/usage_dict.txt" "$root/data/usage/usage_dict_extra.tsv" "$root/data/usage/usage_dict_words.tsv" "$output/"
cp "$root/data/english/english-terms.txt" "$root/data/english/english-words.txt" "$root/data/english/word-counts.txt" "$root/data/palette/palette.tsv" "$root/data/palette/emoji-synonyms.tsv" "$root/data/palette/kanji.tsv" "$output/"
# 候補ウィンドウの既定の書体(Kiwi Maru．SIL OFL 1.1)．候補ウィンドウが fonts/ から読む
cp -R "$root/data/fonts" "$output/fonts"
cp "$root/LICENSE" "$output/LICENSE.txt"
cp "$root/THIRD_PARTY_NOTICES.md" "$output/"
echo "集めました: $output"
