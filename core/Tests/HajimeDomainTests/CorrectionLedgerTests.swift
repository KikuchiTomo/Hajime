import Foundation
import HajimeDomain
import Testing

@Suite("直した変換の記録(R-33)")
struct CorrectionLedgerTests {
    private func correction(_ reading: String = "こうえん", rejected: String = "公園", chosen: String = "講演",
                            previous: CorrectionNeighbor = .word("明日の")) -> CorrectionRecord {
        CorrectionRecord(source: .reselected, reading: reading, rejected: rejected, chosen: chosen, previous: previous)
    }

    @Test("同じ鍵の直しは 1 行にまとまり，回数と最後の日が進む")
    func mergesSameKey() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 10)
        ledger.record(correction(), day: 12)
        #expect(ledger.records.count == 1)
        #expect(ledger.records[0].chosenCount == 2)
        #expect(ledger.records[0].firstDay == 10)
        #expect(ledger.records[0].lastDay == 12)
    }

    @Test("読み，退けた表記，選んだ表記，続くかな，前後の語のどれかが違えば別の行")
    func separatesDifferentKeys() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 1)
        ledger.record(correction(previous: .edge), day: 1)
        ledger.record(correction(previous: .word("今日の")), day: 1)
        ledger.record(correction(chosen: "後援"), day: 1)
        ledger.record(correction(rejected: "後援"), day: 1)
        var other = correction()
        other.ending = "で"
        ledger.record(other, day: 1)
        other.next = .word("で話")
        ledger.record(other, day: 1)
        #expect(ledger.records.count == 7)
    }

    @Test("undo で，足した行は消え，回数を足した行は前の回数に戻る")
    func undo() throws {
        var ledger = CorrectionLedger()
        let firstChange = ledger.record(correction(), day: 10)
        let first = try #require(firstChange)
        let before = ledger
        let secondChange = ledger.record(correction(), day: 12)
        let second = try #require(secondChange)
        ledger.undo(second)
        #expect(ledger == before)
        ledger.undo(first)
        #expect(ledger.isEmpty)
        // 戻したあとの undo は何もしない
        ledger.undo(first)
        #expect(ledger.isEmpty)
    }

    @Test("行を変えたり消したりした分も undo で戻る")
    func undoChange() throws {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 10)
        let before = ledger
        var marked = ledger.records[0]
        marked.keptCount = 1
        let markChange = ledger.change(before.records[0], to: marked)
        let mark = try #require(markChange)
        #expect(ledger.records[0].keptCount == 1)
        ledger.undo(mark)
        #expect(ledger == before)
        let removalChange = ledger.change(before.records[0], to: nil)
        let removal = try #require(removalChange)
        #expect(ledger.isEmpty)
        ledger.undo(removal)
        #expect(ledger == before)
        // 無い行は変えられない
        let missing = ledger.change(marked, to: nil)
        #expect(missing == nil)
    }

    @Test("長すぎる読みや表記，同じ表記への直し，制御文字を含む直しは記録しない")
    func rejectsUnstorable() {
        var ledger = CorrectionLedger()
        let long = String(repeating: "あ", count: DefaultSettings.maximumCorrectionTextLength + 1)
        let unstorable = [
            correction(long), correction(chosen: long), correction(rejected: "講演", chosen: "講演"), correction(chosen: "講\u{0}演"), correction(chosen: ""),
        ]
        for item in unstorable {
            let change = ledger.record(item, day: 1)
            #expect(change == nil)
        }
        let negativeDay = ledger.record(correction(), day: -1)
        #expect(negativeDay == nil)
        #expect(ledger.isEmpty)
    }

    @Test("上限を超えたら，最後の日が古く回数の少ない行から捨てる．undo で捨てた行も戻る")
    func evictsOldAndRare() throws {
        var ledger = CorrectionLedger()
        let limit = DefaultSettings.maximumCorrectionRecords
        #expect(limit == 1000)
        // 0 番は古いがよく選ぶ行，1 番は古く 1 回だけの行，残りは新しい行
        ledger.record(correction("よみ0"), day: 1)
        ledger.record(correction("よみ0"), day: 1)
        ledger.record(correction("よみ1"), day: 1)
        for index in 2..<limit { ledger.record(correction("よみ\(index)"), day: 5) }
        #expect(ledger.records.count == limit)
        let full = ledger
        let changeChange = ledger.record(correction("あたらしい"), day: 6)
        let change = try #require(changeChange)
        #expect(ledger.records.count == limit)
        #expect(!ledger.records.contains { $0.reading == "よみ1" })
        #expect(ledger.records.contains { $0.reading == "よみ0" })
        #expect(ledger.records.contains { $0.reading == "あたらしい" })
        ledger.undo(change)
        #expect(ledger.records.count == limit)
        #expect(Set(ledger.records.map(\.reading)) == Set(full.records.map(\.reading)))
    }

    @Test("remove は合う行だけを消し，消した数を返す")
    func remove() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 1)
        ledger.record(correction(previous: .edge), day: 1)
        ledger.record(correction("きかい", rejected: "機会", chosen: "機械"), day: 1)
        let removed = ledger.remove { $0.chosen == "講演" }
        #expect(removed == 2)
        #expect(ledger.records.map(\.chosen) == ["機械"])
    }

    @Test("タブ，改行，バックスラッシュを含む表記も，書いて読んで同じになる")
    func roundTrip() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 10)
        ledger.record(correction(), day: 11)
        ledger.record(CorrectionRecord(source: .afterUndo, reading: "たぶ", rejected: "タブ", chosen: "a\tb\\n\nc\r", previous: .unclear, next: .weak("をお")), day: 12)
        ledger.record(CorrectionRecord(source: .card, reading: "すたーと", rejected: "スタート", chosen: "start", ending: "す", previous: .word("start"),
                                       revertedCount: 2, keptCount: 3), day: 13)
        let text = ledger.encoded()
        #expect(text.split(separator: "\n").count == 4)
        #expect(CorrectionLedger(decoding: text) == ledger)
    }

    @Test("退けた表記を出したもの(探索か AI か)を書いて読める．前の形の行(欄が足りない行)も読める")
    func rejectedByRoundTrip() {
        var ledger = CorrectionLedger()
        ledger.record(CorrectionRecord(source: .reselected, reading: "きかい", rejected: "機会", chosen: "機械", rejectedBy: .ai), day: 1)
        ledger.record(CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: "講演", rejectedBy: .search), day: 1)
        ledger.record(CorrectionRecord(source: .reselected, reading: "はし", rejected: "端", chosen: "橋"), day: 1)
        let decoded = CorrectionLedger(decoding: ledger.encoded())
        #expect(decoded == ledger)
        #expect(decoded.records.map(\.rejectedBy) == [.ai, .search, nil])
        // 同じ直しを別のものが出していても鍵は変わらず，分かっている値を残す
        var merged = ledger
        merged.record(CorrectionRecord(source: .reselected, reading: "はし", rejected: "端", chosen: "橋", rejectedBy: .ai), day: 2)
        #expect(merged.records.count == 3)
        #expect(merged.records.last?.rejectedBy == .ai)
        // 名前の欄までの行(16 欄)と，その前の行(15 欄)
        let withName = Self.good + "\t"
        #expect(CorrectionLedger(decoding: [Self.header, withName].joined(separator: "\n")).records.first?.rejectedBy == nil)
        #expect(CorrectionLedger(decoding: [Self.header, Self.good].joined(separator: "\n")).records.count == 1)
    }

    private static let header = "hajime-corrections\t2"
    private static let good = "correction\treselected\tきかい\t機会\t機械\tが\tedge\t\tunclear\t\t1\t0\t0\t1\t1"

    @Test("壊れた行は捨てて，残りを読む")
    func skipsBrokenLines() {
        let long = String(repeating: "あ", count: DefaultSettings.maximumCorrectionTextLength + 1)
        let broken = [
            "correction\treselected\tこうえん",
            Self.good.replacingOccurrences(of: "reselected", with: "unknown"),
            Self.good.replacingOccurrences(of: "\t1\t0\t0\t1\t1", with: "\t0\t0\t0\t1\t1"),
            Self.good.replacingOccurrences(of: "\t1\t0\t0\t1\t1", with: "\t1\t0\t0\t5\t1"),
            Self.good.replacingOccurrences(of: "\t1\t0\t0\t1\t1", with: "\t1\t0\t-1\t1\t1"),
            Self.good.replacingOccurrences(of: "edge\t", with: "edge\t前"),
            Self.good.replacingOccurrences(of: "edge\t", with: "word\t"),
            Self.good.replacingOccurrences(of: "edge\t", with: "word\tあいうえおかきくけ"),
            Self.good.replacingOccurrences(of: "\tが\t", with: "\tがは\t"),
            Self.good.replacingOccurrences(of: "きかい", with: long),
            Self.good.replacingOccurrences(of: "機械", with: "機\u{1}械"),
            Self.good.replacingOccurrences(of: "機械", with: "機\\x械"),
            "proposal\tokurigana",
            Self.good,
        ]
        let other = Self.good.replacingOccurrences(of: "機械", with: "奇怪")
        let decoded = CorrectionLedger(decoding: ([Self.header] + broken + [Self.good, other]).joined(separator: "\r\n"))
        #expect(decoded.records.map(\.chosen) == ["機械", "奇怪"])
    }

    @Test("形式のバージョンが違うファイルと空のファイルは，空の記録として読む")
    func unknownVersion() {
        #expect(CorrectionLedger(decoding: "").isEmpty)
        #expect(CorrectionLedger(decoding: "hajime-corrections\t3\n\(Self.good)\n").isEmpty)
    }

    @Test("文節を単位にした古い形の記録は，直した語の記録に直して読む．同じ語になる行は回数をまとめ，書くと今の形になる")
    func migratesClauseRecords() {
        func line(_ reading: String, _ rejected: String, _ chosen: String, _ previous: String, count: Int = 1, days: String = "10\t12") -> String {
            "correction\treselected\t\(reading)\t\(rejected)\t\(chosen)\t\(previous)\t\(count)\t0\t\(days)\t\t1"
        }
        let text = ["hajime-corrections\t1", line("あいに", "会いに", "合いに", "clause\t答えが", count: 2), line("はしを", "端を", "橋を", "start\t"),
                    line("はしを", "端を", "橋を", "clause\tそれは"), line("はしを", "端を", "橋を", "clause\tこれは", count: 3, days: "5\t20"),
                    line("はしをわたる", "端をわたる", "橋をわたる", "clause\tこれは", days: "3\t8"),
                    line("できる", "出来る", "できる", "clause\t私は"), "correction\treselected\tこわれた行"].joined(separator: "\n")
        let ledger = CorrectionLedger(decoding: text)
        #expect(ledger.records.map(\.reading) == ["あ", "はし", "はし", "はし", "でき"])
        #expect(ledger.records.map(\.rejected) == ["会", "端", "端", "端", "出来"])
        #expect(ledger.records.map(\.chosen) == ["合", "橋", "橋", "橋", "でき"])
        #expect(ledger.records.map(\.ending) == ["い", "を", "を", "を", "る"])
        #expect(ledger.records.map(\.previous) == [.word("答えが"), .edge, .weak("それは"), .weak("これは"), .weak("私は")])
        #expect(ledger.records.allSatisfy { $0.next == .unclear })
        #expect(ledger.records.map(\.chosenCount) == [2, 1, 1, 4, 1])
        #expect(ledger.records[3].firstDay == 3)
        #expect(ledger.records[3].lastDay == 20)
        #expect(ledger.encoded().hasPrefix(Self.header))
        #expect(CorrectionLedger(decoding: ledger.encoded()) == ledger)
    }

    @Test("上限を超える行は読まない")
    func decodingLimit() {
        let lines = (0...DefaultSettings.maximumCorrectionRecords).map { Self.good.replacingOccurrences(of: "きかい", with: "よみ\($0)") }
        let decoded = CorrectionLedger(decoding: ([Self.header] + lines).joined(separator: "\n"))
        #expect(decoded.records.count == DefaultSettings.maximumCorrectionRecords)
    }

    @Test("日の番号は 1970 年 1 月 1 日からの日数", arguments: [
        (1970, 1, 1, 0), (1969, 12, 31, -1), (2000, 2, 29, 11016), (2000, 3, 1, 11017), (2026, 10, 26, 20752), (2026, 12, 11, 20798),
    ])
    func dayNumber(year: Int, month: Int, day: Int, expected: Int) {
        #expect(CalendarDate(year: year, month: month, day: day, weekday: 1).dayNumber == expected)
    }

    @Test("説明の文字列に読みや表記を出さない")
    func redactedDescription() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 1)
        for text in ["\(ledger)", String(reflecting: ledger), "\(ledger.records[0])", String(reflecting: ledger.records[0])] {
            #expect(!text.contains("こうえん"))
            #expect(!text.contains("公園"))
            #expect(!text.contains("講演"))
            #expect(!text.contains("明日"))
        }
        #expect("\(ledger)" == "CorrectionLedger(records: 1)")
    }
}
