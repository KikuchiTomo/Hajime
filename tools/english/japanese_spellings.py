"""綴りが英単語と同じ日本語の語(kawasaki と 川崎)の回数を，data/english/word-counts.txt の 3 列目に足す(R-02)．

使い方: japanese_spellings.py <word-counts.txt> <辞書の TSV> <文のファイル(JSON Lines の output か，1 行 1 文)> ...

- 辞書の TSV は，かな漢字変換の辞書を書き出したもの(読み・表記・左の品詞の ID・右の品詞の ID・意味の ID・値)
- 調べるのは，英単語をローマ字として読んだ読みを持つ，漢字かひらがなの名詞．助詞と漢字をつないだ項目(が目)は除く
- 回数は，日本語の文に出た表記の数に，その表記をその読みで読む割合(辞書の値から求める．野手 は のて が 0.63)を掛けたもの．いちばん多い表記の回数を使う
- 表記が長い語の一部(素晴らしい の 素晴)でも数えてしまうので，辞書の値から求めた回数(物差しの名詞 データ の回数 × 値の差)より多ければ，そちらにする
- 書き足すのは，日本語の書き方の回数が，英字の書き方の回数の MINIMUM_RATIO 倍以上の語だけ．その語は，文の中で英単語にしない．
  差がそれより小さい語は，数え方の誤差の中なので，書き足さずに文の点で決める
- 表記と元の文は書き出さない．count_words.py のあとに動かす
"""

import collections
import json
import math
import multiprocessing
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/english"))

import count_words  # noqa: E402

ROMAJI_SOURCE = ROOT / "core/Sources/HajimeDomain/Romaji/RomajiTable+Default.swift"
KATAKANA = re.compile("[ァ-ヺー]+")
JAPANESE = re.compile("[一-龥々ぁ-んァ-ヺー]+")
PARTICLE_AND_KANJI = re.compile("[のがをにはでともへやか][一-龥]")
# 名詞の品詞の ID(azooKey の CIDData の一般名詞から数まで)
NOUNS = range(1285, 1296)
# 日本語の書き方のほうが多いとみなす倍率．1 から 1.6 まで変えても，開発用の英単語入りの 5,202 文の誤りは 572〜568 でほぼ変わらない
MINIMUM_RATIO = 1.5
# 回数の物差しにする名詞(word-counts.txt の「=noun」)
SCALE_NOUN = "データ"
WORD_LENGTHS = range(3, 13)
MAXIMUM_SPELLING = 6
VOWELS = "aiueo"


def romaji_table() -> dict:
    """標準のローマ字の表(RomajiTable+Default.swift)を読む"""
    source = ROMAJI_SOURCE.read_text(encoding="utf-8").split("makeStandardEntries()")[-1]
    head, extra = source.split("let extra")
    table = {}
    for consonant, row in re.findall(r'\("(\w*)", \[([^\]]*)\]\)', head):
        table.update({consonant + vowel: kana for vowel, kana in zip(VOWELS, re.findall(r'"([^"]*)"', row)) if kana})
    for prefix, kana in re.findall(r'\("(\w\w)", "(.)"\)', head):
        table.update({prefix + vowel: kana + small for vowel, small in zip(VOWELS, "ゃぃゅぇょ")})
    table.update(re.findall(r'"([^"]+)": "([^"]+)"', extra))
    return table


def reading(word: str, table: dict, prefixes: set) -> str | None:
    """ローマ字として読んだ読み．読めなければ None(Composition と同じ決まり)"""
    kana, pending = "", ""
    for key in word:
        if pending == "n" and key == "n":
            kana, pending = kana + "ん", ""
            continue
        pending += key
        while pending:
            if pending in table and pending not in prefixes:
                kana, pending = kana + table[pending], ""
            elif pending in prefixes or pending == "n":
                break
            elif len(pending) >= 2 and (pending[0] == pending[1] and pending[0] not in VOWELS or pending[:2] == "tc"):
                kana, pending = kana + "っ", pending[1:]
            elif pending[0] == "n" and pending[1] not in VOWELS + "y":
                kana, pending = kana + "ん", pending[1:]
            else:
                return None
    return kana + "ん" if pending == "n" else None if pending else kana


