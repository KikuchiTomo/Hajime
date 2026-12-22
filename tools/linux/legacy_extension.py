#!/usr/bin/env python3
"""GNOME Shell の拡張(apps/linux/gnome-shell/hajime-ime@haji.men．GNOME Shell 45 以降の作り)から，
GNOME Shell 42〜44 の作りの拡張(hajime-ime-legacy@haji.men)を作る．

GNOME Shell 45 で拡張の作り(モジュールの読み込み方と，拡張の入り口)が変わり，1 つのファイルで両方には対応できない．
中身は同じなので，読み込みの行と入り口だけを書き換えて作る(配布物を作るときに tools/linux/package.sh が呼ぶ)．

使い方: legacy_extension.py <元の拡張のフォルダ> <作る拡張のフォルダ>
"""
import json
import pathlib
import re
import sys

LEGACY_UUID = "hajime-ime-legacy@haji.men"
LEGACY_VERSIONS = ["42", "43", "44"]
# 新しい作りの読み込みの行と，古い作りでの書き方
IMPORTS = {
    "import Clutter from 'gi://Clutter';": "const Clutter = imports.gi.Clutter;",
    "import Cogl from 'gi://Cogl';": "const Cogl = imports.gi.Cogl;",
    "import Gio from 'gi://Gio';": "const Gio = imports.gi.Gio;",
    "import GLib from 'gi://GLib';": "const GLib = imports.gi.GLib;",
    "import St from 'gi://St';": "const St = imports.gi.St;",
    "import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';": "",
    "import {getIBusManager} from 'resource:///org/gnome/shell/misc/ibusManager.js';": "const {getIBusManager} = imports.misc.ibusManager;",
    "import * as Main from 'resource:///org/gnome/shell/ui/main.js';": "const Main = imports.ui.main;",
    "import {getInputSourceManager} from 'resource:///org/gnome/shell/ui/status/keyboard.js';": "const {getInputSourceManager} = imports.ui.status.keyboard;",
}
ENTRY = "export default class HajimeExtension extends Extension {"
LEGACY_ENTRY = "class HajimeExtension {"
INIT = "\n// GNOME Shell 42〜44 の拡張の入り口\nfunction init() {\n    return new HajimeExtension();\n}\n"


def convert(source: str) -> str:
    for modern, legacy in IMPORTS.items():
        if modern not in source:
            sys.exit(f"元の拡張に，書き換える行が無い: {modern}")
        source = source.replace(modern + "\n", legacy + "\n" if legacy else "")
    if re.search(r"^\s*(import|export)\b", source.replace(ENTRY, ""), flags=re.MULTILINE):
        sys.exit("元の拡張に，書き換え方を決めていない import・export がある")
    if ENTRY not in source:
        sys.exit("元の拡張に，拡張の入り口が無い")
    return source.replace(ENTRY, LEGACY_ENTRY) + INIT


def main() -> None:
    source, target = (pathlib.Path(argument) for argument in sys.argv[1:3])
    target.mkdir(parents=True, exist_ok=True)
    metadata = json.loads((source / "metadata.json").read_text(encoding="utf-8"))
    metadata["uuid"] = LEGACY_UUID
    metadata["shell-version"] = LEGACY_VERSIONS
    (target / "metadata.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (target / "extension.js").write_text(convert((source / "extension.js").read_text(encoding="utf-8")), encoding="utf-8")


if __name__ == "__main__":
    main()
