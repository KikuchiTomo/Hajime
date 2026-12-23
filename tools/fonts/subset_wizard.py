"""初期設定ウィザードの書体(LINE Seed JP．OFL 1.1)を，使う字だけに絞る．

使い方: python3 tools/fonts/subset_wizard.py <LINESeedJP-*.ttf のフォルダ>
字は，design/onboarding/pages.json の文と，下の SHOWN(動きの中で見せる文)から集める．文を変えたら作り直す
(書体に無い字があれば，apps/windows の show::glyph と core の StageTheatreTests のテストが落ちる)．fonttools が要る．
"""

import json
import pathlib
import sys

from fontTools import subset

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "design/onboarding/fonts"
# 動きの中で見せる文と，どの文でも使う英数字・記号・かな
SHOWN = "いろはにほへとちりぬるをわかよたれそつねならむうゐのおくやまけふこえてあさきゆめみしゑひもせすはじめる始める完了朝は雨昼は晴れ夜は星ようこそ÷×WASD"
RANGES = [(0x20, 0x7E), (0x3041, 0x3096), (0x30A1, 0x30FC), (0x3001, 0x3002), (0x300C, 0x300F)]


def texts(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for key, item in value.items():
            yield key
            yield from texts(item)
    elif isinstance(value, list):
        for item in value:
            yield from texts(item)


def main() -> None:
    source = pathlib.Path(sys.argv[1])
    characters = set(SHOWN)
    for start, end in RANGES:
        characters.update(chr(code) for code in range(start, end + 1))
    for text in texts(json.loads((ROOT / "design/onboarding/pages.json").read_text(encoding="utf-8"))):
        characters.update(text)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for weight in ("Bold", "ExtraBold"):
        options = subset.Options()
        options.hinting = False
        options.layout_features = []
        options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
        options.notdef_outline = True
        font = subset.load_font(str(source / f"LINESeedJP-{weight}.ttf"), options)
        maker = subset.Subsetter(options)
        maker.populate(unicodes=[ord(character) for character in characters])
        maker.subset(font)
        path = OUTPUT / f"LINESeedJP-{weight}.subset.ttf"
        subset.save_font(font, str(path), options)
        have = set(font.getBestCmap())
        missing = sorted(character for character in characters if ord(character) not in have and character.isprintable())
        print(path.name, path.stat().st_size, "字", len(have), "無い字", "".join(missing))
    (OUTPUT / "OFL.txt").write_text((source / "OFL.txt").read_text(encoding="utf-8"), encoding="utf-8")


if __name__ == "__main__":
    main()
