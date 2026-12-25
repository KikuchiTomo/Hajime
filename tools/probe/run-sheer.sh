#!/bin/bash
# 確認用: 赤紫の窓を後ろに置き，初期設定が透けるかを録画する
mkdir -p out; app=$(find apps/macos/build/Build/Products/Debug -maxdepth 1 -name '*Debug.app' | head -1); exe="$app/Contents/MacOS/$(basename "$app" .app)"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$PROBE/rec.swift" -o rec || exit 1
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$PROBE/backdrop.swift" -o backdrop || exit 1
defaults read com.apple.universalaccess reduceTransparency 2>&1 | sed 's/^/universalaccess reduceTransparency: /'
./backdrop > out/backdrop.txt 2>&1 & b=$!; sleep 3; cat out/backdrop.txt
screencapture -x out/before.png
"$exe" --play-onboarding > out/app.txt 2>&1 & p=$!
./rec 50 "$PWD/out/stage.mov" out/times.txt 2>&1 | tee out/rec.txt
screencapture -x out/last.png
kill $p $b 2>/dev/null; ls -la out
