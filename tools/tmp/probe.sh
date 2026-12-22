#!/usr/bin/env bash
# 一時(マージしない): 同じコードとモデルを，ggml の CPU の部品とスレッドの数だけ替えて動かし，候補ごとの点を桁を落とさずに残す
set -uo pipefail
out=$PWD/probe; mkdir -p "$out"; M=$MODELS_DIR; S=$M/hajime-search-tables/hajime-search-0.1.0
lscpu > "$out/lscpu.txt"; grep -E "Model name|^CPU\(s\)" "$out/lscpu.txt"
{ grep -v '^#' "$EVALUATION_DIR/tatoeba.tsv" | head -300 | cut -f1,2; printf 'ここではきものをぬぐ\tここで履物を脱ぐ\nつつたさかながおおきかった\t釣った魚が大きかった\n'; } > "$out/in.tsv"
tail -42 "$out/in.tsv" > "$out/short.tsv"
printf 'tututasakanagaookikatta\t釣った魚が大きかった\n' > "$out/typo.tsv"
B=core/.build/release/hajime-playground
A="--dictionary $M/hajime-dictionary-0.6.0/Dictionary --ngram $S-language-model.hjlm2 --search-table $S-sequences.hjft --pair-table $S-pairs.hjft --run-table $S-runs.hjft --reading-table $S-reading-context.hjft --split-table $S-word-splits.hjft --ranking-table $S-ranking.bin"
Z="--zenzai $M/zenz-v3.2-small-Q5_K_M.gguf"; J="--jinen $M/jinen-v2-small-Q5_K_M.gguf"
run() { # 名前 部品の場所 文のファイル 前に置くコマンド...
  local name=$1 dir=$2 file=$3; shift 3; local t=$SECONDS
  LD_LIBRARY_PATH="$dir" "$@" $B $A $Z $J --wait-for-models --evaluate-selection "$file" > "$out/$name.jsonl" 2> "$out/err" &
  local pid=$! lib=; for _ in $(seq 40); do sleep 1; lib=$(grep -ho "libggml-cpu-[a-z0-9]*" /proc/$pid/maps 2>/dev/null | sort -u | tr '\n' ' '); [ -n "$lib" ] && break; done
  wait $pid; local code=$?
  # CI のテストと同じ条件(同梱の辞書．Zenzai だけ)で，打ち間違いの例を流す
  LD_LIBRARY_PATH="$dir" "$@" $B $Z --wait-for-models --evaluate-typo "$out/typo.tsv" > "$out/$name.typo.txt" 2>/dev/null
  echo "$name 終了=$code 部品=$lib 行=$(grep -c '^{' "$out/$name.jsonl") 秒=$((SECONDS-t))" | tee -a "$out/summary.txt"
}
run default "$LLAMA_DIR" "$out/in.tsv" env
run repeat "$LLAMA_DIR" "$out/in.tsv" env
run core1 "$LLAMA_DIR" "$out/in.tsv" taskset -c 0
run core2 "$LLAMA_DIR" "$out/in.tsv" taskset -c 0,1
for v in haswell sandybridge alderlake skylakex cascadelake icelake zen4 sapphirerapids; do
  dir=$PWD/build/v-$v; mkdir -p "$dir"; find "$LLAMA_DIR" -maxdepth 1 -name '*.so*' ! -name 'libggml-cpu-*' -exec cp -P {} "$dir/" \;
  cp "$LLAMA_DIR/libggml-cpu-$v.so" "$dir/"; run "$v" "$dir" "$out/in.tsv" env
done
for v in x64 sse42; do
  dir=$PWD/build/v-$v; mkdir -p "$dir"; find "$LLAMA_DIR" -maxdepth 1 -name '*.so*' ! -name 'libggml-cpu-*' -exec cp -P {} "$dir/" \;
  cp "$LLAMA_DIR/libggml-cpu-$v.so" "$dir/"; run "$v" "$dir" "$out/short.tsv" env
done
rm -f "$out/err"; true
