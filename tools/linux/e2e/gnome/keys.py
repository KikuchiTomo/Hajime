#!/usr/bin/env python3
"""通しの試験で，画面の無い GNOME Shell にキーを送る(Mutter の RemoteDesktop の API)．
キーボードは，この API のセッションを開いているあいだだけ在る(閉じると入力欄からフォーカスが外れる)ので，
開いたまま <頼みを受け取る FIFO> から 1 行ずつ頼みを読み，済んだら <FIFO>.done に 1 行書く．

使い方: keys.py <頼みを受け取る FIFO>
  頼みの 1 行は，空白で区切った次の並び
  text:<文字>   文字を 1 つずつ打つ(ASCII)
  key:<名前>    キーを 1 つ押す(space・Return・Escape など，X11 の keysym の名前)
  move:<dx>,<dy> ポインタを今の位置から (dx, dy) だけ動かす
  click:         左のボタンを押す
"""
import sys
import time

import gi

gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib  # noqa: E402

BUS = "org.gnome.Mutter.RemoteDesktop"
# キーを押してから離すまで・次のキーまでの時間(秒)
PRESS = 0.02
INTERVAL = 0.04
# マウスの左のボタン(linux/input-event-codes.h の BTN_LEFT)
LEFT_BUTTON = 0x110

connection = Gio.bus_get_sync(Gio.BusType.SESSION, None)


def call(path, interface, method, parameters=None):
    return connection.call_sync(BUS, path, interface, method, parameters, None, Gio.DBusCallFlags.NONE, -1, None)


(session,) = call("/org/gnome/Mutter/RemoteDesktop", BUS, "CreateSession").unpack()
call(session, BUS + ".Session", "Start")


def press(keysym):
    for state in (True, False):
        call(session, BUS + ".Session", "NotifyKeyboardKeysym", GLib.Variant("(ub)", (keysym, state)))
        time.sleep(PRESS)
    time.sleep(INTERVAL)


def perform(argument):
    kind, _, value = argument.partition(":")
    if kind == "text":
        for character in value:
            press(Gdk.unicode_to_keyval(ord(character)))
    elif kind == "key":
        keysym = Gdk.keyval_from_name(value)
        if keysym == Gdk.KEY_VoidSymbol:
            sys.exit(f"知らないキー: {value}")
        press(keysym)
    elif kind == "move":
        dx, dy = (float(part) for part in value.split(","))
        call(session, BUS + ".Session", "NotifyPointerMotionRelative", GLib.Variant("(dd)", (dx, dy)))
        time.sleep(INTERVAL)
    elif kind == "click":
        for state in (True, False):
            call(session, BUS + ".Session", "NotifyPointerButton", GLib.Variant("(ib)", (LEFT_BUTTON, state)))
            time.sleep(PRESS)
    else:
        sys.exit(f"知らない指定: {argument}")


requests = sys.argv[1]
while True:
    # 書く側が閉じるたびに開き直す
    with open(requests, encoding="utf-8") as file:
        for line in file:
            for argument in line.split():
                perform(argument)
            with open(requests + ".done", "w", encoding="utf-8") as done:
                done.write("\n")
