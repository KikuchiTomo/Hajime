#!/usr/bin/env bash
# 一時(マージしない): 公開の文(Tatoeba)1,000 文を 12 に分け，ggml の部品ごとの結果と点を残す．使い方: accuracy.sh <何番目(1〜12)>
set -uo pipefail
out=$PWD/probe; mkdir -p "$out"; M=$MODELS_DIR; S=$M/hajime-search-tables/hajime-search-0.1.0; grep -m1 'model name' /proc/cpuinfo | tee "$out/cpu.txt"
python3 -I - "$EVALUATION_DIR" "$out/in.tsv" "$1" <<'P'
import sys
d,o,k=sys.argv[1],sys.argv[2],int(sys.argv[3])-1; seen=set(); rows=[]
for f in ("tatoeba.tsv","tatoeba-all.tsv"):
    for l in open(f"{d}/{f}",encoding="utf-8"):
        c=l.rstrip("\n").split("\t")
        if l[0]=="#" or len(c)<2 or c[0] in seen: continue
        seen.add(c[0]); rows.append((c[0],c[1]))
rows=rows[:1000]; open(o,"w").write("".join(f"{a}\t{b}\n" for a,b in rows[k::12])); print("全体",len(rows),"この分",len(rows[k::12]))
P
A="--dictionary $M/hajime-dictionary-0.6.0/Dictionary --ngram $S-language-model.hjlm2 --search-table $S-sequences.hjft --pair-table $S-pairs.hjft --run-table $S-runs.hjft --reading-table $S-reading-context.hjft --split-table $S-word-splits.hjft --ranking-table $S-ranking.bin --zenzai $M/zenz-v3.2-small-Q5_K_M.gguf --jinen $M/jinen-v2-small-Q5_K_M.gguf --wait-for-models"
for v in haswell sse42 sandybridge skylakex; do
  if [ $v = skylakex ] && ! grep -q avx512vl /proc/cpuinfo; then continue; fi
  d=$PWD/build/v-$v; mkdir -p "$d"; find "$LLAMA_DIR" -maxdepth 1 -name '*.so*' ! -name 'libggml-cpu-*' -exec cp -P {} "$d/" \;; cp "$LLAMA_DIR/libggml-cpu-$v.so" "$d/"; t=$SECONDS
  LD_LIBRARY_PATH="$d" core/.build/release/hajime-playground $A --evaluate-selection "$out/in.tsv" > "$out/$v.jsonl" 2>/dev/null & p=$!
  l=; for _ in $(seq 60); do sleep 1; l=$(grep -ho 'libggml-cpu-[a-z0-9]*' /proc/$p/maps 2>/dev/null | sort -u | head -1); [ -n "$l" ] && break; done; wait $p
  echo "$v 終了=$? 部品=$l 行=$(grep -c '^{' "$out/$v.jsonl") 秒=$((SECONDS-t))" | tee -a "$out/summary.txt"
done; true
