#!/usr/bin/env python3
"""Wayland の通しの試験で，画面の上の位置をマウスの左ボタンで押す．

コンポジター(wlroots)の仮のポインタのプロトコル(zwlr_virtual_pointer_manager_v1)を使う．画面の無い機械にはマウスが無く，
コンポジターは仮のポインタがつながっているあいだだけ，アプリにポインタがあると知らせる．アプリがポインタを使い始めるのを
待ってから動かして押すために，つないだまま間を空ける(1 回ごとにつなぎ直す道具では，押した知らせが届く前に切れる)．
Wayland のライブラリを入れずに済むよう，決まり(wayland.xml と wlr-virtual-pointer-unstable-v1.xml)のとおりにバイト列を組み立てて送る．

使い方: pointer.py <x> <y> <画面の幅> <画面の高さ>(どれも論理ピクセル)
"""
import os
import socket
import struct
import sys
import time

# オブジェクトの番号．1 は wl_display(決まり)．ほかは，作る順に 2 から詰めて付ける(飛ばすとコンポジターが断る)
DISPLAY = 1
REGISTRY = 2
# 要求と知らせの番号(決まりの中での並びの順)
DISPLAY_SYNC = 0
DISPLAY_GET_REGISTRY = 1
DISPLAY_ERROR = 0
REGISTRY_BIND = 0
REGISTRY_GLOBAL = 0
CALLBACK_DONE = 0
MANAGER_CREATE = 0
POINTER_MOTION_ABSOLUTE = 1
POINTER_BUTTON = 2
POINTER_FRAME = 4
MANAGER_INTERFACE = "zwlr_virtual_pointer_manager_v1"
# マウスの左のボタン(linux/input-event-codes.h の BTN_LEFT)
LEFT_BUTTON = 0x110
PRESSED = 1
RELEASED = 0
# アプリがポインタを使い始める・動きを受け取るのを待つ時間(秒)
PAUSE = 0.5


def text(value):
    """文字列の引数(長さ，NUL で終わるバイト列，4 バイトの境までの詰め物)"""
    data = value.encode() + b"\0"
    return struct.pack("<I", len(data)) + data + b"\0" * (-len(data) % 4)


class Connection:
    def __init__(self):
        path = os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ.get("WAYLAND_DISPLAY", "wayland-0"))
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.connect(path)
        self.buffer = b""
        self.last = REGISTRY

    def new_id(self):
        self.last += 1
        return self.last

    def send(self, target, opcode, payload=b""):
        self.socket.sendall(struct.pack("<II", target, (8 + len(payload)) << 16 | opcode) + payload)

    def events(self):
        """届いた知らせを 1 つずつ返す(オブジェクトの番号，知らせの番号，中身)"""
        while True:
            while len(self.buffer) >= 8:
                target, word = struct.unpack_from("<II", self.buffer)
                size = word >> 16
                if len(self.buffer) < size:
                    break
                payload, self.buffer = self.buffer[8:size], self.buffer[size:]
                yield target, word & 0xFFFF, payload
            received = self.socket.recv(4096)
            if not received:
                raise SystemExit("コンポジターとの接続が切れた")
            self.buffer += received

    def roundtrip(self):
        """ここまでの要求をコンポジターが処理し終えるのを待つ．途中で届いた，インターフェースの一覧(番号 → 名前)を返す"""
        callback = self.new_id()
        self.send(DISPLAY, DISPLAY_SYNC, struct.pack("<I", callback))
        found = {}
        for target, opcode, payload in self.events():
            if target == DISPLAY and opcode == DISPLAY_ERROR:
                # 中身は，断られたオブジェクトの番号・理由の番号・コンポジターの説明
                length = struct.unpack_from("<I", payload, 8)[0]
                raise SystemExit("コンポジターが要求を断った: " + payload[12 : 12 + length - 1].decode(errors="replace"))
            if target == REGISTRY and opcode == REGISTRY_GLOBAL:
                name, length = struct.unpack_from("<II", payload)
                found[payload[8 : 8 + length - 1].decode()] = name
            if target == callback and opcode == CALLBACK_DONE:
                return found


def main():
    x, y, width, height = (int(value) for value in sys.argv[1:5])
    connection = Connection()
    connection.send(DISPLAY, DISPLAY_GET_REGISTRY, struct.pack("<I", REGISTRY))
    found = connection.roundtrip()
    if MANAGER_INTERFACE not in found:
        raise SystemExit("コンポジターに仮のポインタのプロトコルが無い")
    manager = connection.new_id()
    connection.send(REGISTRY, REGISTRY_BIND, struct.pack("<I", found[MANAGER_INTERFACE]) + text(MANAGER_INTERFACE) + struct.pack("<II", 1, manager))
    # 座席は決めない(コンポジターが既定の座席に付ける)
    pointer = connection.new_id()
    connection.send(manager, MANAGER_CREATE, struct.pack("<II", 0, pointer))
    connection.roundtrip()
    time.sleep(PAUSE)

    def milliseconds():
        return int(time.monotonic() * 1000) & 0xFFFFFFFF

    connection.send(pointer, POINTER_MOTION_ABSOLUTE, struct.pack("<IIIII", milliseconds(), x, y, width, height))
    connection.send(pointer, POINTER_FRAME)
    connection.roundtrip()
    time.sleep(PAUSE)
    for state in (PRESSED, RELEASED):
        connection.send(pointer, POINTER_BUTTON, struct.pack("<III", milliseconds(), LEFT_BUTTON, state))
        connection.send(pointer, POINTER_FRAME)
        connection.roundtrip()
    time.sleep(PAUSE)


main()
