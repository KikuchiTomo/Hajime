"""normalize.py が町域を整える決まりを確かめる(make check)"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("normalize.py")


def normalize(areas, offices=()):
    """町域(郵便番号・都道府県・市区町村・町域)と事業所の行から表を作り，郵便番号ごとの住所を返す"""
    with tempfile.TemporaryDirectory() as directory:
        folder = Path(directory)
        area_rows = [f"0,0,{code},,,,{prefecture},{city},{town}" for code, prefecture, city, town in areas]
        (folder / "areas.csv").write_text("".join(row + "\n" for row in area_rows), encoding="utf-8")
        (folder / "offices.csv").write_text("".join(f"0,,{','.join(row)}\n" for row in offices), encoding="cp932")
        output = folder / "out.tsv"
        subprocess.run(
            [sys.executable, "-I", str(SCRIPT), str(folder / "areas.csv"), str(folder / "offices.csv"), str(output)],
            check=True,
        )
        lines = [line for line in output.read_text(encoding="utf-8").splitlines() if not line.startswith("#")]
    return {code: texts for code, *texts in (line.split("\t") for line in lines)}


class NormalizeTests(unittest.TestCase):
    def test_町域ではない書き方は市区町村までにする(self):
        rows = normalize([
            ("0600000", "北海道", "札幌市中央区", "以下に掲載がない場合"),
            ("3000000", "茨城県", "猿島郡境町", "境町の次に番地がくる場合"),
            ("4090142", "山梨県", "北都留郡小菅村", "小菅村の次に１〜６６３番地がくる場合"),
            ("4090211", "山梨県", "北都留郡小菅村", "小菅村の次に６６４番地以降がくる場合"),
            ("1000301", "東京都", "利島村", "利島村一円"),
        ])
        self.assertEqual(rows["0600000"], ["北海道札幌市中央区"])
        self.assertEqual(rows["3000000"], ["茨城県猿島郡境町"])
        self.assertEqual(rows["4090142"], ["山梨県北都留郡小菅村"])
        self.assertEqual(rows["4090211"], ["山梨県北都留郡小菅村"])
        self.assertEqual(rows["1000301"], ["東京都利島村"])

    def test_一円という地名は残す(self):
        rows = normalize([("5220317", "滋賀県", "犬上郡多賀町", "一円")])
        self.assertEqual(rows["5220317"], ["滋賀県犬上郡多賀町一円"])

    def test_括弧の中は除く(self):
        rows = normalize([("0600042", "北海道", "札幌市中央区", "大通西（１〜１９丁目）")])
        self.assertEqual(rows["0600042"], ["北海道札幌市中央区大通西"])

    def test_事業所は住所と名前を並べる(self):
        rows = normalize([], [("例の会社", "東京都", "千代田区", "丸の内", "１丁目１－１", "1008111")])
        address = "東京都千代田区丸の内１丁目１－１"
        self.assertEqual(rows["1008111"], [address, address + "　例の会社", "例の会社"])


if __name__ == "__main__":
    unittest.main()
