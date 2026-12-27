#!/bin/sh
# Linux 版の配布物の中身を 1 つのフォルダに集める(Windows の tools/windows/stage.ps1 と同じ役)．
# エンジンは，実行ファイルと同じフォルダから Zenzai のモデル・辞書・llama.cpp のライブラリを読む．
# 先に core(swift build -c release)と apps/windows の候補ウィンドウ・設定の画面(cargo build --release)をビルドしておく．
#
# 使い方: tools/linux/stage.sh <出力の場所>
#   LLAMA_DIR   tools/linux/build_llama.sh の出力(既定: build/linux/llama)
#   MODELS_DIR  make fetch-models の置き場所(既定: リポジトリの 1 つ上の models/)
#   RUST_TARGET_DIR  apps/windows のビルドの出力(既定: apps/windows/target)
#   SWIFT_BIN_DIR    core のビルドの出力(既定: swift build -c release の出力)
#   HAJIME_OWN_ENGINE=1  自作のかな漢字変換のエンジンだけの形(llama.cpp・Zenzai・Jinen を入れない．AI は自作の推論エンジンで nihongoKit を動かす)．
#                        辞書は自作のエンジンの辞書の束(CONVERTER_DICTIONARY．既定: MODELS_DIR/hajime-converter-dictionary-0.7.0．
#                        tools/dictionary/fetch_converter_dictionary.sh の置き場所)の Dictionary
set -eu
output=${1:?"使い方: tools/linux/stage.sh <出力の場所>"}
root=$(cd "$(dirname "$0")/../.." && pwd)
llama=${LLAMA_DIR:-"$root/build/linux/llama"}
models=${MODELS_DIR:-"$root/../models"}
rust=${RUST_TARGET_DIR:-"$root/apps/windows/target"}
swift=${SWIFT_BIN_DIR:-$(swift build --package-path "$root/core" -c release --show-bin-path)}
dictionary=$models/hajime-dictionary-0.6.2
own=${HAJIME_OWN_ENGINE:-0}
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
# 同梱の辞書(azooKey の辞書と絵文字の辞書)は SwiftPM のリソースのフォルダに入っている
find "$swift" -maxdepth 1 -type d -name '*.resources' -exec cp -R {} "$output/" \;
cp "$rust/release/hajime-candidate-ui" "$output/"
# 設定の画面．エンジンと同じフォルダに置く(設定の画面はそこからエンジンを起動し，謝辞の THIRD_PARTY_NOTICES.md を読む)
cp "$rust/release/hajime-settings" "$output/"

if [ "$own" != 1 ]; then
  # Zenzai が使う llama.cpp のライブラリ．エンジンは実行ファイルと同じフォルダから探し(rpath の $ORIGIN)，
  # CPU の命令ごとの libggml-cpu-*.so は libllama.so と同じ場所から合うものを選んで読む
  find "$llama" -maxdepth 1 \( -type f -o -type l \) -name '*.so*' -exec cp -P {} "$output/" \;

  # 確かめ済みのモデル(エンジンは Zenzai/ と Jinen/ から読み，ハッシュを確かめ直す)．Jinen は CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
  mkdir -p "$output/Zenzai" "$output/Jinen"
  cp "$models/zenz-v3.2-small-Q5_K_M.gguf" "$models/zenz-v3.2-xsmall-Q5_K_M.gguf" "$output/Zenzai/"
  cp "$models/jinen-v2-small-Q5_K_M.gguf" "$models/jinen-v2-xsmall-Q5_K_M.gguf" "$output/Jinen/"
fi
# 自前のモデル nihongoKit(エンジンは NihongoKit/ から読み，ハッシュを確かめ直す)．THIRD_PARTY_NOTICES.md．
# 自作のエンジンの形でも入れる(自作の推論エンジンで動かし，仲裁役に使う)
mkdir -p "$output/NihongoKit"
cp "$models/nihongoKit-matsu-ema48000-Q4_K_M.gguf" "$output/NihongoKit/"
# 文字 n-gram の言語モデル(エンジンは LanguageModel/ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
mkdir -p "$output/LanguageModel"
cp "$models/hajime-language-model-0.1.0.bin" "$output/LanguageModel/"
# 探索のデータと並べ直しの重み(エンジンは SearchTables/ から読み，ハッシュを確かめ直す)．CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)
"$root/tools/models/fetch_search_tables.sh" --install "$models" "$output/SearchTables"
# かな漢字変換の辞書(エンジンは Dictionary/ から読み，ファイルごとのハッシュを確かめ直す)．
# 自作のエンジンの形では，自作のエンジンの辞書の束(Mozc を土台にした HJCD と索引)
if [ "$own" = 1 ]; then
  cp -R "$converter_dictionary/Dictionary" "$output/Dictionary"
else
  cp -R "$dictionary/Dictionary" "$output/Dictionary"
fi

cp "$root/data/postal/postal-codes.tsv" "$root/data/thesaurus/wordnet-ja.tsv" "$output/"
cp "$root/data/usage/usage_dict.txt" "$root/data/usage/usage_dict_extra.tsv" "$root/data/usage/usage_dict_words.tsv" "$output/"
cp "$root/data/english/english-terms.txt" "$root/data/english/english-words.txt" "$root/data/english/word-counts.txt" "$root/data/palette/palette.tsv" "$root/data/palette/emoji-synonyms.tsv" "$root/data/palette/kanji.tsv" "$output/"
# 候補ウィンドウの既定の書体(Kiwi Maru．SIL OFL 1.1)．候補ウィンドウが fonts/ から読む
cp -R "$root/data/fonts" "$output/fonts"
cp "$root/LICENSE" "$output/LICENSE.txt"
cp "$root/THIRD_PARTY_NOTICES.md" "$output/"
echo "集めました: $output"
