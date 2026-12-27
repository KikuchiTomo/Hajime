#!/usr/bin/env python3
"""Mozc を土台にした辞書(mozc.hjcd)に，今の辞書 dict062.hjcd(hajime-dictionary 0.6.2)の語のうち azooKey の元の語でない語を足す．

使い方:
    add_vocab.py <mozc.hjcd> <dict062.hjcd> <azooKey の元の語.tsv> <pos_map.tsv> <Mozc の id.def> <出力.hjcd>
                 [--stages <hajime-dictionary の work の置き場所>] [--exclude <除く語.tsv>] [--add-tsv <足す語.tsv>]...

- azooKey の元の語: tools/dump_azookey.py で azooKey_dictionary_storage(コミット 4d41852)の Dictionary から書き出した TSV．
  その (読み, 表記) の組の語は，品詞によらず足さない
- mozc.hjcd に同じ (読み, 表記) の組がある語も足さない(Mozc・UT・外来語の語として既に入っている)
- 品詞: dict062 の品詞の番号は azooKey の番号(IPAdic の left-id と同じ並び)．pos_map.tsv で Mozc の番号に写す．
  左と右は別々に写す．Mozc の番号がいくつもあれば，名前が最もよく合うものを選ぶ(choose):
    1. 7 列目(語彙)が表記と同じ  2. 7 列目が読み(ひらがな)と同じ  3. 7 列目が *
    4. 表記が 7 列目で終わる(長いものを先に．子供っぽい → っぽい)  5. 番号の最も小さいもの(どれにも当たらないとき．数を出す)
  pos_map で対応の無い品詞の語は足さない
- 意味の番号は 0．費用は dict062 の値のまま(mozc.hjcd は s = 460 で今の目盛りに合わせてある)
- 同じ (読み, 表記, 左, 右) は 1 つにし，費用は低いほう．読みごとに費用の低い順に並べ直す．接続の表は mozc.hjcd のものを写す
- --stages を渡すと，足した語の元を hajime-dictionary の work/ の段ごとのファイル(2026-12-12 に作ったもの)で見積もる．
  merged.tsv にあって azooKey の元の語でない語は Mozc，loanwords.tsv・ut.tsv・neologd.tsv・sudachi.tsv の足した部分(前の段の行の数より
  あとの行)はそれぞれ外来語・UT・NEologd・SudachiDict．どの段にも無い語は v0.6.0 で足した公共データなど(0.6.2 の work/ が手元に無いので，
  段のファイルの作りの違いで元が違って見える語もある)
- --add-tsv(いくつでも): dict062 の語を足したあとに，tools/dump_azookey.py の形の TSV(読み<TAB>表記<TAB>左<TAB>右<TAB>意味<TAB>値)の語を
  同じ決まりで足す(追加の語彙の辞書 large など)．値は azooKey の目盛りの「大きいほど良い」値なので，費用は −値(dict062 と同じ)．
  (読み, 表記) が azooKey の元の語(と --exclude の語)にあるか，その TSV を足す前の辞書(mozc.hjcd ＋ dict062 から足した語．
  前の --add-tsv で足した語も含む)にあれば足さない
"""
import argparse
import collections
import itertools
import mmap
import pathlib
import struct
import time

import numpy as np

HIRAGANA_TO_KATAKANA = {code: code + 0x60 for code in range(0x3041, 0x3097)}
KATAKANA_TO_HIRAGANA = {code: code - 0x60 for code in range(0x30A1, 0x30F7)}
MAX_UNITS = 255
ENTRY = np.dtype([("lid", "<u2"), ("rid", "<u2"), ("mid", "<u2"), ("slen", "<u2"), ("cost", "<f4"), ("soff", "<u4")])


class Hjcd:
    """HJCD0001 を読む"""

    def __init__(self, path):
        self.file = open(path, "rb")
        m = self.m = mmap.mmap(self.file.fileno(), 0, access=mmap.ACCESS_READ)
        assert m[:8] == b"HJCD0001", path
        self.R, self.E, C, S, self.P, self.M, _, _ = struct.unpack_from("<8I", m, 8)
        off = 40
        self.rs = np.frombuffer(m, dtype="<u4", count=self.R + 1, offset=off)
        off += (self.R + 1) * 4
        self.chars = off
        off = (off + C * 2 + 3) & ~3
        self.es = np.frombuffer(m, dtype="<u4", count=self.R + 1, offset=off)
        off += (self.R + 1) * 4
        self.entries = np.frombuffer(m, dtype=ENTRY, count=self.E, offset=off)
        off += self.E * 16
        self.surfaces = off
        self.tail = (off + S + 3) & ~3

    def readings(self):
        """(読み, 語の並び) を順に返す．語は (表記, 左, 右, 費用)"""
        m, rs, es, entries = self.m, self.rs, self.es, self.entries
        for r in range(self.R):
            reading = m[self.chars + int(rs[r]) * 2:self.chars + int(rs[r + 1]) * 2].decode("utf-16-le")
            words = []
            for e in entries[int(es[r]):int(es[r + 1])].tolist():
                lid, rid, _, slen, cost, soff = e
                words.append((m[self.surfaces + soff:self.surfaces + soff + slen].decode("utf-8"), lid, rid, cost))
            yield reading, words

    def connection_and_meaning(self):
        return self.m[self.tail:self.tail + (self.P * self.P + self.M * self.M) * 4]


