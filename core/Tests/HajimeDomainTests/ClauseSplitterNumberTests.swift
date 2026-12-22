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
        "50|％", "＄|100", "25|.|4|cm", "10|インチ", "5|マイル", "10|坪", "3|万円", "id|＿|ff",
    ])
    func keepsNumberTogether(words: String) {
        #expect(ClauseSplitter.clauses(of: Self.words(words)).count == 1)
    }

    @Test("数のあとでも，助詞からあとの語・英単語どうしの「/」・識別子でない記号では，今までどおり切る", arguments: [
        ("3|.|14|を|計算", ["3.14を", "計算"]), ("10|インチ|の|画面", ["10インチの", "画面"]), ("2026|年|12|月", ["2026年", "12月"]),
    ])
    func splitsAfterNumber(words: String, clauses: [String]) {
        #expect(ClauseSplitter.clauses(of: Self.words(words)).map(\.text) == clauses)
    }
}
