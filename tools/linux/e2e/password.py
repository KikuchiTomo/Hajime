#!/usr/bin/env python3
"""通しの試験に使うパスワードの入力欄．打たれた文字を，変わるたびにファイルに書く．

使い方: password.py <書き出し先のファイル>
"""
import sys

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk  # noqa: E402

output = sys.argv[1]
window = Gtk.Window(title="hajime-password")
window.set_default_size(400, 80)
window.move(800, 500)
entry = Gtk.Entry()
entry.set_visibility(False)
entry.set_input_purpose(Gtk.InputPurpose.PASSWORD)
window.add(entry)


def changed(_entry):
    with open(output, "w", encoding="utf-8") as file:
        file.write(entry.get_text())


entry.connect("changed", changed)
window.connect("destroy", Gtk.main_quit)
window.show_all()
entry.grab_focus()
Gtk.main()
