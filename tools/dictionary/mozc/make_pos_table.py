"""Mozc の品詞の番号の品詞の表(PartOfSpeechTable の文字の形)を作る．

今の品詞の表(azooKey の番号．hajime-playground --dump-part-of-speech の出力)の各組を，品詞の名前で Mozc の番号に写す．
Mozc の番号ごとに，品詞の名前が最もよく合う azooKey の番号(代わりの番号)を決め，その番号が入る組に入れる．
  1. pos_map.tsv で，その Mozc の番号に写る azooKey の番号(いくつもあれば，どれか 1 つでも組に入れば入れる)
  2. 無ければ，品詞の名前の前から 6 列(語彙を除く)，4 列，2 列，1 列が同じ azooKey の番号(番号の小さいもの)
文の頭と終わりは Mozc では 0．意味の番号は Mozc の辞書には無い(すべて 0)．

使い方: make_pos_table.py <今の品詞の表> <pos_map.tsv> <Mozc の id.def> <出力>
"""
import sys
from collections import defaultdict


def parse_ranges(text):
    result = []
    for part in text.split(","):
        low, _, high = part.partition("-")
        result.append((int(low), int(high or low)))
    return result


def format_ranges(values):
    values = sorted(set(values))
    parts = []
    for v in values:
        if parts and parts[-1][1] + 1 == v:
            parts[-1][1] = v
        else:
            parts.append([v, v])
    return ",".join(f"{a}" if a == b else f"{a}-{b}" for a, b in parts)


def main():
    table_path, map_path, id_def, out_path = sys.argv[1:5]
    numbers, sets, words = {}, {}, {}
    order = []
    for line in open(table_path, encoding="utf-8"):
        line = line.split("#", 1)[0].rstrip("\n")
        if not line.strip():
            continue
        name, value = line.split("\t")
        order.append(name)
        if name.startswith("word."):
            words[name] = int(value)
        elif "," in value or "-" in value:
            sets[name] = parse_ranges(value)
        else:
            numbers[name] = int(value)
            sets[name] = parse_ranges(value)

    azookey_names = {}
    to_mozc = defaultdict(set)
    for line in open(map_path, encoding="utf-8"):
        if line.startswith("#"):
            continue
        columns = line.rstrip("\n").split("\t")
        azookey = int(columns[0])
        azookey_names[azookey] = columns[1].split("(")[0]
        if len(columns) > 3 and columns[3]:
            for m in columns[3].split(","):
                if m.strip():
                    to_mozc[azookey].add(int(m))
    from_mozc = defaultdict(set)
    for a, ms in to_mozc.items():
        for m in ms:
            from_mozc[m].add(a)

    mozc_names = {}
    for line in open(id_def, encoding="utf-8"):
        number, name = line.rstrip("\n").split(" ", 1)
        mozc_names[int(number)] = name

    def prefix(name, n):
        return tuple(name.split(",")[:n])

    by_prefix = {n: defaultdict(list) for n in (6, 4, 2, 1)}
    for a in sorted(azookey_names):
        if a in (0, 1316):  # 文の頭と終わり・azooKey の終わりの番号は代わりに使わない
            continue
        for n in by_prefix:
            by_prefix[n][prefix(azookey_names[a], n)].append(a)
    stand_in = {}
    how = defaultdict(int)
    for m, name in mozc_names.items():
        if m in from_mozc:
            stand_in[m] = sorted(from_mozc[m])
            how["対応の表"] += 1
            continue
        for n in (6, 4, 2, 1):
            found = by_prefix[n].get(prefix(name, n))
            if found:
                stand_in[m] = [found[0]]
                how[f"前から {n} 列"] += 1
                break
        else:
            stand_in[m] = []
            how["無し"] += 1

    def mapped(ranges):
        return [m for m, alts in stand_in.items() if any(lo <= a <= hi for a in alts for lo, hi in ranges)]

    def single(azookey):
        found = sorted(to_mozc.get(azookey, []))
        assert found, azookey
        return found[0]

    out = []
    meaning_names = {"asTypedMeaning", "noMeaning", "yearMeaning"}
    for name in order:
        if name.startswith("word."):
            out.append(f"{name}\t{single(words[name])}")
        elif name in ("begin", "end"):
            out.append(f"{name}\t0")
        elif name in meaning_names:
            out.append(f"{name}\t0")
        elif name == "maximumClass":
            out.append(f"{name}\t{max(mozc_names)}")
        elif name in numbers:
            out.append(f"{name}\t{single(numbers[name])}")
        else:
            values = mapped(sets[name])
            if name == "unlearned":
                values.append(0)
            out.append(f"{name}\t{format_ranges(values)}")
    open(out_path, "w", encoding="utf-8").write("\n".join(out) + "\n")
    print("代わりの番号の決め方:", dict(how))
    for name in order:
        if name in sets and name not in numbers:
            print(f"{name}: azooKey {sum(hi - lo + 1 for lo, hi in sets[name])} 個 → Mozc {len(mapped(sets[name]))} 個")


if __name__ == "__main__":
    main()
