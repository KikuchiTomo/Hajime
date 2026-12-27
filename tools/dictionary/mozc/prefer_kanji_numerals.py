"""Mozc を土台にした辞書(HJCD0001)で，同じ読みに算用数字の表記と漢数字の表記があり，算用数字の方が安い語の組の費用を入れ替える．

今の製品(辞書 0.6.2)と同じく，数は漢数字を先に出す(「ろくがつ」は「六月」，「はち」は「八」)．算用数字は候補には残す．
算用数字の表記の数字の続き(半角か全角)を漢数字にした表記を，同じ読みの語の中から探す．漢数字の書き方は 2 通り
(位取り: 12 → 十二，2026 → 二千二十六．1 字ずつ: 2026 → 二〇二六)を試す．

使い方: prefer_kanji_numerals.py <入力.hjcd(HJCD0001)> <出力.hjcd>
"""
import mmap
import re
import shutil
import struct
import sys

DIGITS = "〇一二三四五六七八九"
RUN = re.compile(r"[0-9０-９]+")


def positional(number):
    """位取りの漢数字(1 〜 9999．それ以外は None)"""
    if not 0 < number < 10000:
        return None
    text = ""
    for unit, name in ((1000, "千"), (100, "百"), (10, "十")):
        digit, number = divmod(number, unit)
        if digit:
            text += ("" if digit == 1 else DIGITS[digit]) + name
    return text + (DIGITS[number] if number else "")


def kanji_forms(surface):
    """算用数字の続きを漢数字にした表記の候補"""
    def normalized(run):
        return run.translate(str.maketrans("０１２３４５６７８９", "0123456789"))
    forms = set()
    by_digit = RUN.sub(lambda m: "".join(DIGITS[int(c)] for c in normalized(m.group())), surface)
    forms.add(by_digit)
    def place(m):
        run = normalized(m.group())
        value = positional(int(run)) if not run.startswith("0") else None
        return value if value is not None else "".join(DIGITS[int(c)] for c in run)
    forms.add(RUN.sub(place, surface))
    forms.discard(surface)
    return forms


def main():
    source, destination = sys.argv[1:3]
    shutil.copyfile(source, destination)
    f = open(destination, "r+b")
    m = mmap.mmap(f.fileno(), 0)
    assert m[:8] == b"HJCD0001"
    R, E, C, S, P, M, max_len, _ = struct.unpack_from("<8I", m, 8)
    pad = lambda x: (x + 3) & ~3
    off = 40
    off += (R + 1) * 4
    off = pad(off + C * 2)
    entry_starts = off
    off += (R + 1) * 4
    entries = off
    off += E * 16
    surfaces = off
    es = memoryview(m)[entry_starts:entry_starts + (R + 1) * 4].cast("I")
    swapped = 0
    examples = []
    for r in range(R):
        first, last = es[r], es[r + 1]
        if last - first < 2:
            continue
        items = []
        for e in range(first, last):
            lid, rid, mid, slen, cost, soff = struct.unpack_from("<4HfI", m, entries + e * 16)
            items.append((e, m[surfaces + soff:surfaces + soff + slen].decode("utf-8"), cost))
        by_surface = {}
        for e, surface, cost in items:
            if surface not in by_surface or cost < by_surface[surface][1]:
                by_surface[surface] = (e, cost)
        for e, surface, cost in items:
            if not RUN.search(surface):
                continue
            kanji = [(k, *by_surface[k]) for k in kanji_forms(surface) if k in by_surface]
            if not kanji:
                continue
            k_surface, k_entry, k_cost = min(kanji, key=lambda x: x[2])
            if cost < k_cost:
                struct.pack_into("<f", m, entries + e * 16 + 8, k_cost)
                struct.pack_into("<f", m, entries + k_entry * 16 + 8, cost)
                by_surface[surface] = (e, k_cost)
                by_surface[k_surface] = (k_entry, cost)
                swapped += 1
                if len(examples) < 12:
                    examples.append(f"{surface} {cost:.2f}→{k_cost:.2f}")
    m.flush()
    print(f"入れ替えた組 {swapped}．例: {'，'.join(examples)}")


if __name__ == "__main__":
    main()
