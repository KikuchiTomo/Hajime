#!/bin/bash
# サンドボックスの中のアプリから，別のアプリへ引数・環境変数・URL・ファイルが届くかを確かめる
set -u; cd "$(dirname "$0")"; O=/tmp/probe; rm -rf $O; mkdir -p $O
make_app() { # 名前 ソース 追加の plist
  local A="$1"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"; swiftc -O "$2" -o "$A/Contents/MacOS/$(basename "$A" .app)" || exit 1
  cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>men.haji.probe.$(basename "$A" .app)</string><key>CFBundleExecutable</key><string>$(basename "$A" .app)</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>$3</dict></plist>
P
}
cat > $O/box.entitlements <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
P
for V in plain scheme; do
  X=; [ $V = scheme ] && X='<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>men.haji.probe</string><key>CFBundleURLSchemes</key><array><string>hajime-probe</string></array></dict></array><key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeRole</key><string>None</string><key>LSItemContentTypes</key><array><string>public.data</string></array></dict></array>'
  for B in box free; do
    S=$O/$V-$B/Sender.app; mkdir -p $O/$V-$B; make_app "$S" sender.swift ""; mkdir -p "$S/Contents/Helpers"; make_app "$S/Contents/Helpers/Receiver.app" receiver.swift "$X"; echo x > "$S/Contents/Resources/auto.check"
    codesign -f -s - "$S/Contents/Helpers/Receiver.app" 2>/dev/null; if [ $B = box ]; then codesign -f -s - --entitlements $O/box.entitlements "$S" 2>/dev/null; else codesign -f -s - "$S" 2>/dev/null; fi
    for K in args env url file; do rm -f /tmp/hajime-probe.log; echo "== 受け手 $V / 送り手 $B / $K"; "$S/Contents/MacOS/Sender" $K 2>&1 | grep -v '^$' | tail -2; sleep 4; cat /tmp/hajime-probe.log 2>/dev/null || echo "(受け手は動かなかった)"; done
  done
done
sw_vers
