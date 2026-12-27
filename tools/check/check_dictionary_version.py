#!/usr/bin/env python3
"""同梱の辞書の版が，書いてある所のすべてで同じかを確かめる．

版は BundledDictionary.swift に 1 つ書き，取得と配布物を作る手順(シェル・PowerShell・ワークフロー・Makefile・project.yml)は，
その版の名前のフォルダを指す．替え残しがあると，配布物を作る所で初めて失敗する．
使い方: python3 -I tools/check/check_dictionary_version.py
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = "core/Sources/HajimeEngine/BundledDictionary.swift"
# 手順を書くファイル．通信の見本(protocol/fixtures)は，わざと古い版の名前を使う
STEPS = [".github/workflows", "Makefile", "apps/macos/project.yml", "tools"]
FOLDER = re.compile(r"hajime-converter-dictionary-(\d+\.\d+\.\d+)")
FETCH = {"tools/dictionary/fetch_converter_dictionary.sh": r'^version="([^"]+)"', "tools/dictionary/fetch_converter_dictionary.ps1": r"^\$version = ['\"]([^'\"]+)['\"]"}
# 一覧(Dictionary/SHA256SUMS)のハッシュ．取得の手順は，BundledDictionary.swift が確かめる値と同じものを確かめる
MANIFEST = {"tools/dictionary/fetch_converter_dictionary.sh": r'^manifest="([0-9a-f]{64})"', "tools/dictionary/fetch_converter_dictionary.ps1": r"^\$manifest = ['\"]([0-9a-f]{64})['\"]"}


def main() -> int:
    source = (ROOT / SOURCE).read_text(encoding="utf-8")
    version = re.search(r'static let version = "([^"]+)"', source).group(1)
    manifest = re.search(r'static let expectedManifestSHA256 = "([0-9a-f]{64})"', source).group(1)
    errors = []
    for name in subprocess.run(["git", "ls-files", *STEPS], cwd=ROOT, check=True, capture_output=True, text=True).stdout.splitlines():
        for number, line in enumerate((ROOT / name).read_text(encoding="utf-8", errors="ignore").splitlines(), start=1):
            errors += [f"{name}:{number}: 辞書の版が {found}(正しくは {version})" for found in FOLDER.findall(line) if found != version]
    for name, pattern in FETCH.items():
        found = re.search(pattern, (ROOT / name).read_text(encoding="utf-8-sig"), re.MULTILINE)
        if found is None or found.group(1) != version:
            errors.append(f"{name}: 取得する辞書の版が {found.group(1) if found else '読めません'}(正しくは {version})")
    for name, pattern in MANIFEST.items():
        found = re.search(pattern, (ROOT / name).read_text(encoding="utf-8-sig"), re.MULTILINE)
        if found is None or found.group(1) != manifest:
            errors.append(f"{name}: 辞書の一覧のハッシュが {found.group(1) if found else '読めません'}(正しくは {manifest})")
    for error in errors:
        print(error)
    if not errors:
        print(f"ok: 同梱の辞書の版は，どこも {version} です")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
