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

    @Test("1 つの数の途中で，書き方を変えない", arguments: [
        ([("100", "100"), ("-", "-"), ("000", "000"), ("一", "1")], false), ([("#ff", "#ff"), ("八", "8"), ("800", "800")], false),
        ([("二", "2"), ("1", "1")], false), ([("1", "1"), ("０", "0")], false), ([("三", "3"), (".", "."), ("14", "14")], false),
        ([("100", "100"), ("-", "-"), ("0001", "0001")], true), ([("二", "2"), ("〇", "0"), ("二", "2"), ("六", "6")], true),
        ([("㉑", "21")], true), ([("3", "3"), ("日", "にち"), ("二", "2"), ("時", "じ")], true), ([("今日", "きょう")], true),
    ])
    func consistentDigits(words: [(String, String)], expected: Bool) {
        #expect(TypedDigits.writesConsistently(words.map { (text: $0.0, reading: $0.1) }) == expected)
    }

    @Test("数の途中で切れる読みか")
    func continuesDigits() {
        #expect(TypedDigits.continues("100", into: "-0001") && TypedDigits.continues("1", into: "2"))
        #expect(!TypedDigits.continues("10", into: "いんち") && !TypedDigits.continues("3", into: "-は"))
    }

    @Test("数のあとでも，助詞からあとの語・英単語どうしの「/」・識別子でない記号では，今までどおり切る", arguments: [
        ("3|.|14|を|計算", ["3.14を", "計算"]), ("10|インチ|の|画面", ["10インチの", "画面"]), ("2026|年|12|月", ["2026年", "12月"]),
    ])
    func splitsAfterNumber(words: String, clauses: [String]) {
        #expect(ClauseSplitter.clauses(of: Self.words(words)).map(\.text) == clauses)
    }
}
