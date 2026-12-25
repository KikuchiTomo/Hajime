#!/bin/bash
# 確認用: 赤紫の窓を後ろに置き，初期設定が透けるかを録画する(1 回目は冷えた状態，2 回目は温まった状態)
mkdir -p out; app=$(find apps/macos/build/Build/Products/Debug -maxdepth 1 -name '*Debug.app' | head -1); exe="$app/Contents/MacOS/$(basename "$app" .app)"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$PROBE/rec.swift" -o rec || exit 1
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$PROBE/backdrop.swift" -o backdrop || exit 1
./backdrop > out/backdrop.txt 2>&1 & b=$!; sleep 3; cat out/backdrop.txt
for k in 1 2; do
  "$exe" --play-onboarding > out/app$k.txt 2>&1 & p=$!
  ./rec 45 "$PWD/out/stage$k.mov" out/times$k.txt 2>&1 | tee out/rec$k.txt
  kill $p 2>/dev/null; sleep 3
done
kill $b 2>/dev/null; ls -la out
