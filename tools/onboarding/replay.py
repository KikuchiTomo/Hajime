#!/usr/bin/env python3
"""初期設定ウィザードの見本の筋書きを，本物のエンジンで動かす．

  replay.py <筋書き> <結果> <hajime-playground> <引数...>

場面ごとにプロセスを分ける．1 つのエンジンで続けて流すと，前の場面で渡した語(専門用語の辞書など)が残り，次の場面の候補に混ざる．
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path


def main() -> int:
    script, result, playground, *options = sys.argv[1:]
    plan = json.loads(Path(script).read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory() as name, open(result, "w", encoding="utf-8") as output:
        folder = Path(name)
        for run in plan["runs"]:
            single = folder / "script.json"
            single.write_text(json.dumps({**plan, "runs": [run]}, ensure_ascii=False), encoding="utf-8")
            printed = folder / "result.txt"
            with open(printed, "wb") as stream:
                code = subprocess.run([playground, "--onboarding", str(single), "--wait-for-models", *options], stdout=stream).returncode
            if code != 0:
                print(f"{run['id']}: 終了コード {code}", file=sys.stderr)
                return 1
            output.write(printed.read_text(encoding="utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
