#!/usr/bin/env python3
"""Mozc を土台にして，自作のかな漢字変換のエンジン(HajimeConverter)が読む辞書(HJCD0001)を作る．azooKey のデータは使わない．

使い方:
    build_mozc_hjcd.py <出力.hjcd> [--scale S] [--dictionary <hajime-dictionary の置き場所>]

材料(すべて hajime-dictionary の中．読むだけで書き換えない)
- Mozc(コミット e5f1494): work/sources/mozc/ の dictionary00〜09.txt・id.def・connection_single_column.txt
- mozcdic-ut: work/sources/ut/mozcdic-ut-*.txt.bz2(Mozc の形．品詞の番号はすべて 0000)
- 外来語の英字の綴り: sources/wikidata-loanwords.tsv(Wikidata．CC0)
- 常用漢字: work/sources/unihan/Unihan-16.0.0.zip(壊れた書き方を見分けるのに使う)
- 語を除く決まり: tools/wordfilter.py・tools/brokenwords.py・tools/spelling.py(読み込んで使う．品詞の番号には関わらない部分だけ)

作り方(順に)
1. Mozc の語をすべて入れる(表記ゆれの補正の行 SPELLING_CORRECTION は，わざと誤った読みなので除く)．
   Mozc が土台なので，hajime-dictionary で azooKey の語の上に Mozc の語を足すときの除き方(tools/merge_mozc.py の broken)は当てない
   (数詞の促音の読み「じゅういっ」→ 十一 などは，Mozc では数と助数詞をつなぐのに要る)
2. 打った記号の読みの語を足す(PUNCTUATION)．Mozc の dictionary00〜09 には「、」「。」はあるが，疑問符と感嘆符は半角の ? ! の読みしかなく，
   かなを打つときの「？」「！」の読みの語が無いため(「、」「。」は Mozc に同じ語があるので重なって足されない)．
   品詞は Mozc の id.def にあるその記号の品詞，費用は Mozc の半角の語と同じ 0
3. 外来語の英字の綴りを足す(tools/add_loanwords.py と同じ決まりで，土台を Mozc にしたもの)．品詞は Mozc の
   名詞,一般(一般の語)・名詞,固有名詞,人名,一般(人)・名詞,固有名詞,一般(ほか)．費用は Mozc の目盛り(add_loanwords.py の値の差 × s)
4. mozcdic-ut の語を足す(tools/add_ut.py と同じ決まりで，土台を Mozc にしたもの)．品詞は辞書ごとに Mozc の番号で決める．
   費用は UT の費用(元から Mozc の目盛りで 8000〜9000)．いくつもの UT の辞書にある語は，辞書が 1 つ増えるごとに 0.3 × s 下げ，
   同じ読みの語が既にあれば，そのどれよりも 1.0 × s 高くする(既存の候補の並びを変えず，そのあとに足すため)
5. 読み・表記・左の品詞・右の品詞が同じ語は 1 つにし，費用は低いほうを残す
6. 読みの長さ(UTF-16)が MAX_UNITS を超える語，表記の長さ(UTF-16)が MAX_UNITS を超える語は除く(build_hjcd2.py が 1 バイトで長さを持つため)

費用: Mozc の整数の費用(語も接続も)を同じ係数 s で割って Float32 にする．低いほど良い．
接続の表: connection_single_column.txt は 1 行目が品詞の数 N，続いて N×N の値で，[前の語の右の品詞][次の語の左の品詞] の順
(README.md の「接続の表の向き」を参照)．HJCD の表も同じ向きなので，そのまま写す．
意味の接続は使わない(意味の番号の数 M = 1，語の意味の番号はすべて 0，表は 0)．

HJCD0001 の形は /home/tomo/hajime-ml/research/engine/build_hjcd.py と同じ．読みはカタカナ(Mozc のひらがなを置き換える)で，
UTF-16 の単位の順に並べ，読みごとに語は費用の低い順．
"""
import argparse
import array
import bz2
import collections
import math
import pathlib
import statistics
import struct
import sys
import time

import numpy as np

# 既定の係数．fit_scale.py の数字から決めた(README.md の「費用の係数 s」を参照)
DEFAULT_SCALE = 460.0
MAX_UNITS = 255
HIRAGANA_TO_KATAKANA = {code: code + 0x60 for code in range(0x3041, 0x3097)}

# 打った記号の読みの語: 読み，表記，Mozc の品詞の名前，費用
PUNCTUATION = [
    ("、", "、", "記号,読点,*,*,*,*,、", 0),
    ("。", "。", "記号,句点,*,*,*,*,。", 0),
    ("？", "？", "記号,句点,*,*,*,*,?", 0),
    ("！", "！", "記号,句点,*,*,*,*,!", 0),
]

