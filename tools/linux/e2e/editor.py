#!/usr/bin/env python3
"""通しの試験に使う入力欄．打たれた文字(確定した文字)を，変わるたびにファイルに書く．
入力位置(ウィンドウの中の x・y・幅・高さ)も，<書き出し先のファイル>.caret に書く(Wayland の試験が，入力位置に出る候補のウィンドウの場所を求めるのに使う)．

使い方: editor.py <書き出し先のファイル>
"""
import sys

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk  # noqa: E402

output = sys.argv[1]
window = Gtk.Window(title="hajime-e2e")
window.set_default_size(640, 240)
window.move(100, 100)
view = Gtk.TextView()
view.set_left_margin(12)
view.set_top_margin(12)
window.add(view)


# 入力位置を書き出すまで待つ時間(ミリ秒)．文字が変わった直後は，行の配置がまだ決まっていない
CARET_DELAY = 100


def write_caret():
    buffer = view.get_buffer()
    location = view.get_iter_location(buffer.get_iter_at_mark(buffer.get_insert()))
    x, y = view.buffer_to_window_coords(Gtk.TextWindowType.WIDGET, location.x, location.y)
    with open(output + ".caret", "w", encoding="utf-8") as file:
        file.write(f"{x} {y} {max(location.width, 1)} {location.height}\n")
    return GLib.SOURCE_REMOVE


def changed(buffer):
    start, end = buffer.get_bounds()
    with open(output, "w", encoding="utf-8") as file:
        file.write(buffer.get_text(start, end, False))
    GLib.timeout_add(CARET_DELAY, write_caret)


view.get_buffer().connect("changed", changed)
window.connect("destroy", Gtk.main_quit)
window.show_all()
view.grab_focus()
Gtk.main()
