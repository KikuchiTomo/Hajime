#!/bin/bash
# 調査用(取り込まない)．CPU を 1 つに見せて同じ組を繰り返し流し，ログが 60 秒進まなければ全スレッドの呼び出しを取る
mkdir -p /tmp/hunt; export LD_LIBRARY_PATH=$LLAMA_DIR; cd core
B=$(readlink -f .build/debug/HajimeCorePackageTests.xctest)
F="HajimeApplicationTests|HajimeDomainTests|HajimePersistenceTests|EngineService|AzooKeyConverterAdapterTests"
core=$(( $1 % $(nproc) )); end=$(( SECONDS + 4800 )); n=0
# 偶数の組は，同じコアに別の仕事を重ねて混んだ機械にする
if [ $(( $1 % 2 )) = 0 ]; then taskset -c $core sh -c 'while :; do :; done' & fi
while [ $SECONDS -lt $end ]; do
  n=$((n+1)); log=/tmp/hunt/run.log; : > $log
  taskset -c $core lldb -b -o "settings set target.env-vars LD_PRELOAD=/tmp/libnproc.so HAJIME_FAKE_NPROC=1 LD_LIBRARY_PATH=$LD_LIBRARY_PATH" \
    -o "settings set target.disable-aslr false" -o "process handle SIGINT -s true -p false" -o run -o "bt all" -o "breakpoint set -f EngineServiceCorrectionTests.swift -l 21" -o "breakpoint set -f EngineServiceCorrectionTests.swift -l 27" -o "breakpoint set -f LinkedDictionaryScenarioTests.swift -l 50" -o "breakpoint set -f LinkedDictionaries.swift -l 145" -o "breakpoint set -f LinkedDictionaries.swift -l 146" -o "breakpoint set -f LinkedDictionaries.swift -l 147" -o continue -o "bt 12" -o "frame variable" -o continue -o "bt 12" -o "frame variable" -o continue -o "bt 12" -o "frame variable" -o continue -o "bt 12" -o "frame variable" -o continue -o "bt 12" -o "frame variable" -o continue -o "bt 12" -o "frame variable" -o "breakpoint list" -o "bt all" -o kill -- "$B" --testing-library swift-testing --filter "$F" > $log 2>&1 & L=$!
  last=0; same=0
  while kill -0 $L 2>/dev/null; do sleep 5; s=$(stat -c %s $log); if [ "$s" = "$last" ]; then same=$((same+5)); else same=0; last=$s; fi
    if [ $same -ge 90 ]; then
      echo "$n 回目: 止まった"; cp $log /tmp/hunt/before.log
      for d in /proc/[0-9]*; do if tr '\0' ' ' < $d/cmdline 2>/dev/null | grep -q "^$B"; then
        for t in $d/task/*; do echo "$(basename $t) $(awk '{print $3,$14+$15}' $t/stat) $(cat $t/wchan)"; done; kill -INT $(basename $d); fi; done
      sleep 60; for d in /proc/[0-9]*; do tr "\0" " " < $d/cmdline 2>/dev/null | grep -q "^$B" && kill -INT $(basename $d); done; sleep 60; cp $log /tmp/hunt/stack.log; kill $L; grep -a -A400 "(lldb) bt all" $log | head -400; exit 1
    fi
  done
  echo "$n 回目: $(grep -aE '[✔✘] Test run' $log | cut -c1-120)"
  grep -qaE '[✔✘] Test run' $log || { tail -30 $log; exit 1; }
done
