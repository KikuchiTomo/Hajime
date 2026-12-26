"""自作のエンジンの辞書(HJCD0002・HJCD0003)に品詞の表を入れる．表は辞書の品詞の番号の意味(PartOfSpeechTable の文字の形)．

使い方: add_pos_table.py <辞書.hjcd> <品詞の表.txt> <出力.hjcd>
表はファイルの終わり(4 バイトの境から)に置き，見出しの予備の 1・2 番目(UInt32 の 10・11 番目．8 + 9×4 = 44 バイト目と 48 バイト目)に場所と長さを書く．
すでに表があれば，その表を除いてから入れ直す．
"""
import struct, sys, shutil


def main():
    source, table_path, destination = sys.argv[1:4]
    table = open(table_path, "rb").read()
    table.decode("utf-8")
    with open(source, "rb") as f:
        magic = f.read(8)
        assert magic in (b"HJCD0002", b"HJCD0003"), magic
        header = list(struct.unpack("<12I", f.read(48)))
    start, length = header[9], header[10]
    shutil.copyfile(source, destination)
    with open(destination, "r+b") as f:
        if length:
            f.truncate(start)
        f.seek(0, 2)
        end = f.tell()
        pad = (-end) % 4
        f.write(b"\0" * pad)
        start = end + pad
        f.write(table)
        header[9], header[10] = start, len(table)
        f.seek(8)
        f.write(struct.pack("<12I", *header))
    print(f"品詞の表を入れました: 場所 {start}，{len(table)} バイト")


if __name__ == "__main__":
    main()
