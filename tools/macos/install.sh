#!/bin/sh
# macOS の入力メソッドをビルドし，~/Library/Input Methods に入れて有効にする．
#
# 使い方: tools/macos/install.sh [Release|Dev]
#   Release: 本番(Hajime IME)
#   Dev:     開発版(Hajime IME Dev)．本番と別の入力ソース・別の学習データになるので，並べて試せる．最適化は本番と同じ
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
. "$root/tools/macos/variant.sh"
variant "${1:-Release}"

# 署名に使う証明書(決め方は variant.sh の signing_identity)．
# アドホック署名のままだと Gatekeeper に拒まれ，入力ソースとして選べないことがある
identity=$(signing_identity) || exit 1
if [ -z "$identity" ]; then
  echo "Apple Development の証明書が見つからないので，アドホック署名にします(入力ソースとして選べないことがあります)"
  identity="-"
fi
identity_label=$(identity_name "$identity")
echo "署名: ${identity_label:-$identity}"

# Zenzai モデルとかな漢字変換の辞書を取得してハッシュを確かめる(取得済みなら確かめるだけ)．アプリに入れて使うため
"$root/tools/models/fetch_zenzai.sh"
"$root/tools/dictionary/fetch_dictionary.sh"

cd "$root/apps/macos"
xcodegen generate --quiet
# 入力メニューに出す名前を変えるときは HAJIME_NAME に入れる(make install-macos NAME=…)
set --
[ -n "${HAJIME_NAME:-}" ] && set -- HAJIME_DISPLAY_NAME="$HAJIME_NAME" HAJIME_JAPANESE_MODE_NAME="$HAJIME_NAME" HAJIME_ROMAN_MODE_NAME="$HAJIME_NAME"
xcodebuild -project Hajime.xcodeproj -scheme Hajime -configuration "$configuration" -destination "generic/platform=macOS" -derivedDataPath build build -quiet "$@"
built="build/Build/Products/$configuration/$app_name.app"
if [ "$identity" != "-" ]; then
  # ビルドはアドホック署名で行い，できたアプリだけを証明書で署名し直す．
  # xcodebuild に証明書を渡すと，依存パッケージのリソースにまでチームの指定を求められるため
  entitlements=$(find build/Build/Intermediates.noindex -path "*$configuration*" -name "$app_name.app.xcent" | head -1)
  # 中の部品から順に署名する．--deep で外側の権限(サンドボックス)を付けると，更新用のアプリまでサンドボックスに入り，インストールできなくなる
  for nested in "$built/Contents/Frameworks/"* "$built/Contents/Helpers/"*; do
    [ -e "$nested" ] || continue
    codesign --force --options runtime --timestamp=none --sign "$identity" "$nested"
  done
  codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign "$identity" "$built"
fi

# ビルドしたアプリを LaunchServices の登録から外し，入れたものだけを入力ソースとして登録する
"$root/tools/macos/unregister_builds.sh"

# 動いている古いバージョンを止めてから入れ替える．次にキーを打ったとき OS が新しいバージョンを起こす
pkill -x "$app_name" 2>/dev/null || true
# 置き場所は管理者の権限が要るので sudo を使う(パスワードを聞かれる)
sudo mkdir -p "$destination"
sudo rm -rf "$destination/$app_name.app"
sudo cp -R "$built" "$destination/"
sudo chown -R root:wheel "$destination/$app_name.app"
link_command
swift "$root/tools/macos/input_source.swift" enable "$destination/$app_name.app"
# 入力メニューは TextInputMenuAgent が描き，起動したときのアイコンと名前を持ち続ける．入れ直したアイコンと名前を出すため起動し直す
# (launchd がすぐに起動し直す．止めても入力には影響しない)
killall TextInputMenuAgent 2>/dev/null || true
echo "入れました: $destination/$app_name.app(コマンドは $command_link)"
echo "初めて入れたときは，一度ログアウトしてログインし直し，システム設定 > キーボード > 入力ソース で「${HAJIME_NAME:-$display_name}」を足してください"
echo "2 回目からは入れ直すだけで，次にキーを打ったときに新しいバージョンが動きます"
