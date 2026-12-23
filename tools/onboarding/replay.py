#!/usr/bin/env python3
"""初期設定ウィザードの見本の筋書きを，本物のエンジンで動かす．

  replay.py <筋書き> <結果> <hajime-playground> <引数...>

場面ごとにプロセスを分ける．1 つのエンジンで続けて流すと，前の場面で渡した語(専門用語の辞書など)が残り，次の場面の候補に混ざる．

ggml は CPU に合う部品(libggml-cpu-*.so)を実行時に選び，部品が違うと候補の点がわずかに変わって，並びが入れ替わることがある．
見本をどの機械で作っても比べても同じ結果になるように，部品を 1 つに決める．LLAMA_DIR に部品が無いとき(macOS)は，そのまま動かす．
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PART = "libggml-cpu-haswell"
POLL_SECONDS = 0.05


def fixed_libraries(source: Path, target: Path) -> None:
    """CPU の部品を 1 つだけにした，ライブラリの写しを作る"""
    for library in source.glob("*.so*"):
        if not library.name.startswith("libggml-cpu-"):
            shutil.copy2(library, target / library.name, follow_symlinks=False)
    shutil.copy2(source / f"{PART}.so", target)


def loaded_parts(process: subprocess.Popen) -> set[str]:
    """読み込まれた CPU の部品．終わるまでに見つからなければ空"""
    while process.poll() is None:
        try:
            parts = set(re.findall(r"libggml-cpu-\w+", Path(f"/proc/{process.pid}/maps").read_text(encoding="utf-8")))
        except OSError:
            break
        if parts:
            return parts
        time.sleep(POLL_SECONDS)
    return set()


def main() -> int:
    script, result, playground, *options = sys.argv[1:]
    plan = json.loads(Path(script).read_text(encoding="utf-8"))
    llama = Path(os.environ.get("LLAMA_DIR", "."))
    fixes = (llama / f"{PART}.so").exists()
    with tempfile.TemporaryDirectory() as name, open(result, "w", encoding="utf-8") as output:
        folder = Path(name)
        environment = dict(os.environ)
        if fixes:
            fixed_libraries(llama, folder)
            environment["LD_LIBRARY_PATH"] = name
        for run in plan["runs"]:
            single = folder / "script.json"
            single.write_text(json.dumps({**plan, "runs": [run]}, ensure_ascii=False), encoding="utf-8")
            printed = folder / "result.txt"
            with open(printed, "wb") as stream:
                process = subprocess.Popen([playground, "--onboarding", str(single), "--wait-for-models", *options], stdout=stream, env=environment)
                parts = loaded_parts(process) if fixes else {PART}
                code = process.wait()
            if code != 0:
                print(f"{run['id']}: 終了コード {code}", file=sys.stderr)
                return 1
            if parts != {PART}:
                print(f"{run['id']}: 決めた部品({PART})で動いていません: {' '.join(sorted(parts)) or '部品なし'}", file=sys.stderr)
                return 1
            output.write(printed.read_text(encoding="utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
