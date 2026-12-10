"""文字 n-gram の言語モデルの表(core の CharacterNGramModel が読む HJLM1 形式)を作る．

使い方:
    python3 -I tools/language-model/build.py <出力> <文のファイル>… [--order 4] [--minimum-count 2] [--exclude <TSV>…] [--prune-every <文の数>]

- 文のファイルは 1 行 1 文のテキスト(UTF-8)．「読み<TAB>文」の TSV なら 2 列目を使う
- --exclude の TSV(読み<TAB>期待する変換．「|」区切りで複数)は評価に使う文．期待する変換と同じ文と，
  8 文字以上の期待する変換を含む文は学習に使わない(評価の文で学習すると正解率が高く出るため)
- 表には，長さ 1 から次数までの文字の並びごとに，条件付き確率の対数 log(回数 / 前の並びの回数) を入れる．
  長さ 3 以上の並びは --minimum-count 回より少ないものを捨てる．並びが表に無いときは，読む側が短い並びに下げて点を引く(stupid backoff)
- 並びのキーは，並びの長さと UTF-8 のバイト列の FNV-1a(64 ビット)．core の CharacterNGramModel.hash と同じ計算

- --prune-every を付けると，その数の文を読むごとに，1 回しか出ていない長さ 3 以上の並びを捨てる(メモリを抑える．
  あとでもう一度出た並びは 1 から数え直すので，回数は少し小さくなる)

学習に使う文はライセンスを確かめたものだけにし，表を配布するときは出典を THIRD_PARTY_NOTICES.md に書く．
文の中身はどこにも送らない(このスクリプトは通信しない)．
"""
import argparse
import collections
import math
import re
import struct

BACKOFF = 0.4
MAGIC = b"HJLM1\0\0\0"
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


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output")
    parser.add_argument("inputs", nargs="+")
    parser.add_argument("--order", type=int, default=4)
    parser.add_argument("--minimum-count", type=int, default=2)
    parser.add_argument("--exclude", nargs="*", default=[])
    parser.add_argument("--prune-every", type=int, default=0)
    arguments = parser.parse_args()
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
    keys = sorted(table)
    with open(arguments.output, "wb") as file:
        file.write(MAGIC + struct.pack("<IIff", order, len(keys), math.log(1 / (total + len(counts[1]))), math.log(BACKOFF)))
        file.write(struct.pack(f"<{len(keys)}Q", *keys))
        file.write(struct.pack(f"<{len(keys)}f", *(table[key] for key in keys)))
    print(f"文 {sentence_count}，項目 {len(keys)}，{(24 + 12 * len(keys)) / 1e6:.1f} MB: {arguments.output}")


if __name__ == "__main__":
    main()