# mozcdic-ut の辞書と品詞(tools/add_ut.py の SOURCES と同じ順と品詞．同じ組が複数の辞書にあれば先の辞書の品詞)
UT_SOURCES = [
    ("personal-names", "名詞,固有名詞,人名,一般,*,*,*"),
    ("place-names", "名詞,固有名詞,地域,一般,*,*,*"),
    ("sudachidict", "名詞,固有名詞,一般,*,*,*,*"),
    ("neologd", "名詞,固有名詞,一般,*,*,*,*"),
    ("jawiki", "名詞,固有名詞,一般,*,*,*,*"),
    ("edict2", "名詞,一般,*,*,*,*,*"),
]
UT_NOUNS_ONLY = {"edict2"}
# tools/add_ut.py の値(azooKey の目盛り)の差．× s で Mozc の目盛りにする
UT_MULTI_SOURCE_BONUS = 0.3
UT_SAME_READING_MARGIN = 1.0

# 外来語(tools/add_loanwords.py と同じ値．azooKey の目盛りの差なので × s で使う)
LOAN_KATAKANA_MARGIN = 2.0
LOAN_VARIANT_PENALTY = 0.5
LOAN_MIN_READING_LENGTH = 3
LOAN_NEW_READING_PENALTY = 1.0
LOAN_LINKS_BONUS_PER_DECADE = 0.3
LOAN_MAXIMUM_LINKS_BONUS = 0.9
LOAN_FEATURES = {
    "common": "名詞,一般,*,*,*,*,*",
    "proper": "名詞,固有名詞,一般,*,*,*,*",
    "person": "名詞,固有名詞,人名,一般,*,*,*",
}


def is_katakana(text):
    return all(0x30A1 <= ord(c) <= 0x30FA or c == "ー" for c in text)


def is_latin(text):
    return all(c.isascii() for c in text) and any(c.isalpha() for c in text)


def loan_variants(reading):
    """tools/add_loanwords.py の variants と同じ打ち方の揺れ"""
    result = {reading}
    voiced = reading
    for before, after in [("ヴァ", "バ"), ("ヴィ", "ビ"), ("ヴェ", "ベ"), ("ヴォ", "ボ"), ("ヴ", "ブ")]:
        voiced = voiced.replace(before, after)
    result.add(voiced)
    for value in list(result):
        result.add(value.replace("トゥ", "ツ"))
    for value in list(result):
        if len(value) >= 4 and value.endswith("ー") and not value.endswith("ーー"):
            result.add(value[:-1])
    return sorted(result)


class Words:
    """語の集まり．(読み, 表記, 左, 右) → (費用, 元)．同じ組は費用の低いほうを残す"""

    def __init__(self):
        self.items = {}
        self.by_reading = collections.defaultdict(list)

    def add(self, reading, surface, lid, rid, cost, source):
        key = (reading, surface, lid, rid)
        previous = self.items.get(key)
        if previous is None:
            self.items[key] = (cost, source)
            self.by_reading[reading].append(key)
        elif cost < previous[0]:
            self.items[key] = (cost, source)
            return False
        else:
            return False
        return True


