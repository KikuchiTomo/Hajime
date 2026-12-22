#!/usr/bin/env bash
# 同じコードを，CPU の命令ごとの ggml の部品で動かして比べる(調べるときだけ)
set -uo pipefail
out=build/onboarding; mkdir -p "$out"
lscpu > "$out/lscpu.txt"; grep "Model name" "$out/lscpu.txt"; nproc
run() { # 名前 ライブラリの場所 前に置くコマンド...
  local name=$1 dir=$2; shift 2
  LD_LIBRARY_PATH="$dir" HAJIME_ZENZAI_TRACE="$out/$name.trace" "$@" core/.build/release/hajime-playground --onboarding survey.json --wait-for-models \
    --zenzai "$MODELS_DIR/zenz-v3.2-small-Q5_K_M.gguf" --jinen "$MODELS_DIR/jinen-v2-small-Q5_K_M.gguf" --dictionary "$MODELS_DIR/hajime-dictionary-0.6.0/Dictionary" \
    --search-tables "$MODELS_DIR/hajime-search-tables" > "$out/$name.txt" 2> "$out/$name.err" &
  local pid=$!
  for _ in $(seq 60); do sleep 1; grep -ho "libggml-cpu-[a-z0-9]*" /proc/$(pgrep -n hajime-playgro)/maps 2>/dev/null | sort -u > "$out/$name.lib"; [ -s "$out/$name.lib" ] && break; done
  wait $pid; echo "$name 終了=$? 部品=$(tr '\n' ' ' < "$out/$name.lib") 行=$(grep -c '^onboarding' "$out/$name.txt")"
}
run default-1 "$LLAMA_DIR" env
run default-2 "$LLAMA_DIR" env
run default-1core "$LLAMA_DIR" taskset -c 0
for v in x64 sse42 sandybridge haswell alderlake skylakex cascadelake icelake zen4 sapphirerapids; do
  [ -e "$LLAMA_DIR/libggml-cpu-$v.so" ] || continue
  dir="$PWD/build/variant-$v"; mkdir -p "$dir"
  find "$LLAMA_DIR" -maxdepth 1 -name "*.so*" ! -name "libggml-cpu-*" -exec cp -P {} "$dir/" \;
  cp "$LLAMA_DIR/libggml-cpu-$v.so" "$dir/"
  run "$v" "$dir" env
done
true
