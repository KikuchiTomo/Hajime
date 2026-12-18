"""文字 n-gram の言語モデル(core の CharacterNGramModel が読む HJLM2 形式)を作る．

使い方:
    python3 -I tools/language-model/build.py <出力> <文のファイル>… [--order 4] [--minimum-count 2] [--exclude <TSV>…] [--prune-every <文の数>] [--format 1|2]
    python3 -I tools/language-model/build.py <出力> --convert <HJLM1 の言語モデル>

- 文のファイルは 1 行 1 文のテキスト(UTF-8)．「読み<TAB>文」の TSV なら 2 列目を使う
- --exclude の TSV(読み<TAB>期待する変換．「|」区切りで複数)は評価に使う文．期待する変換と同じ文と，
  8 文字以上の期待する変換を含む文は学習に使わない(評価の文で学習すると正解率が高く出るため)
- データには，長さ 1 から次数までの文字の並びごとに，条件付き確率の対数 log(回数 / 前の並びの回数) を入れる．
  長さ 3 以上の並びは --minimum-count 回より少ないものを捨てる．並びがデータに無いときは，読む側が短い並びに下げて点を引く(stupid backoff)
- 並びのキーは，並びの長さと UTF-8 のバイト列の FNV-1a(64 ビット)．core の CharacterNGramModel.hash と同じ計算

- --prune-every を付けると，その数の文を読むごとに，1 回しか出ていない長さ 3 以上の並びを捨てる(メモリを抑える．
  あとでもう一度出た並びは 1 から数え直すので，回数は少し小さくなる)

- HJLM2(既定)は 1 項目 5 バイトの小さい形．キーの上位 32 ビットで区画に分け，区画の中に「キーの下位 28 ビットの指紋 + 12 ビットに丸めた点」を
  昇順に並べる．同じ区画で指紋が重なった並びは，点の大きい方だけを残す．データに無い並びでも，区画の中に同じ指紋があればその点が付く
  (区画あたり平均 8 項目なら，1 回の参照で約 13 万分の 1)．--format 1 は 1 項目 12 バイトの HJLM1(キーと点をそのまま持つ)
- --convert は，HJLM1 のデータを同じ中身の HJLM2 に書き直す(文から作り直さずに済む)

学習に使う文はライセンスを確かめたものだけにし，データを配布するときは出典を THIRD_PARTY_NOTICES.md に書く．
文の中身はどこにも送らない(このスクリプトは通信しない)．
"""
import argparse
import collections
import math
import re
import struct

BACKOFF = 0.4
MAGIC = b"HJLM1\0\0\0"
MAGIC2 = b"HJLM2\0\0\0"
FINGERPRINT_BITS = 28
ENTRY_BYTES = 5
VALUE_BITS = ENTRY_BYTES * 8 - FINGERPRINT_BITS
ENTRIES_PER_BUCKET = 8
MINIMUM_FRAGMENT = 8


