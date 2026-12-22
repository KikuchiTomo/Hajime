#!/usr/bin/env bash
# 一時(マージしない): ggml の部品 × モデル × 長さ × スレッドごとに，点の全桁から作った値と，推論の時間を出す
set -uo pipefail
L=$LLAMA_DIR; out=$PWD/exact; mkdir -p "$out"; src=$RUNNER_TEMP/src
git init --quiet "$src"; git -C "$src" fetch --quiet --depth 1 https://github.com/KikuchiTomo/llama.cpp b3ae5413d9ed578b79a8baf2dfce4fb2212f9b15; git -C "$src" checkout --quiet FETCH_HEAD
cc=$(command -v gcc || command -v clang); $cc -O2 -w -I "$src/include" -I "$src/ggml/include" tools/llama/bench.c -o build-bench -L"$L" -Wl,--allow-shlib-undefined -lllama -lggml -lggml-base || exit 1
cpu=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs); echo "CPU: $cpu"
for r in 1 2 3; do for v in x64 sse42 sandybridge haswell alderlake skylakex cascadelake icelake zen4 sapphirerapids; do
  d=$PWD/parts/$v; if [ ! -d "$d" ]; then mkdir -p "$d"; find "$L" -maxdepth 1 -name '*.so*' ! -name 'libggml-cpu-*' -exec cp -P {} "$d/" \;; cp "$L/libggml-cpu-$v.so" "$d/"; cp build-bench "$d/bench"; fi
  for m in zenz-v3.2-small jinen-v2-small; do for n in 22 60 200; do for t in 1 3; do
    [ $r != 1 ] && [ $n = 60 ] && continue
    NAME="Linux|$cpu|$v|$m" LIBS=$d LD_LIBRARY_PATH=$d "$d/bench" "$MODELS_DIR/$m-Q5_K_M.gguf" $t 1.5 $n 2>/dev/null || break 3
  done; done; done; done; done | tee "$out/exact.txt"
# simd_gemm の添字の誤り: 元のソースでは端の列(N が幅の倍数でない)だけが違い，直したソースでは全部合うことを確かめる
cp -r "$src" "$src-patched"; for p in tools/llama/patches/*.patch; do git -C "$src-patched" apply "$PWD/$p"; done
{ for s in "$src" "$src-patched"; do for f in "-msse4.2" "-mavx2 -mfma -mf16c" "-mavx512f -mavx512dq -mavx512vl -mavx512bw -mavx2 -mfma -mf16c"; do
  case "$f" in *avx512*) grep -q avx512dq /proc/cpuinfo || continue;; esac
  d=; [ "$s" = "$src" ] || d="-DGGML_SAME_RESULT -ffp-contract=off"
  c++ -std=c++17 -O2 -w $f $d "-DLABEL=\"${s##*/} ${f%% *}\"" -I "$s/ggml/include" -I "$s/ggml/src" -I "$s/ggml/src/ggml-cpu" tools/tmp/gemm.cpp -o build-gemm && ./build-gemm; echo "終了 $?"
done; done; } 2>&1 | tee "$out/gemm.txt"
