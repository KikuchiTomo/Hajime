#!/bin/bash
# 確認用: 初期設定を最初から最後まで自動で進め，画面に出たコマを数える(1 回目は録画なし，2 回目は録画あり)
mkdir -p out; app=$(find apps/macos/build/Build/Products/Debug -maxdepth 1 -name '*Debug.app' | head -1); exe="$app/Contents/MacOS/$(basename "$app" .app)"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$PROBE/rec.swift" -o rec || exit 1
sysctl -n machdep.cpu.brand_string hw.ncpu; uptime
for k in 1 2; do
  "$exe" --play-onboarding > out/app$k.txt 2>&1 & p=$!
  [ $k = 1 ] && { sleep 0.5; sample $p 9 1 -mayDie -file out/sample-cold.txt > /dev/null 2>&1 & }
  m=-; [ $k = 2 ] && m=$PWD/out/stage.mov
  ./rec 118 "$m" out/times$k.txt 2>&1 | tee out/rec$k.txt & r=$!
  ( for i in $(seq 23); do sleep 5; ps -o %cpu=,rss= -p $p; done ) > out/cpu$k.txt &
  wait $r; kill $p 2>/dev/null; sleep 3; cat out/app$k.txt | head -40
done
# 開いた直後と，ページを見せているあいだに，メインスレッドが何をしているか
"$exe" --play-onboarding > /dev/null 2>&1 & p=$!; sample $p 5 1 -file out/sample-open.txt > /dev/null 2>&1; sleep 20; sample $p 5 1 -file out/sample-page.txt > /dev/null 2>&1; kill $p
screencapture -x out/last.png; ls -la out
