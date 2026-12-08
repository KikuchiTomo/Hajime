#!/usr/bin/env python3
"""通しの試験で，スクリーンリーダーの代わりに読み上げの知らせ(AT-SPI の object:announcement)を聞いて，ファイルに書き出す．

使い方: announcements.py <書き出すファイル>
"""
import sys

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi  # noqa: E402

path = sys.argv[1]


def heard(event):
    text = event.any_data
    if isinstance(text, str):
        with open(path, "a", encoding="utf-8") as file:
            file.write(text + "\n")


listener = Atspi.EventListener.new(heard)
listener.register("object:announcement")
# 聞き始めたことを知らせる(空のファイルを置く)
open(path, "a", encoding="utf-8").close()
Atspi.event_main()
