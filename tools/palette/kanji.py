"""漢字のパレットのデータ(data/palette/kanji.tsv)を作る．

使い方:
    python3 -I tools/palette/kanji.py <Unihan.zip> <radicals.txt> <Unicode のバージョン> <出力.tsv>

Unihan.zip は Unicode の漢字のデータベース(UAX #38)．tools/palette/update-kanji.sh が取ってきてハッシュを確かめる．
radicals.txt は部首の字・別の形・名前の読み(このリポジトリで書いたデータ)．

出力は 2 種類の行で，列はタブで区切る(HajimeDomain の KanjiTable が読む)．
    radical  番号  画数  字  別の形  名前の読み
    字  部首の番号  部首を除いた画数  総画数  音読み  訓読み
- 部首の行は radicals.txt のとおり(康熙字典の 214 の部首)．別の形と名前の読みは | で区切る
- 漢字の行は JIS X 0208(kJis0)と JIS X 0213(kJIS0213)の漢字．日本語の書体が描ける字に限るため
- 部首の番号は kRSUnicode の 1 つ目の値(簡略の形の部首を示す「'」は除く)．部首そのものの字(部首を除いた画数が 0)を示す値があればそちら
  (亀・歯・竜・斉)
- 画数は日本の字の形で数えたいので，kRSAdobe_Japan1_6(Adobe-Japan1-6 の字の形の部首の画数と部首を除いた画数)から取る．
  kTotalStrokes は中国と台湾の字の形の画数なので，辶・艹 の字や「海」などで日本の画数と食い違う．
  kRSAdobe_Japan1_6 に kRSUnicode と同じ部首の値が無い字(区・舎など)は，kRSAdobe_Japan1_6 の 1 つ目の部首にする．
  kRSAdobe_Japan1_6 の無い字は kRSUnicode と kTotalStrokes から取る
- 読みは kJapanese(カタカナが音読み，ひらがなが訓読み)．無い字は kJapaneseOn と kJapaneseKun(ローマ字)をかなにする．
  互換漢字で読みの無い字は，もとの字(kCompatibilityVariant)の読みにする．音読みもひらがなで書き，| で区切る
- 並びは部首の番号・部首を除いた画数・総画数・符号位置の順
"""

import io
import re
import sys
import zipfile

PROPERTIES = {
    "kRSUnicode", "kTotalStrokes", "kRSAdobe_Japan1_6", "kJis0", "kJIS0213", "kJapanese", "kJapaneseOn", "kJapaneseKun", "kCompatibilityVariant",
}
RADICAL_COUNT = 214

# kJapaneseOn と kJapaneseKun のローマ字(ヘボン式．長音は OU・UU と書く)をひらがなにする表
VOWELS = "AIUEO"
ROWS = {
    "": "あいうえお", "K": "かきくけこ", "S": "さしすせそ", "T": "たちつてと", "N": "なにぬねの", "H": "はひふへほ", "M": "まみむめも",
    "R": "らりるれろ", "G": "がぎぐげご", "Z": "ざじずぜぞ", "D": "だぢづでど", "B": "ばびぶべぼ", "P": "ぱぴぷぺぽ",
}
SINGLES = {"YA": "や", "YU": "ゆ", "YO": "よ", "WA": "わ", "WO": "を", "SHI": "し", "CHI": "ち", "TSU": "つ", "FU": "ふ", "JI": "じ"}
CONTRACTED = {"KY": "き", "GY": "ぎ", "SH": "し", "J": "じ", "CH": "ち", "NY": "に", "HY": "ひ", "BY": "び", "PY": "ぴ", "MY": "み", "RY": "り"}


def kana_table():
    table = dict(SINGLES)
    for consonant, row in ROWS.items():
        for vowel, kana in zip(VOWELS, row):
            table[consonant + vowel] = kana
    for consonant, kana in CONTRACTED.items():
        for vowel, small in zip("AUO", "ゃゅょ"):
            table[consonant + vowel] = kana + small
    return table


KANA = kana_table()


def romaji_to_hiragana(text):
    """ヘボン式のローマ字をひらがなにする．かなにできなければ None"""
    result = ""
    rest = text.upper()
    while rest:
        # 促音(同じ子音の重なりと TCH)
        if len(rest) >= 2 and rest[0] not in VOWELS + "N" and (rest[0] == rest[1] or rest[:3] == "TCH"):
            result += "っ"
            rest = rest[1:]
            continue
        for length in (3, 2, 1):
            if rest[:length] in KANA:
                result += KANA[rest[:length]]
                rest = rest[length:]
                break
        else:
            if rest[0] == "N":
                result += "ん"
                rest = rest[1:].removeprefix("'")
            else:
                return None
    return result


def to_hiragana(text):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in text)


def read_unihan(path):
    properties = {}
    with zipfile.ZipFile(path) as archive:
        for name in sorted(archive.namelist()):
            if not name.endswith(".txt"):
                continue
            with io.TextIOWrapper(archive.open(name), encoding="utf-8") as lines:
                for line in lines:
                    if not line.startswith("U+"):
                        continue
                    code, key, value = line.rstrip("\n").split("\t", 2)
                    if key in PROPERTIES:
                        properties.setdefault(int(code[2:], 16), {})[key] = value
    return properties


