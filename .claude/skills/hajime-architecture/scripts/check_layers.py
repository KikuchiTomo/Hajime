"""core/Sources の Swift ファイルの import が，層の依存の向きに従っているかを確かめる．

使い方: python3 -I .claude/skills/hajime-architecture/scripts/check_layers.py [リポジトリのルート]
違反があれば一覧を出し，終了コード 1 で終わる．core/Sources がまだ無いときは何もしない．

許す import は ALLOWED に書く．層を足したら ALLOWED と docs/dev/ARCHITECTURE.md を一緒に変える．
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

# 各モジュールが import してよい，このリポジトリのモジュールと外部のモジュール
ALLOWED: dict[str, set[str]] = {
    "HajimeDomain": {"Foundation"},
    "HajimeApplication": {"Foundation", "HajimeDomain"},
    # 自作のかな漢字変換のエンジン．azooKey も OS の API も使わない
    "HajimeConverter": {"Foundation", "HajimeDomain"},
    # 自作の推論エンジン(GGUF を読み，llama の形のモデルを CPU で動かす)．llama.cpp も azooKey も使わない
    "HajimeInference": {"Foundation", "CInferenceKernels"},
    # 自作の推論エンジンの計算の芯(C)．このリポジトリのモジュールを使わない
    "CInferenceKernels": set(),
    "HajimeEngine": {
        "Foundation",
        "HajimeDomain",
        "HajimeApplication",
        # 自作のかな漢字変換のエンジン(azooKey の fork の代わり)
        "HajimeConverter",
        # 自作の推論エンジン(llama.cpp の代わり．nihongoKit を動かす)
        "HajimeInference",
        "KanaKanjiConverterModule",
        "KanaKanjiConverterModuleWithDefaultDictionary",
        "SwiftUtils",
        # Zenzai モデルと同梱の辞書のハッシュを確かめるため(OS の標準のライブラリ)．Windows は CNG を呼ぶ C のラッパー
        "CryptoKit",
        "CWindowsHash",
        "CWindowsProcess",
    },
    # Vision と CoreGraphics は手書きの認識(端末の中だけ．VisionHandwritingRecognizer)に使う
    # CryptoKit は同期のフォルダと運ぶ辞書の索引の SHA-256 を求めるのに使う(DictionaryFileSync)
    # CWindowsSpellCheck は Windows のスペルチェッカーを呼ぶ C のラッパー(英単語の辞書．WindowsSpellCheckerLexicon)．
    # CWindowsHash は入れるときに確かめた記録の持ち主を見るのに使う(InstalledVerificationRecordStore)
    # Glibc は Linux で Hunspell のライブラリを実行時に読み込むのに使う(英単語の辞書．HunspellLexicon)
    "HajimePersistence": {"Foundation", "HajimeDomain", "HajimeApplication", "CoreGraphics", "CoreText", "Vision", "CryptoKit", "WinSDK", "CWindowsSpellCheck", "CWindowsHash", "CWindowsControl", "Glibc"},
    "HajimeIPC": {"Foundation", "HajimeDomain", "HajimeApplication", "WinSDK", "Glibc", "Darwin", "CWindowsControl"},
    # C のラッパー(Swift を持たない)．Windows の API を呼ぶだけで，このリポジトリのモジュールを使わない
    "CWindowsSpellCheck": set(),
    "CWindowsHash": set(),
    "CWindowsProcess": set(),
    "CWindowsControl": set(),
    # llama は自作の推論エンジンを llama.cpp と比べる確かめ(--inference-check)だけに使う
    "hajime-playground": {"Foundation", "HajimeDomain", "HajimeApplication", "HajimeEngine", "HajimePersistence", "HajimeConverter", "HajimeInference", "llama"},
    # ほかの道具から操作するコマンド．動いているエンジンに頼むだけで，変換はしない
    "hajime-ime": {"Foundation", "HajimeDomain", "HajimeApplication", "HajimePersistence", "HajimeIPC"},
    "hajime-engine-host": {
        "Foundation",
        "HajimeDomain",
        "HajimeApplication",
        "HajimeEngine",
        "HajimePersistence",
        "HajimeIPC",
    },
}

IMPORT_PATTERN = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:\w+\s+)?([A-Za-z_][\w.]*)")
# OS と標準の基盤．どのモジュールでも条件付きで使うことがあるので検査しない
ALWAYS_ALLOWED = {"Swift", "_Concurrency", "Dispatch", "os", "Synchronization"}


def check(root: Path) -> list[str]:
    sources = root / "core" / "Sources"
    if not sources.is_dir():
        return []
    violations: list[str] = []
    for module_dir in sorted(p for p in sources.iterdir() if p.is_dir()):
        module = module_dir.name
        allowed = ALLOWED.get(module)
        if allowed is None:
            violations.append(f"{module}: ALLOWED に無いモジュールです．層を決めて追記してください")
            continue
        for file in sorted(module_dir.rglob("*.swift")):
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), start=1):
                match = IMPORT_PATTERN.match(line)
                if not match:
                    continue
                imported = match.group(1).split(".")[0]
                if imported in ALWAYS_ALLOWED or imported in allowed:
                    continue
                violations.append(f"{file.relative_to(root)}:{number}: {module} から {imported} は import できません")
    return violations


def main(argv: list[str]) -> int:
    root = Path(argv[1]).resolve() if len(argv) > 1 else Path(__file__).resolve().parents[4]
    violations = check(root)
    for v in violations:
        print(v)
    if violations:
        return 1
    print("ok: 層の依存の向きに違反はありません")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
