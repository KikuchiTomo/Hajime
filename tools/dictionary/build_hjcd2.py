#!/usr/bin/env python3
"""自作のかな漢字変換のエンジンの辞書を，HJCD0001 から HJCD0003(引くときに触るページが少なく，小さい形)へ詰め直す．
中身(読み・語・語の並び・コスト・接続)は変えない．
使い方: build_hjcd2.py <入力.hjcd(HJCD0001)> <出力.hjcd(HJCD0003)> [ブロックの読みの数(既定 32)]

HJCD0003 の形(リトルエンディアン．各節は 4 バイトの境から):
  "HJCD0003"
  UInt32 × 12: 読みの数 R，語の数 E，ブロックの数 B，ブロックの読みの数 K，頭の読みの字の数 H，ブロックの本体のバイト数 D，
               品詞の数 P，意味の番号の数 M，読みの長さの上限，品詞の表の場所と長さ(0 なら無い．add_pos_table.py が入れる)，予備
  頭の読みの始まり [B + 1] UInt32 / 頭の読みの字 [H] UInt16(ブロックの最初の読み．引くときはここを 2 分探索する)
  ブロックの始まり [B + 1] UInt32(本体の中の位置)
  ブロックの本体 [D]: 読みごとに
      前の読みと同じ字の数 UInt8，残りの字の数 UInt8，残りの字 UInt16 × n，
      その読みの頭の部分になっている読みのうち最も長いもの(前の読み)の場所 UInt32(本体の中の位置．無ければ 0xFFFFFFFF)，語の数 UInt16，
      語ごとに 左の品詞 UInt16，右の品詞 UInt16，意味の番号 UInt16，コスト Float32，表記の字の数 UInt8，表記 UTF-16 × n
    (ブロックの最初の読みは同じ字の数が 0．読みの順と，読みの中の語の順は HJCD0001 と同じ．
     語を読みのすぐあとに置くと，引くときに触るページが少ない．語を別の節に分けると，見つけた読みの語を読むページが足されて増える)
    前の読みをたどると，入力の頭と一致する読みを，入力以下で最大の読みから 1 回の探索で全部集められる
  品詞の接続のコスト [P × P] Float32 / 意味の接続のコスト [M × M] Float32
"""
import mmap
import struct
import sys


def main():
    source, destination = sys.argv[1], sys.argv[2]
    block_size = int(sys.argv[3]) if len(sys.argv) > 3 else 32
    f = open(source, "rb")
    m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    assert m[:8] == b"HJCD0001"
    R, E, C, S, P, M, max_len, _ = struct.unpack_from("<8I", m, 8)

    def pad(x):
        return (x + 3) & ~3

    off = 40
    reading_starts = off
    off += (R + 1) * 4
    reading_chars = off
    off = pad(off + C * 2)
    entry_starts = off
    off += (R + 1) * 4
    entries = off
    off += E * 16
    surfaces = off
    off = pad(off + S)
    connections = off
    meanings = off + P * P * 4
    tail = m[connections:meanings + M * M * 4]

    rs = memoryview(m)[reading_starts:reading_starts + (R + 1) * 4].cast("I")
    es = memoryview(m)[entry_starts:entry_starts + (R + 1) * 4].cast("I")
    body = bytearray()
    stack = []
    block_starts = []
    head_starts = [0]
    head_chars = bytearray()
    previous = b""
    written_entries = 0
    skipped = 0
    for r in range(R):
        units = m[reading_chars + rs[r] * 2:reading_chars + rs[r + 1] * 2]
        if r % block_size == 0:
            block_starts.append(len(body))
            head_chars += units
            head_starts.append(len(head_chars) // 2)
            shared = 0
        else:
            shared = 0
            limit = min(len(units), len(previous)) // 2
            while shared < limit and units[shared * 2:shared * 2 + 2] == previous[shared * 2:shared * 2 + 2]:
                shared += 1
        rest = units[shared * 2:]
        assert shared < 256 and len(rest) // 2 < 256
        # 頭の部分になっている読みの山(並びの順なので，頭の部分は必ず前に出ている)
        while stack and not units.startswith(stack[-1][0]):
            stack.pop()
        link = stack[-1][1] if stack else 0xFFFFFFFF
        record = len(body)
        stack.append((units, record))
        body += struct.pack("<BB", shared, len(rest) // 2) + rest + struct.pack("<I", link)
        records = []
        for e in range(es[r], es[r + 1]):
            lid, rid, mid, slen, cost, soff = struct.unpack_from("<4HfI", m, entries + e * 16)
            surface = m[surfaces + soff:surfaces + soff + slen].decode("utf-8")
            encoded = surface.encode("utf-16-le")
            if len(encoded) // 2 > 255:
                skipped += 1
                continue
            records.append(struct.pack("<3HfB", lid, rid, mid, cost, len(encoded) // 2) + encoded)
        body += struct.pack("<H", len(records)) + b"".join(records)
        written_entries += len(records)
        previous = units
        if r % 1_000_000 == 0:
            print(f"{r} / {R}", file=sys.stderr)
    block_starts.append(len(body))
    B = len(block_starts) - 1
    H = len(head_chars) // 2

    out = bytearray(b"HJCD0003")
    out += struct.pack("<12I", R, written_entries, B, block_size, H, len(body), P, M, max_len, 0, 0, 0)
    out += struct.pack(f"<{B + 1}I", *head_starts)
    out += head_chars
    while len(out) % 4:
        out += b"\0"
    out += struct.pack(f"<{B + 1}I", *block_starts)
    out += body
    while len(out) % 4:
        out += b"\0"
    out += tail
    open(destination, "wb").write(out)
    print(f"読み {R}，語 {written_entries}(長すぎる表記で除いた語 {skipped})，ブロック {B}，本体 {len(body)} バイト，全体 {len(out)} バイト")


main()