def radical_values(entry):
    """kRSUnicode の値を (部首の番号, 部首を除いた画数) の並びにする"""
    values = []
    for value in entry["kRSUnicode"].split():
        radical, residual = value.split(".")
        values.append((int(radical.rstrip("'")), int(residual)))
    return values


def adobe_values(entry):
    """kRSAdobe_Japan1_6 の値(CID の字の形だけ)を (部首の番号, 部首の画数, 部首を除いた画数) の並びにする"""
    values = []
    for value in entry.get("kRSAdobe_Japan1_6", "").split():
        kind, _, strokes = value.split("+")
        if kind == "C":
            values.append(tuple(int(part) for part in strokes.split(".")))
    return values


def classify(entry):
    """(部首の番号, 部首を除いた画数, 総画数)"""
    unicode_values = radical_values(entry)
    radical, residual = next((value for value in unicode_values if value[1] == 0), unicode_values[0])
    adobe = adobe_values(entry)
    if not adobe:
        return radical, residual, int(entry["kTotalStrokes"].split()[0])
    chosen = next((value for value in adobe if value[0] == radical), adobe[0])
    return chosen[0], chosen[2], chosen[1] + chosen[2]


def readings(entry, properties):
    """(音読み, 訓読み)．どちらもひらがなの並び"""
    source = entry
    if not any(key in entry for key in ("kJapanese", "kJapaneseOn", "kJapaneseKun")) and "kCompatibilityVariant" in entry:
        source = properties.get(int(entry["kCompatibilityVariant"][2:], 16), {})
    on, kun = [], []
    if "kJapanese" in source:
        for reading in source["kJapanese"].split():
            is_on = all("ァ" <= c <= "ヶ" or c == "ー" for c in reading)
            target = on if is_on else kun
            kana = to_hiragana(reading)
            if kana not in target:
                target.append(kana)
        return on, kun
    for key, target in (("kJapaneseOn", on), ("kJapaneseKun", kun)):
        for reading in source.get(key, "").split():
            kana = romaji_to_hiragana(reading)
            if kana and kana not in target:
                target.append(kana)
    return on, kun


def read_radicals(path):
    radicals = []
    with open(path, encoding="utf-8") as lines:
        for line in lines:
            if line.startswith("#") or not line.strip():
                continue
            number, strokes, character, variants, names = line.rstrip("\n").split("\t")
            radicals.append((int(number), int(strokes), character, variants, names))
    return radicals


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    unihan, radicals_path, version, output = sys.argv[1:]
    properties = read_unihan(unihan)
    rows = []
    for code, entry in properties.items():
        if "kJis0" not in entry and "kJIS0213" not in entry:
            continue
        radical, residual, total = classify(entry)
        on, kun = readings(entry, properties)
        rows.append((radical, residual, total, code, on, kun))
    rows.sort(key=lambda row: row[:4])
    characters = {chr(row[3]) for row in rows}

    radicals = read_radicals(radicals_path)
    if [radical[0] for radical in radicals] != list(range(1, RADICAL_COUNT + 1)):
        sys.exit("radicals.txt の番号が 1 から 214 まで順に並んでいません")
    if any(first[1] > second[1] for first, second in zip(radicals, radicals[1:])):
        sys.exit("radicals.txt の画数が番号の順に増えていません")
    for number, _, character, variants, names in radicals:
        for shape in [character] + [variant for variant in variants.split("|") if variant]:
            if shape not in characters:
                sys.exit(f"radicals.txt の部首 {number} の字 {shape} が JIS X 0208・JIS X 0213 の漢字にありません")
        if not re.fullmatch(r"[ぁ-ゖー]+(\|[ぁ-ゖー]+)*", names):
            sys.exit(f"radicals.txt の部首 {number} の名前の読みがひらがなでありません")
    used = {row[0] for row in rows}
    if not used <= set(range(1, RADICAL_COUNT + 1)):
        sys.exit("部首の番号が 1 から 214 に収まらない漢字があります")

    with open(output, "w", encoding="utf-8", newline="\n") as out:
        out.write("# 漢字のパレットのデータ．tools/palette/update-kanji.sh が作る．手で書き換えない\n")
        out.write(f"# 素材: Unicode {version} の Unihan(kRSUnicode・kRSAdobe_Japan1_6・kTotalStrokes・kJapanese・kJapaneseOn・kJapaneseKun・"
                  "kJis0・kJIS0213・kCompatibilityVariant)と tools/palette/radicals.txt\n")
        out.write("# radical\t番号\t画数\t字\t別の形\t名前の読み\n")
        out.write("# 字\t部首の番号\t部首を除いた画数\t総画数\t音読み\t訓読み\n")
        for number, strokes, character, variants, names in radicals:
            out.write(f"radical\t{number}\t{strokes}\t{character}\t{variants}\t{names}\n")
        for radical, residual, total, code, on, kun in rows:
            out.write(f"{chr(code)}\t{radical}\t{residual}\t{total}\t{'|'.join(on)}\t{'|'.join(kun)}\n")


if __name__ == "__main__":
    main()
