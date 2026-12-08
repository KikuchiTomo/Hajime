#!/usr/bin/env python3
"""通しの試験に使う入力欄．打たれた文字(確定した文字)を，変わるたびにファイルに書く．

使い方: editor.py <書き出し先のファイル>
"""
import sys

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk  # noqa: E402

output = sys.argv[1]
window = Gtk.Window(title="hajime-e2e")
window.set_default_size(640, 240)
window.move(100, 100)
view = Gtk.TextView()
view.set_left_margin(12)
view.set_top_margin(12)
window.add(view)


def changed(buffer):
    start, end = buffer.get_bounds()
    with open(output, "w", encoding="utf-8") as file:
        file.write(buffer.get_text(start, end, False))


view.get_buffer().connect("changed", changed)
window.connect("destroy", Gtk.main_quit)
window.show_all()
view.grab_focus()
Gtk.main()
