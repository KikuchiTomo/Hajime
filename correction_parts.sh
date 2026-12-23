#!/usr/bin/env bash
# 補正のテストを，CPU の部品ごとに流して比べる(調べるときだけ)
set -uo pipefail
out=$PWD/build/onboarding; mkdir -p "$out"; grep -m1 "model name" /proc/cpuinfo
flags=$(grep -m1 "^flags" /proc/cpuinfo); parts="haswell"
case "$flags" in *avx512f*) parts="$parts skylakex";; esac
case "$flags" in *avx512_vnni*) parts="$parts icelake";; esac
case "$flags" in *avx512_bf16*) parts="$parts zen4";; esac
case "$flags" in *amx_int8*) parts="$parts sapphirerapids";; esac
sed -i 's/--filter HajimeEngineTests/--filter ReadingCorrectionTests/' Makefile
for part in $parts; do
  dir=$PWD/build/variant-$part; mkdir -p "$dir"
  find "$LLAMA_DIR" -maxdepth 1 -name "*.so*" ! -name "libggml-cpu-*" -exec cp -P {} "$dir/" \;
  cp "$LLAMA_DIR/libggml-cpu-$part.so" "$dir/"
  for n in 1 2; do
    make test-zenzai-linux LLAMA_DIR="$dir" > "$out/$part-$n.log" 2>&1
    echo "$part $n: $(grep -o 'libggml-cpu-[a-z0-9]*' "$out/$part-$n.log" | sort -u | tr '\n' ' ') $(grep -a '通し karegasouyutta' "$out/$part-$n.log" | tail -1) | 失敗 $(grep -ac 'recorded an issue' "$out/$part-$n.log")"
  done
done
true