def load_stages(work):
    """(読み, 表記) → 元．段のファイルは前の段の行を写し，そのあとに足した語を書いている"""
    work = pathlib.Path(work)
    azookey = set()
    with open(work / "azookey.tsv", encoding="utf-8") as f:
        for line in f:
            ruby, word = line.split("\t", 2)[:2]
            azookey.add((ruby, word))
    origin = {}
    with open(work / "merged.tsv", encoding="utf-8") as f:
        for line in f:
            key = tuple(line.split("\t", 2)[:2])
            if key not in azookey:
                origin.setdefault(key, "Mozc")
    previous = sum(1 for _ in open(work / "merged.tsv", encoding="utf-8"))
    for name, label in [("loanwords.tsv", "外来語"), ("ut.tsv", "UT"), ("neologd.tsv", "NEologd"), ("sudachi.tsv", "SudachiDict")]:
        count = previous
        with open(work / name, encoding="utf-8") as f:
            for line in itertools.islice(f, previous, None):
                origin.setdefault(tuple(line.split("\t", 2)[:2]), label)
                count += 1
        previous = count
    return origin


def main():
    started = time.time()
    parser = argparse.ArgumentParser()
    parser.add_argument("mozc")
    parser.add_argument("dict062")
    parser.add_argument("azookey")
    parser.add_argument("pos_map")
    parser.add_argument("id_def")
    parser.add_argument("destination")
    parser.add_argument("--stages")
    # azooKey の辞書の語から作った語(読み(カタカナ)<TAB>表記)．azooKey の元の語と同じく足さない(hajime-dictionary の助数詞の音の変わる読み)
    parser.add_argument("--exclude")
    parser.add_argument("--add-tsv", action="append", default=[])
    arguments = parser.parse_args()

    names = {}
    for line in open(arguments.id_def, encoding="utf-8"):
        number, name = line.rstrip("\n").split(" ", 1)
        names[int(number)] = name
    candidates = {}
    for line in open(arguments.pos_map, encoding="utf-8"):
        if line.startswith("#"):
            continue
        number, _, _, ids, _ = line.rstrip("\n").split("\t")
        candidates[int(number)] = [int(x) for x in ids.split(",")] if ids else []
    lexical = {number: name.split(",", 6)[6] if name.count(",") >= 6 else "*" for number, name in names.items()}

    fallback = collections.Counter()

    def choose(azk, surface, hiragana):
        found = candidates.get(azk, [])
        if len(found) <= 1:
            return found[0] if found else None
        for test in (lambda x: lexical[x] == surface, lambda x: lexical[x] == hiragana, lambda x: lexical[x] == "*"):
            for x in found:
                if test(x):
                    return x
        ending = [x for x in found if surface.endswith(lexical[x])]
        if ending:
            return max(ending, key=lambda x: (len(lexical[x]), -x))
        fallback[azk] += 1
        return min(found)

    azookey = set()
    with open(arguments.azookey, encoding="utf-8") as f:
        for line in f:
            ruby, word = line.split("\t", 2)[:2]
            azookey.add((ruby, word))
    if arguments.exclude:
        with open(arguments.exclude, encoding="utf-8") as f:
            for line in f:
                if line.strip() and not line.startswith("#"):
                    ruby, word = line.rstrip("\n").split("\t")[:2]
                    azookey.add((ruby, word))

    groups = {}
    mozc_pairs = set()
    base = Hjcd(arguments.mozc)
    mozc_count = 0
    for reading, words in base.readings():
        groups[reading] = {(surface, lid, rid): cost for surface, lid, rid, cost in words}
        mozc_pairs.update((reading, surface) for surface, _, _, _ in words)
        mozc_count += len(words)
    print(f"mozc.hjcd: 読み {len(groups)}，語 {mozc_count}（{time.time() - started:.0f} 秒）", flush=True)

    origin = load_stages(arguments.stages) if arguments.stages else {}
    if origin:
        print(f"段のファイルの語 {len(origin)}（{time.time() - started:.0f} 秒）", flush=True)

    counts = collections.Counter()
    added_by_origin = collections.Counter()
    added_pairs_by_origin = collections.Counter()
    unmapped = collections.Counter()
    source = Hjcd(arguments.dict062)
    for reading, words in source.readings():
        hiragana = reading.translate(KATAKANA_TO_HIRAGANA)
        pairs_added = set()
        for surface, lid, rid, cost in words:
            counts["dict062 の語"] += 1
            key = (reading, surface)
            if key in azookey:
                counts["azooKey の元の語として除いた"] += 1
                continue
            if key in mozc_pairs:
                counts["mozc.hjcd に同じ読み・表記があって除いた"] += 1
                continue
            if len(reading.encode("utf-16-le")) // 2 > MAX_UNITS or len(surface.encode("utf-16-le")) // 2 > MAX_UNITS:
                counts["長さで除いた"] += 1
                continue
            left, right = choose(lid, surface, hiragana), choose(rid, surface, hiragana)
            if left is None or right is None:
                counts["品詞を写せず除いた"] += 1
                unmapped[lid if left is None else rid] += 1
                continue
            group = groups.setdefault(reading, {})
            entry = (surface, left, right)
            if entry in group:
                counts["写した品詞で重なった"] += 1
                group[entry] = min(group[entry], cost)
                continue
            group[entry] = cost
            counts["足した"] += 1
            label = origin.get(key, "どの段にも無い(公共データなど)") if origin else "不明"
            added_by_origin[label] += 1
            if key not in pairs_added:
                pairs_added.add(key)
                added_pairs_by_origin[label] += 1
    print(f"dict062 を読んだ（{time.time() - started:.0f} 秒）", flush=True)

    # 足す元の TSV(large など)．足す前の辞書にある (読み, 表記) は，読みの語の並びを見て確かめる(組の集合を作るとメモリーが要るため)
    tsv_counts = collections.OrderedDict()
    for path in arguments.add_tsv:
        c = tsv_counts[path] = collections.Counter()
        added_here = set()
        with open(path, encoding="utf-8") as f:
            for line in f:
                columns = line.rstrip("\n").split("\t")
                if len(columns) != 6:
                    c["形の正しくない行"] += 1
                    continue
                reading, surface, lid, rid, _, value = columns
                c["読んだ語"] += 1
                key = (reading, surface)
                if key in azookey:
                    c["azooKey の元の語として除いた"] += 1
                    continue
                group = groups.get(reading)
                if group is not None and key not in added_here and any(s == surface for s, _, _ in group):
                    c["足す前の辞書に同じ読み・表記があって除いた"] += 1
                    continue
                if not reading or len(reading.encode("utf-16-le")) // 2 > MAX_UNITS or len(surface.encode("utf-16-le")) // 2 > MAX_UNITS:
                    c["長さで除いた"] += 1
                    continue
                hiragana = reading.translate(KATAKANA_TO_HIRAGANA)
                left, right = choose(int(lid), surface, hiragana), choose(int(rid), surface, hiragana)
                if left is None or right is None:
                    c["品詞を写せず除いた"] += 1
                    unmapped[int(lid) if left is None else int(rid)] += 1
                    continue
                cost = -float(value)
                group = groups.setdefault(reading, {})
                entry = (surface, left, right)
                if entry in group:
                    c["写した品詞で重なった"] += 1
                    group[entry] = min(group[entry], cost)
                    continue
                group[entry] = cost
                added_here.add(key)
                c["足した"] += 1
        print(f"{path} を読んだ（{time.time() - started:.0f} 秒）: {dict(c)}", flush=True)

    readings = sorted(groups, key=lambda text: text.encode("utf-16-be"))
    reading_starts = [0]
    reading_chars = bytearray()
    entry_starts = [0]
    entries = bytearray()
    surface_position = {}
    surface_blob = bytearray()
    entry_count = 0
    max_len = 0
    pack = struct.Struct("<HHHHfI").pack
    for reading in readings:
        units = reading.encode("utf-16-le")
        reading_chars += units
        reading_starts.append(len(reading_chars) // 2)
        max_len = max(max_len, len(units) // 2)
        for (surface, lid, rid), cost in sorted(groups[reading].items(), key=lambda item: item[1]):
            encoded = surface.encode("utf-8")
            position = surface_position.get(encoded)
            if position is None:
                position = len(surface_blob)
                surface_position[encoded] = position
                surface_blob += encoded
            entries += pack(lid, rid, 0, len(encoded), cost, position)
            entry_count += 1
        entry_starts.append(entry_count)

    def pad(blob):
        return bytes(blob) + b"\0" * ((-len(blob)) % 4)

    with open(arguments.destination, "wb") as output:
        output.write(b"HJCD0001")
        output.write(struct.pack("<8I", len(readings), entry_count, len(reading_chars) // 2, len(surface_blob), base.P, base.M,
                                 max_len, 0))
        output.write(struct.pack(f"<{len(reading_starts)}I", *reading_starts))
        output.write(pad(reading_chars))
        output.write(struct.pack(f"<{len(entry_starts)}I", *entry_starts))
        output.write(bytes(entries))
        output.write(pad(surface_blob))
        output.write(base.connection_and_meaning())

    for key, value in counts.items():
        print(f"{key}: {value}")
    print(f"足した語の元(語の数): {dict(added_by_origin.most_common())}")
    print(f"足した語の元(読み・表記の組の数): {dict(added_pairs_by_origin.most_common())}")
    print(f"写せなかった品詞(azooKey の番号: 語の数): {dict(unmapped.most_common())}")
    print(f"候補のどれにも名前が合わず，番号の最も小さいものにした品詞(azooKey の番号: 語の数): {dict(fallback.most_common(20))}"
          f"，合わせて {sum(fallback.values())}")
    print(f"出力: 読み {len(readings)}，語 {entry_count}，表記 {len(surface_blob)} バイト，読みの長さの上限 {max_len}，"
          f"かかった時間 {time.time() - started:.0f} 秒")


main()
