#!/usr/bin/env python3
"""azooKey の品詞の番号(0〜1318)から，同じ品詞の名前の Mozc の品詞の番号への対応の表(pos_map.tsv)を作る．

使い方: make_pos_map.py <IPAdic の left-id.def> <Mozc の id.def> <出力の pos_map.tsv>

- azooKey の 0〜1315 は IPAdic(mecab-ipadic 2.7.0)の left-id と同じ番号．名前は left-id.def(EUC-JP)から読む
- 1316〜1318 は azooKey が足した番号で，left-id.def に無い．azooKey の辞書でその番号の付いた語を見て名前を決めた(EXTRA)
- 対応の探し方(上から順に，当たった段で止める．当たった Mozc の番号はすべて書く)
  1. 完全一致: 7 列の名前がそのまま同じ
  2. 語彙を除いて一致: azooKey 側の 7 列目(語彙)を * にした名前が同じ(IPAdic にだけ語彙の付いた番号があるとき)
  3. 6 列目まで一致: 7 列目を見ずに，6 列目(活用形)までが同じ Mozc の番号すべて(Mozc にだけ語彙の付いた番号があるとき)
  4. 活用型をまとめて一致: Mozc は活用の行の違いで接続が変わらない活用型を 1 つにまとめている(五段・サ行 や 五段・マ行 などは
     「五段動詞」，サ変・−スル と サ変・−ズル は「サ変」，上二・下二・四段 は「文語」)．5 列目をまとめた型に置き換えて，
     1・2 と同じ順(7 列目まで → 7 列目を * → 6 列目まで)で探す(GROUPED)
  5. 対応なし
  tools/merge_mozc.py(hajime-dictionary)の Mozc → IPAdic の引き直しと同じ段の考え方を，逆向きにしたもの
出力の列: azooKey の番号<TAB>品詞の名前<TAB>対応の段<TAB>Mozc の番号(コンマ区切り)<TAB>Mozc の品詞の名前(| 区切り)
"""
import collections
import pathlib
import sys

# azooKey が足した番号．azooKey の辞書(work/azookey.tsv)で，この番号の付いた語を見て決めた名前と，対応する Mozc の品詞の名前
EXTRA = {
    1316: ("記号,一般,*,*,*,*,*(azooKey が足した番号．付いている語は「*」の 1 語だけ)", ["記号,一般,*,*,*,*,*"]),
    1317: ("記号,句点,*,*,*,*,?(azooKey が足した番号．？ ? ❓ ¿ ⁇ などの疑問符 8 語)", ["記号,句点,*,*,*,*,?"]),
    1318: ("記号,句点,*,*,*,*,!(azooKey が足した番号．！ ! ‼️ ¡ ❗️ などの感嘆符 12 語)", ["記号,句点,*,*,*,*,!"]),
}


# Mozc が 1 つにまとめた活用型(5 列目)．IPAdic の型の頭 → Mozc の型
GROUPED = [("五段・", "五段動詞"), ("サ変・", "サ変"), ("上二・", "文語"), ("下二・", "文語"), ("四段・", "文語")]


def read_ids(path, encoding):
    ids = {}
    for line in pathlib.Path(path).read_bytes().decode(encoding).splitlines():
        number, name = line.split(" ", 1)
        ids[int(number)] = name
    return ids


def main():
    ipadic_path, mozc_path, destination = sys.argv[1:4]
    ipadic = read_ids(ipadic_path, "euc_jp")
    mozc = read_ids(mozc_path, "utf-8")
    by_name = collections.defaultdict(list)
    by_six = collections.defaultdict(list)
    for number, name in mozc.items():
        by_name[name].append(number)
        by_six[tuple(name.split(",")[:6])].append(number)
    rows = []
    counts = collections.Counter()
    for number in range(1319):
        if number in EXTRA:
            label, names = EXTRA[number]
            found = [m for name in names for m in by_name[name]]
            kind = "azooKey が足した番号(語を見て決めた)"
        else:
            label = ipadic[number]
            fields = label.split(",")
            if by_name.get(label):
                found, kind = by_name[label], "完全一致"
            elif fields[6] != "*" and by_name.get(",".join(fields[:6] + ["*"])):
                found, kind = by_name[",".join(fields[:6] + ["*"])], "語彙を除いて一致"
            elif by_six.get(tuple(fields[:6])):
                found, kind = by_six[tuple(fields[:6])], "6 列目まで一致"
            else:
                found, kind = [], "対応なし"
                group = next((after for before, after in GROUPED if fields[4].startswith(before)), None)
                if group:
                    grouped = fields[:4] + [group] + fields[5:]
                    found = (by_name.get(",".join(grouped)) or by_name.get(",".join(grouped[:6] + ["*"]))
                             or by_six.get(tuple(grouped[:6])) or [])
                    if found:
                        kind = "活用型をまとめて一致"
        counts[kind] += 1
        rows.append(f"{number}\t{label}\t{kind}\t{','.join(map(str, found))}\t{'|'.join(mozc[m] for m in found)}\n")
    with open(destination, "w", encoding="utf-8") as output:
        output.write("# azooKey の番号\t品詞の名前\t対応の段\tMozc の番号\tMozc の品詞の名前\n")
        output.writelines(rows)
    total = sum(counts.values())
    for kind, count in counts.most_common():
        print(f"{kind}: {count} / {total}({100 * count / total:.1f}%)")
    print(f"Mozc の番号のうち，どれかの azooKey の番号に対応したもの: "
          f"{len({int(m) for row in rows for m in row.split(chr(9))[3].split(',') if m})} / {len(mozc)}")


main()
