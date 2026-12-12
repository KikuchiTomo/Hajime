#!/bin/bash
# 確認用(macOS・Linux): v0.4.4 と今の main のエンジンを作り，AI ありとなしで restart.py を流す．モデルと辞書は ../models
set -u
export XDG_CONFIG_HOME=$RUNNER_TEMP/c XDG_DATA_HOME=$RUNNER_TEMP/d XDG_RUNTIME_DIR=/tmp/hr; mkdir -p -m 700 $XDG_CONFIG_HOME $XDG_DATA_HOME $XDG_RUNTIME_DIR
models=$(cd "$MODELS_DIR" && pwd)
for v in old new; do
  bin=$(cd ../w-$v/core && swift build -c release --show-bin-path)
  for ai in none ai; do
    stage=$RUNNER_TEMP/stage-$v-$ai; rm -rf $stage; mkdir -p $stage
    cp "$bin/hajime-engine-host" $stage/; find "$bin" -maxdepth 1 \( -name '*.resources' -o -name '*.bundle' -o -name '*.framework' -o -name '*.dylib' \) -exec cp -R {} $stage/ \;
    [ -n "${LLAMA_DIR:-}" ] && cp -P $LLAMA_DIR/*.so* $stage/
    ln -s $models/hajime-dictionary-0.5.3/Dictionary $stage/Dictionary
    mkdir $stage/LanguageModel; cp $models/hajime-language-model-0.1.0.bin $stage/LanguageModel/
    if [ $ai = ai ]; then mkdir $stage/Zenzai $stage/Jinen; cp $models/zenz-*.gguf $stage/Zenzai/; cp $models/jinen-*.gguf $stage/Jinen/; fi
    python3 tools/carry/restart.py "$RUNNER_OS-$v-$ai" $stage 2>&1 | grep -v つないだ
  done
done
