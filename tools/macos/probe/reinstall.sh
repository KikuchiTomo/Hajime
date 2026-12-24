#!/bin/bash
# 配布物(.pkg)を入れる・上書きする・アプリを消して入れ直すで，入れたときの番号がどう変わるかを確かめる．使い方: reinstall.sh <pkg>
set -u; P=$1; ID="/Library/Application Support/men.haji.inputmethod.Hajime/install-id"; A="/Library/Input Methods/Hajime.app"; bad=0
put() { sudo installer -pkg "$P" -target / 2>&1 | tail -1; sleep 2; }
check() { if [ "$1" = 1 ]; then echo "ok: $2"; else echo "だめ: $2"; bad=1; fi; }
ls -la "$ID" 2>/dev/null; put; one=$(cat "$ID" 2>/dev/null); check $([ -n "$one" ] && [ -d "$A" ] && echo 1) "初めて入れると番号が書かれる ($one $(stat -f '%Sp %Su' "$ID"))"
put; two=$(cat "$ID"); check $([ "$one" = "$two" ] && echo 1) "上書きでは変わらない ($two)"
sudo rm -rf "$A"; put; three=$(cat "$ID"); check $([ "$one" != "$three" ] && [ -d "$A" ] && echo 1) "アプリを消して入れ直すと変わる ($three)"
sudo rm -rf "$A"; sudo rm -f "$ID"; sudo mkdir -p "$A"; put; check $([ ! -e "$ID" ] && echo 1) "番号を書かない版からの上書きでは書かない"
defaults read "$A/Contents/Info" CFBundleShortVersionString; codesign -dv "$A" 2>&1 | grep 'Authority\|Signature\|TeamIdentifier'; pkgutil --check-signature "$P" | head -4; exit $bad