def hiragana(text: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヴ" else c for c in text)


def dictionary_rows(path: str):
    with open(path, encoding="utf-8", errors="ignore") as file:
        for line in file:
            columns = line.rstrip("\n").split("\t")
            if len(columns) > 5:
                yield hiragana(columns[0]), columns[1], int(columns[2]), float(columns[5])


def count_part(part: tuple) -> collections.Counter:
    """ファイルの start から end までに始まる行で，表記を長いものから探して数える"""
    path, start, end, spellings = part
    longest, heads = max(map(len, spellings)), {spelling[0] for spelling in spellings}
    counts = collections.Counter()
    is_json = path.endswith(".jsonl")
    with open(path, "rb") as file:
        if start:
            file.seek(start - 1)
            file.readline()
        while file.tell() < end:
            line = file.readline()
            if not line:
                break
            try:
                text = json.loads(line)["output"] if is_json else line.decode("utf-8")
            except (ValueError, KeyError):
                continue
            position = 0
            while position < len(text):
                if text[position] in heads:
                    for length in range(longest, 0, -1):
                        if text[position:position + length] in spellings:
                            counts[text[position:position + length]] += 1
                            position += length - 1
                            break
                position += 1
    return counts


def main() -> None:
    output, dictionary, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
    table = romaji_table()
    prefixes = {key[:length] for key in table for length in range(1, len(key))}
    readings = {word: reading(word, table, prefixes) for word in count_words.listed_words() if len(word) in WORD_LENGTHS}
    readings = {word: value for word, value in readings.items() if value}
    wanted = set(readings.values())
    found = collections.defaultdict(dict)
    for kana, spelling, left, value in dictionary_rows(dictionary):
        if (kana in wanted and left in NOUNS and len(spelling) <= MAXIMUM_SPELLING and JAPANESE.fullmatch(spelling)
                and not KATAKANA.fullmatch(spelling) and not PARTICLE_AND_KANJI.match(spelling)):
            found[kana][spelling] = max(value, found[kana].get(spelling, -math.inf))
    spellings = frozenset(spelling for group in found.values() for spelling in group)
    # 表記ごとに，その読みの名詞として読む割合を辞書の値(対数の確率)から求めるための，すべての読みの確率の和
    values = collections.defaultdict(float)
    scale_value = -math.inf
    for kana, spelling, _, value in dictionary_rows(dictionary):
        if spelling in spellings:
            values[spelling] += math.exp(value)
        if spelling == SCALE_NOUN and kana == hiragana(SCALE_NOUN):
            scale_value = max(scale_value, value)
    parts = []
    for path in paths:
        size = os.path.getsize(path)
        parts += [(path, start, min(size, start + count_words.PART_BYTES), spellings) for start in range(0, size, count_words.PART_BYTES)]
    counts = collections.Counter()
    with multiprocessing.Pool(3) as pool:
        for part in pool.imap_unordered(count_part, parts):
            counts += part
    header, english = [], {}
    for line in pathlib.Path(output).read_text(encoding="ascii").splitlines():
        if line[0] in "#=":
            header.append(line)
        else:
            columns = line.split("\t")
            english[columns[0]] = int(columns[1])
    scale = next(int(line.split("\t")[1]) for line in header if line.startswith("=noun\t")) / math.exp(scale_value)
    japanese = {}
    for word, kana in readings.items():
        best = max((min(counts[spelling] / values[spelling], scale) * math.exp(value) for spelling, value in found.get(kana, {}).items()), default=0)
        if round(best) >= max(english.get(word, 0), 1) * MINIMUM_RATIO:
            japanese[word] = round(best)
    with open(output, "w", encoding="ascii", newline="\n") as file:
        file.write("\n".join(header) + "\n")
        for word in sorted(english.keys() | japanese.keys()):
            file.write(f"{word}\t{english.get(word, 0)}" + (f"\t{japanese[word]}" if word in japanese else "") + "\n")
    print("日本語の書き方のほうが多い語", len(japanese))


if __name__ == "__main__":
    main()
