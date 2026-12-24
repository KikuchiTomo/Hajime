#!/bin/bash
# URL の登録の役割(CFBundleTypeRole)の書き方ごとに，サンドボックスの中から URL が届くかを確かめる
set -u; cd "$(dirname "$0")"; O=/tmp/probe; rm -rf $O; mkdir -p $O; swiftc -O sender.swift -o $O/Sender; swiftc -O receiver.swift -o $O/Receiver
cat > $O/box.entitlements <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
P
plist() { cat > "$1/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string><key>CFBundleExecutable</key><string>$3</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>$4</dict></plist>
P
}
for R in none-role None Viewer Editor; do for F in first after-launch; do
  S=$O/$R-$F/Sender.app; mkdir -p "$S/Contents/MacOS" "$S/Contents/Helpers/Receiver.app/Contents/MacOS" "$S/Contents/Resources"; cp $O/Sender "$S/Contents/MacOS/"; cp $O/Receiver "$S/Contents/Helpers/Receiver.app/Contents/MacOS/"
  X=; [ $R != none-role ] && X="<key>CFBundleTypeRole</key><string>$R</string>"
  plist "$S" men.haji.probe.$R.$F.Sender Sender ""; plist "$S/Contents/Helpers/Receiver.app" men.haji.probe.$R.$F.Receiver Receiver "<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>p</string>$X<key>CFBundleURLSchemes</key><array><string>hajime-probe</string></array></dict></array>"
  codesign -f -s - "$S/Contents/Helpers/Receiver.app" 2>/dev/null; codesign -f -s - --entitlements $O/box.entitlements "$S" 2>/dev/null
  [ $F = after-launch ] && { "$S/Contents/MacOS/Sender" args >/dev/null 2>&1; sleep 3; }
  rm -f /tmp/hajime-probe.log; echo "== 役割 $R / $F"; "$S/Contents/MacOS/Sender" url 2>&1 | tail -1 | cut -c1-120; sleep 3; tail -1 /tmp/hajime-probe.log 2>/dev/null || echo "(届かない)"
done; done
