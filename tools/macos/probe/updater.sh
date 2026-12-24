#!/bin/bash
# 本物の更新用のアプリに，サンドボックスの中から頼んで，画面に何が出るかを確かめる
set -u; cd "$(dirname "$0")"; ROOT=$(cd ../../.. && pwd); O=/tmp/updater-check; rm -rf $O; mkdir -p $O; APP=$(find "$ROOT/apps/macos/build/Build/Products" -maxdepth 2 -name 'Hajime.app' | head -1); echo "$APP"
U="$APP/Contents/Helpers/Hajime IME Updater.app"; plutil -p "$U/Contents/Info.plist" | grep -A9 'URLTypes\|ShortVersion'; curl -s https://haji.men/download/latest.json | head -c 120; echo
S=$O/Sender.app; mkdir -p "$S/Contents/MacOS" "$S/Contents/Helpers"; swiftc -O sender2.swift -o "$S/Contents/MacOS/Sender"; swiftc -O windows.swift -o $O/windows
cat > "$S/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>men.haji.probe.Sender</string><key>CFBundleExecutable</key><string>Sender</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
cat > $O/box.entitlements <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
P
ditto "$U" "$S/Contents/Helpers/Hajime IME Updater.app"; codesign -f -s - "$S/Contents/Helpers/Hajime IME Updater.app"; codesign -f -s - --entitlements $O/box.entitlements "$S"
sudo mkdir -p "/Library/Application Support/haji.men/IME"; echo a | sudo tee "/Library/Application Support/haji.men/IME/install-id" "/Library/Input Methods/hajime-install-id" /Users/Shared/hajime-install-id >/dev/null; sudo defaults write /Library/Preferences/men.haji.probe.Sender InstallId -string probe1; sudo chmod 644 /Library/Preferences/men.haji.probe.Sender.plist
for K in default args hajime-ime-updater:auto-check hajime-ime-updater:auto-check hajime-ime-updater:notice hajime-ime-updater:check; do
  echo "== $K"; "$S/Contents/MacOS/Sender" "$K" 2>&1 | tail -6; sleep 9; $O/windows Updater; screencapture -x "$O/$(echo $K | tr ':' '-').png"
done
echo "== 手動の画面が出ているあいだに自動の確認"; "$S/Contents/MacOS/Sender" hajime-ime-updater:auto-check | tail -1; sleep 4; $O/windows Updater
defaults read men.haji.inputmethod.Hajime.Updater 2>/dev/null; log show --last 5m --predicate 'subsystem == "men.haji.inputmethod.Hajime.Updater"' --style compact 2>/dev/null | tail -8
for p in $(pgrep -f 'Hajime IME Updater'); do kill $p; done; exit 0
