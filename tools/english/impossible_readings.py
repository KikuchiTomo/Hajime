"""ローマ字として読んだ読みが，日本語の書き方としてありえない英単語(file → ふぃぇ，hello → へっぉ)を，data/english/word-counts.txt の「=impossible」の行に書く(R-02)．

使い方: impossible_readings.py <word-counts.txt> <辞書の TSV>

- 辞書の TSV は，かな漢字変換の辞書を書き出したもの(読み・表記・左の品詞の ID・右の品詞の ID・意味の ID・値)
- 読みを拍(かな 1 字と，付く小さいかな)に分け，となり合う 2 拍か先頭の拍が，辞書のよく使う語の読みに 1 度も出てこないものを，ありえない読みとする．
  よく使う語は，値が MINIMUM_VALUE 以上の語．その語の読みと，打っている途中(どこで切っても)は，ありえない読みにならない
- 読みの終わりは見ない．打っている途中で手を止めた読みも，日本語の語の途中でありうるため
- 書き出すのは英単語だけで，辞書の読みは含まない．count_words.py と japanese_spellings.py のあとに動かす
"""

import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import count_words  # noqa: E402
import japanese_spellings  # noqa: E402

# よく使う語とみなす値の下限．値は，語が出る確率の自然対数
MINIMUM_VALUE = -12.5
WORD_LENGTHS = range(3, 25)
WORDS_PER_LINE = 200
KANA = re.compile("[ぁ-ゔー]+")
SMALL = "ぁぃぅぇぉゃゅょゎ"


def pairs(reading: str) -> set:
    """となり合う 2 拍．先頭の拍は，前に何も無い印(^)との組にする"""
    morae = ["^"]
    for kana in reading:
        if kana in SMALL and len(morae) > 1 and morae[-1][-1] not in SMALL + "ん":
            morae[-1] += kana
        else:
            morae.append(kana)
    return set(zip(morae, morae[1:]))


def main() -> None:
    output, dictionary = pathlib.Path(sys.argv[1]), sys.argv[2]
    possible = set()
    for kana, _, _, value in japanese_spellings.dictionary_rows(dictionary):
        if value >= MINIMUM_VALUE and KANA.fullmatch(kana):
            possible |= pairs(kana)
    table = japanese_spellings.romaji_table()
    prefixes = {key[:length] for key in table for length in range(1, len(key))}
    words = []
    for word in sorted(count_words.listed_words()):
        reading = japanese_spellings.reading(word, table, prefixes) if len(word) in WORD_LENGTHS else None
        if reading and not pairs(reading) <= possible:
            words.append(word)
    lines = [line for line in output.read_text(encoding="ascii").splitlines() if not line.startswith("=impossible\t")]
    position = next(index for index, line in enumerate(lines) if line[0] not in "#=")
    marks = ["=impossible\t" + " ".join(words[start:start + WORDS_PER_LINE]) for start in range(0, len(words), WORDS_PER_LINE)]
    output.write_text("\n".join(lines[:position] + marks + lines[position:]) + "\n", encoding="ascii", newline="\n")
    print("ありえない読みの英単語", len(words), "ありうる拍の組", len(possible))


if __name__ == "__main__":
    main()