def main():
    started = time.time()
    parser = argparse.ArgumentParser()
    parser.add_argument("destination")
    parser.add_argument("--scale", type=float, default=DEFAULT_SCALE)
    parser.add_argument("--dictionary", default="/home/tomo/hajime-dictionary")
    arguments = parser.parse_args()
    s = arguments.scale
    root = pathlib.Path(arguments.dictionary)
    sources = root / "work" / "sources"

    # hajime-dictionary の語を除く決まりを読み込む(読むだけ．__pycache__ を書かない)
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(root / "tools"))
    from brokenwords import SameReadingWords, broken, load_joyo  # noqa: E402
    from wordfilter import problem  # noqa: E402

    joyo = load_joyo(sources / "unihan" / "Unihan-16.0.0.zip")

    names = {}
    for line in (sources / "mozc" / "id.def").read_text(encoding="utf-8").splitlines():
        number, name = line.split(" ", 1)
        names[int(number)] = name
    id_of = {name: number for number, name in names.items()}
    assert len(id_of) == len(names), "Mozc の id.def に同じ名前の品詞があります"
    P = len(names)

    words = Words()
    stats = collections.OrderedDict()

    # 1. Mozc
    count = 0
    skipped = collections.Counter()
    for path in sorted((sources / "mozc").glob("dictionary0*.txt")):
        for line in path.read_text(encoding="utf-8").splitlines():
            columns = line.split("\t")
            if len(columns) != 5:
                skipped["表記ゆれの補正の行"] += 1
                continue
            reading, lid, rid, cost, surface = columns
            count += 1
            if not words.add(reading.translate(HIRAGANA_TO_KATAKANA), surface, int(lid), int(rid), int(cost), "mozc"):
                skipped["Mozc の中で重なる語"] += 1
    stats["Mozc"] = f"読んだ語 {count}，除いた行 {dict(skipped)}"

    # 2. 打った記号の読み
    added = 0
    for reading, surface, name, cost in PUNCTUATION:
        added += words.add(reading, surface, id_of[name], id_of[name], cost, "punctuation")
    stats["記号"] = f"足した語 {added}"

    def snapshot_same_reading():
        same = SameReadingWords()
        for (reading, surface, lid, _), (cost, _) in words.items.items():
            same.add(reading, surface, -cost / s, names[lid])
        return same

    # 3. 外来語の英字の綴り(tools/add_loanwords.py)
    existing_pairs = {(reading, surface) for reading, surface, _, _ in words.items}
    words_by_reading = collections.defaultdict(list)
    latin_costs = []
    known_latin = {}
    for (reading, surface, _, _), (cost, _) in words.items.items():
        words_by_reading[reading].append((surface, cost))
        if is_katakana(reading) and is_latin(surface):
            latin_costs.append(cost)
            known_latin[surface] = min(known_latin.get(surface, math.inf), cost)
    loan_base = statistics.median(latin_costs) + LOAN_NEW_READING_PENALTY * s
    loan = {}
    loan_skipped = collections.Counter()
    with open(root / "sources" / "wikidata-loanwords.tsv", encoding="utf-8") as file:
        for line in file:
            if line.startswith("#"):
                continue
            reading, surface, kind, links, _ = line.rstrip("\n").split("\t")
            for ruby in loan_variants(reading):
                if len(ruby) < LOAN_MIN_READING_LENGTH:
                    loan_skipped["読みが短い"] += 1
                    continue
                if (ruby, surface) in existing_pairs or (ruby, surface, kind) in loan:
                    loan_skipped["既にある"] += 1
                    continue
                present = words_by_reading.get(ruby, [])
                katakana = [cost for text, cost in present if text == ruby]
                if not katakana and any(not is_latin(text) for text, _ in present):
                    loan_skipped["かなや漢字の語の読み"] += 1
                    continue
                variant = ruby != reading
                if variant and kind != "common" and present:
                    loan_skipped["固有名詞の揺れの読みが既にある"] += 1
                    continue
                if surface in known_latin:
                    cost = known_latin[surface] + LOAN_VARIANT_PENALTY * s
                elif katakana:
                    cost = min(katakana) + LOAN_KATAKANA_MARGIN * s
                else:
                    bonus = min(LOAN_MAXIMUM_LINKS_BONUS, LOAN_LINKS_BONUS_PER_DECADE * math.log10(1 + int(links)))
                    cost = loan_base - bonus * s
                if variant:
                    cost += LOAN_VARIANT_PENALTY * s
                loan[(ruby, surface, kind)] = cost
    best = {}
    for (ruby, surface, kind), cost in loan.items():
        if (ruby, surface) not in best or best[(ruby, surface)][1] > cost:
            best[(ruby, surface)] = (kind, cost)
    added = collections.Counter()
    for (ruby, surface), (kind, cost) in sorted(best.items()):
        number = id_of[LOAN_FEATURES[kind]]
        if words.add(ruby, surface, number, number, int(round(cost)), "loanwords"):
            added[kind] += 1
    stats["外来語"] = (f"足した語 {sum(added.values())} {dict(added)}，足さなかったもの {dict(loan_skipped)}，"
                    f"新しい読みの基準の費用 {loan_base:.0f}")

    # 4. mozcdic-ut(tools/add_ut.py)
    existing_pairs = {(reading, surface) for reading, surface, _, _ in words.items}
    lowest_by_reading = {}
    for (reading, _, _, _), (cost, _) in words.items.items():
        lowest_by_reading[reading] = min(lowest_by_reading.get(reading, cost), cost)
    same_reading = snapshot_same_reading()
    found = {}
    read = collections.Counter()
    ut_skipped = collections.Counter()
    for name, feature in UT_SOURCES:
        number = id_of[feature]
        seen = set()
        with bz2.open(sources / "ut" / f"mozcdic-ut-{name}.txt.bz2", "rt", encoding="utf-8") as file:
            for line in file:
                columns = line.rstrip("\n").split("\t")
                read[name] += 1
                if len(columns) != 5 or not columns[3].isdigit():
                    ut_skipped["形の正しくない行"] += 1
                    continue
                reading, _, _, cost, surface = columns
                reading = reading.translate(HIRAGANA_TO_KATAKANA)
                key = (reading, surface)
                if key in existing_pairs:
                    ut_skipped["既にある"] += 1
                    continue
                reason = problem(reading, surface)
                if not reason and name in UT_NOUNS_ONLY and "ぁ" <= surface[-1] <= "ゟ":
                    reason = "ひらがなで終わる(名詞でない)"
                if reason:
                    ut_skipped[reason] += 1
                    continue
                if key in seen:
                    continue
                seen.add(key)
                if key in found:
                    previous_number, previous_cost, names_found = found[key]
                    found[key] = (previous_number, min(previous_cost, int(cost)), names_found + [name])
                else:
                    found[key] = (number, int(cost), [name])
    added = collections.Counter()
    capped = 0
    removed = collections.Counter()
    for (reading, surface), (number, cost, names_found) in sorted(found.items()):
        cost = cost - UT_MULTI_SOURCE_BONUS * s * (len(names_found) - 1)
        is_capped = reading in lowest_by_reading and cost < lowest_by_reading[reading] + UT_SAME_READING_MARGIN * s
        if is_capped:
            cost = lowest_by_reading[reading] + UT_SAME_READING_MARGIN * s
        reason = broken(reading, surface, -cost / s, same_reading, joyo, name=names[number].startswith("名詞,固有名詞,人名"))
        if reason:
            removed[reason] += 1
            continue
        capped += is_capped
        if words.add(reading, surface, number, number, int(round(cost)), "ut"):
            added[names_found[0]] += 1
    stats["UT"] = (f"足した語 {sum(added.values())}(最初に載っていた辞書ごと {dict(added)}，同じ読みの語の下に置いた語 {capped})，"
                   f"読んだ行 {dict(read)}，足さなかった行 {dict(ut_skipped)}，壊れた書き方として除いた語 {dict(removed)}")

    # 5・6. 長さで除いて並べ，書き出す
    groups = collections.defaultdict(list)
    too_long = collections.Counter()
    by_source = collections.Counter()
    for (reading, surface, lid, rid), (cost, source) in words.items.items():
        if not reading or len(reading.encode("utf-16-le")) // 2 > MAX_UNITS:
            too_long["読みが長い"] += 1
            continue
        if not surface or len(surface.encode("utf-16-le")) // 2 > MAX_UNITS or len(surface.encode("utf-8")) > 65535:
            too_long["表記が長いか空"] += 1
            continue
        groups[reading].append((cost, lid, rid, surface))
        by_source[source] += 1
    stats["長さで除いた語"] = dict(too_long)
    stats["入った語(元ごと)"] = dict(by_source)

    readings = sorted(groups, key=lambda text: text.encode("utf-16-be"))
    surface_position = {}
    surface_blob = bytearray()
    reading_starts = array.array("I", [0])
    reading_chars = array.array("H")
    entry_starts = array.array("I", [0])
    entries = bytearray()
    entry_count = 0
    max_len = 0
    for reading in readings:
        units = array.array("H")
        units.frombytes(reading.encode("utf-16-le"))
        reading_chars.extend(units)
        reading_starts.append(len(reading_chars))
        max_len = max(max_len, len(units))
        for cost, lid, rid, surface in sorted(groups[reading]):
            encoded = surface.encode("utf-8")
            position = surface_position.get(encoded)
            if position is None:
                position = len(surface_blob)
                surface_position[encoded] = position
                surface_blob += encoded
            entries += struct.pack("<HHHHfI", lid, rid, 0, len(encoded), cost / s, position)
            entry_count += 1
        entry_starts.append(entry_count)

    values = np.loadtxt(sources / "mozc" / "connection_single_column.txt", dtype=np.int64)
    assert int(values[0]) == P and len(values) == 1 + P * P, "接続の表の大きさが id.def と合いません"
    # [前の語の右の品詞][次の語の左の品詞] の順のまま
    connection = (values[1:].astype(np.float64) / s).astype("<f4").tobytes()
    meaning = struct.pack("<f", 0.0)

    def pad(blob):
        return bytes(blob) + b"\0" * ((-len(blob)) % 4)

    with open(arguments.destination, "wb") as output:
        output.write(b"HJCD0001")
        output.write(struct.pack("<8I", len(readings), entry_count, len(reading_chars), len(surface_blob), P, 1, max_len, 0))
        output.write(reading_starts.tobytes())
        output.write(pad(reading_chars.tobytes()))
        output.write(entry_starts.tobytes())
        output.write(bytes(entries))
        output.write(pad(surface_blob))
        output.write(connection)
        output.write(meaning)

    for key, value in stats.items():
        print(f"{key}: {value}")
    print(f"係数 s {s}，読み {len(readings)}，語 {entry_count}，読みの字 {len(reading_chars)}，表記 {len(surface_blob)} バイト"
          f"(違う表記 {len(surface_position)})，品詞 {P}，意味の番号 1，読みの長さの上限 {max_len}，"
          f"かかった時間 {time.time() - started:.0f} 秒")


main()