def fnv1a(sequence: str) -> int:
    value = 0xCBF29CE484222325
    for byte in bytes([len(sequence)]) + sequence.encode("utf-8"):
        value = ((value ^ byte) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return value


def sentences(paths, excluded_sentences, excluded_fragments):
    for path in paths:
        with open(path, encoding="utf-8") as file:
            for line in file:
                text = line.rstrip("\n").split("\t")[-1] if "\t" not in line else line.rstrip("\n").split("\t")[1]
                if not text or text in excluded_sentences or (excluded_fragments and excluded_fragments.search(text)):
                    continue
                yield text


def write_hjlm1(path, order, unknown, backoff, table):
    keys = sorted(table)
    with open(path, "wb") as file:
        file.write(MAGIC + struct.pack("<IIff", order, len(keys), unknown, backoff))
        file.write(struct.pack(f"<{len(keys)}Q", *keys))
        file.write(struct.pack(f"<{len(keys)}f", *(table[key] for key in keys)))
    return len(keys), 24 + 12 * len(keys)


def write_hjlm2(path, order, unknown, backoff, table):
    """印 8 バイト，次数・項目の数・知らない文字の点・下がるときの点・区画の数・指紋のビット数・点の最小値・点の刻み幅(各 4 バイト)，
    区画の先頭位置 UInt32 ×(区画の数 + 1)，項目 5 バイト(指紋 << 12 | 丸めた点．区画の中で昇順)× 項目の数"""
    bucket_count = max(1, len(table) // ENTRIES_PER_BUCKET)
    minimum = min(table.values(), default=0.0)
    levels = (1 << VALUE_BITS) - 1
    step = (max(table.values(), default=0.0) - minimum) / levels or 1.0
    entries = {}
    for key, value in table.items():
        slot = ((((key >> 32) * bucket_count) >> 32) << FINGERPRINT_BITS) | (key & ((1 << FINGERPRINT_BITS) - 1))
        entries[slot] = max(value, entries.get(slot, value))
    offsets = [0] * (bucket_count + 1)
    packed = []
    for slot in sorted(entries):
        offsets[(slot >> FINGERPRINT_BITS) + 1] += 1
        quantized = min(levels, max(0, round((entries[slot] - minimum) / step)))
        packed.append(((slot & ((1 << FINGERPRINT_BITS) - 1)) << VALUE_BITS) | quantized)
    for index in range(bucket_count):
        offsets[index + 1] += offsets[index]
    with open(path, "wb") as file:
        file.write(MAGIC2 + struct.pack("<IIffIIff", order, len(packed), unknown, backoff, bucket_count, FINGERPRINT_BITS, minimum, step))
        file.write(struct.pack(f"<{len(offsets)}I", *offsets))
        file.write(b"".join(entry.to_bytes(ENTRY_BYTES, "little") for entry in packed))
    return len(packed), 40 + 4 * len(offsets) + ENTRY_BYTES * len(packed)


def read_hjlm1(path):
    with open(path, "rb") as file:
        data = file.read()
    if data[:8] != MAGIC:
        raise SystemExit("HJLM1 のデータではありません: " + path)
    order, count, unknown, backoff = struct.unpack_from("<IIff", data, 8)
    if len(data) != 24 + 12 * count:
        raise SystemExit("データの大きさが合いません: " + path)
    keys = struct.unpack_from(f"<{count}Q", data, 24)
    values = struct.unpack_from(f"<{count}f", data, 24 + 8 * count)
    return order, unknown, backoff, dict(zip(keys, values))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output")
    parser.add_argument("inputs", nargs="*")
    parser.add_argument("--order", type=int, default=4)
    parser.add_argument("--minimum-count", type=int, default=2)
    parser.add_argument("--exclude", nargs="*", default=[])
    parser.add_argument("--prune-every", type=int, default=0)
    parser.add_argument("--format", type=int, choices=(1, 2), default=2)
    parser.add_argument("--convert", metavar="HJLM1")
    arguments = parser.parse_args()
    write = write_hjlm2 if arguments.format == 2 else write_hjlm1
    if arguments.convert:
        order, unknown, backoff, table = read_hjlm1(arguments.convert)
        count, size = write(arguments.output, order, unknown, backoff, table)
        print(f"項目 {len(table)} → {count}，{size / 1e6:.1f} MB: {arguments.output}")
        return
    if not arguments.inputs:
        parser.error("文のファイルか --convert を渡してください")
    order = arguments.order
    if not 1 <= order <= 8:
        parser.error("--order は 1 から 8")

    excluded_sentences, fragments = set(), []
    for path in arguments.exclude:
        with open(path, encoding="utf-8") as file:
            for line in file:
                columns = line.rstrip("\n").split("\t")
                if line.startswith("#") or len(columns) < 2:
                    continue
                for expected in columns[1].split("|"):
                    excluded_sentences.add(expected)
                    if len(expected) >= MINIMUM_FRAGMENT:
                        fragments.append(re.escape(expected))
    excluded_fragments = re.compile("|".join(fragments)) if fragments else None

    counts = [collections.Counter() for _ in range(order + 1)]
    contexts = [collections.Counter() for _ in range(order + 1)]
    sentence_count = 0
    for text in sentences(arguments.inputs, excluded_sentences, excluded_fragments):
        sentence_count += 1
        padded = "^" * (order - 1) + text + "$"
        for position in range(order - 1, len(padded)):
            for length in range(1, order + 1):
                counts[length][padded[position - length + 1:position + 1]] += 1
                contexts[length][padded[position - length + 1:position]] += 1
        if arguments.prune_every and sentence_count % arguments.prune_every == 0:
            for length in range(3, order + 1):
                counts[length] = collections.Counter({sequence: count for sequence, count in counts[length].items() if count > 1})

    total = sum(counts[1].values())
    table = {}
    for length in range(1, order + 1):
        for sequence, count in counts[length].items():
            if length >= 3 and count < arguments.minimum_count:
                continue
            table[fnv1a(sequence)] = math.log(count / contexts[length][sequence[:-1]])
    count, size = write(arguments.output, order, math.log(1 / (total + len(counts[1]))), math.log(BACKOFF), table)
    print(f"文 {sentence_count}，項目 {count}，{size / 1e6:.1f} MB: {arguments.output}")

if __name__ == "__main__":
    main()
