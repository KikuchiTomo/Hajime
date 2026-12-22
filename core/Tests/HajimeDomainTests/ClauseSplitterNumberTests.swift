import HajimeDomain
import Testing

@Suite("数と単位の文節の区切り")
struct ClauseSplitterNumberTests {
    /// 「|」で区切った語の並び．漢字とカタカナで始まる語は名詞，ひらがなで始まる語は助詞とみなす
    private static func words(_ text: String) -> [Candidate.Word] {
        text.split(separator: "|").map { part in
            let isKana = part.unicodeScalars.first.map { (0x3041...0x3096).contains($0.value) } ?? false
            return Candidate.Word(text: String(part), readingCount: part.count, startsWithParticle: isKana, startsWithNoun: !isKana)
        }
    }

    @Test("数の中の記号と，数に付く単位・通貨の記号では切らない", arguments: [
        "3|.|14", "1|,|234|,|567", "2026|/|12|/|23", "12|:|30", "090|-|1234|-|5678", "192|.|168|.|0|.|1", "0|.|5|.|0|-|rc1", "A|-1", "3|-|4",
        "50|％", "＄|100", "25|.|4|cm", "10|インチ", "5|マイル", "10|坪", "3|万円", "id|＿|ff", "#|ff|8800", "＃|今日|の",
    ])
    func keepsNumberTogether(words: String) {
        #expect(ClauseSplitter.clauses(of: Self.words(words)).count == 1)
    }

    @Test("数字で打った語が漢数字になっていても，打った数字として見る(090-1234)")
    func readsTypedDigits() {
        let words = [Candidate.Word(text: "九十", readingCount: 3, startsWithNoun: true)] + Self.words("-|1234")
        #expect(ClauseSplitter.clauses(of: words, reading: "090-1234").map(\.text) == ["090-1234"])
        #expect(TypedDigits.restored(word: "九十七", reading: "97") == "97")
        #expect(TypedDigits.restored(word: "九十七", reading: "きゅうじゅうなな") == nil)
    }

    /// 「書き方=読み」を空白で並べたもの
    private static func isConsistent(_ words: String) -> Bool {
        TypedDigits.writesConsistently(words.split(separator: " ").map { word in
            let parts = word.split(separator: "=").map(String.init)
            return (text: parts[0], reading: parts[1])
        })
    }

    @Test("1 つの数の途中で書き方が変わる語の並びを見分ける", arguments: ["100=100 -=- 000=000 一=1", "#ff=#ff 八=8 800=800", "二=2 1=1", "1=1 ０=0", "三=3 .=. 14=14", "〇=0 xff=xff", "#=# 三千三百六十六=3366 cc=cc", "utf=utf 八=8", "十=10 km=km"])
    func mixedDigits(words: String) {
        #expect(!Self.isConsistent(words))
    }

    @Test("数の全体を同じ書き方にした語の並びと，別々の数はそのまま", arguments: ["100=100 -=- 0001=0001", "二=2 〇=0 二=2 六=6", "㉑=21", "3=3 日=にち 二=2 時=じ", "今日=きょう", "十=10 キロ=きろ", "三=3 万円=まんえん", "0=0 XFF=xff", "Ａ=a ４=4", "3=3 D=d"])
    func consistentDigits(words: String) {
        #expect(Self.isConsistent(words))
    }

    @Test("数の途中で切れる読みか")
    func continuesDigits() {
        #expect(TypedDigits.continues("100", into: "-0001") && TypedDigits.continues("1", into: "2"))
        #expect(TypedDigits.continues("0", into: "xff") && !TypedDigits.continues("10", into: "いんち") && !TypedDigits.continues("3", into: "-は"))
    }

    @Test("数のあとでも，助詞からあとの語・英単語どうしの「/」・識別子でない記号では，今までどおり切る", arguments: [
        ("3|.|14|を|計算", ["3.14を", "計算"]), ("10|インチ|の|画面", ["10インチの", "画面"]), ("2026|年|12|月", ["2026年", "12月"]), ("2| |種類", ["2", " ", "種類"]),
    ])
    func splitsAfterNumber(words: String, clauses: [String]) {
        #expect(ClauseSplitter.clauses(of: Self.words(words)).map(\.text) == clauses)
    }
}
