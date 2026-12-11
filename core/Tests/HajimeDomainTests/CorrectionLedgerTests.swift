import HajimeDomain
import Testing

@Suite("直した変換の記録(R-33)")
struct CorrectionLedgerTests {
    private func correction(_ reading: String = "こうえん", rejected: String = "公園", chosen: String = "講演",
                            previous: CorrectionRecord.Previous = .clause("明日の")) -> CorrectionRecord {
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

    @Test("読み，退けた表記，選んだ表記，前の文節のどれかが違えば別の行")
    func separatesDifferentKeys() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 1)
        ledger.record(correction(previous: .sentenceStart), day: 1)
        ledger.record(correction(previous: .clause("今日の")), day: 1)
        ledger.record(correction(chosen: "後援"), day: 1)
        ledger.record(correction(rejected: "後援"), day: 1)
        ledger.record(correction("こうえんで", rejected: "公園で", chosen: "講演で"), day: 1)
        #expect(ledger.records.count == 6)
        #expect(ledger.records(reading: "こうえん", rejected: "公園").count == 4)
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

    @Test("前の文節は末尾の 8 字だけを残す")
    func trimsPreviousClause() {
        var ledger = CorrectionLedger()
        ledger.record(correction(previous: .clause("あいうえおかきくけこ")), day: 1)
        #expect(ledger.records[0].previous == .clause("うえおかきくけこ"))
        #expect(DefaultSettings.correctionPreviousClauseLength == 8)
        // 空の前の文節は文頭として扱う
        ledger.record(correction("きかい", rejected: "機会", chosen: "機械", previous: .clause("")), day: 1)
        #expect(ledger.records[1].previous == .sentenceStart)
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
        ledger.record(correction(previous: .sentenceStart), day: 1)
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
        ledger.record(CorrectionRecord(source: .afterUndo, reading: "たぶ", rejected: "タブ", chosen: "a\tb\\n\nc\r", previous: .sentenceStart, margin: -3.25), day: 12)
        ledger.record(CorrectionRecord(source: .rereading, reading: "すたーと", rejected: "スタート", chosen: "start", previous: .clause("start"),
                                       revertedCount: 2, stage: CorrectionRecord.wordStage), day: 13)
        let text = ledger.encoded()
        #expect(text.split(separator: "\n").count == 4)
        #expect(CorrectionLedger(decoding: text) == ledger)
    }

    @Test("壊れた行は捨てて，残りを読む")
    func skipsBrokenLines() {
        var ledger = CorrectionLedger()
        ledger.record(correction(), day: 10)
        let good = ledger.encoded().split(separator: "\n").map(String.init)
        let long = String(repeating: "あ", count: DefaultSettings.maximumCorrectionTextLength + 1)
        let broken = [
            "correction\treselected\tこうえん",
            "correction\tunknown\tきかい\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機械\tstart\t\t0\t0\t1\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機械\tstart\t\t1\t0\t5\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t3",
            "correction\treselected\tきかい\t機会\t機械\tstart\t\t1\t0\t1\t1\tnan\t1",
            "correction\treselected\tきかい\t機会\t機械\tstart\t前\t1\t0\t1\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機械\tclause\tあいうえおかきくけ\t1\t0\t1\t1\t\t1",
            "correction\treselected\t\(long)\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機\u{1}械\tstart\t\t1\t0\t1\t1\t\t1",
            "correction\treselected\tきかい\t機会\t機\\x械\tstart\t\t1\t0\t1\t1\t\t1",
            "proposal\tokurigana",
            good[1],
        ]
        let text = ([good[0]] + broken + [good[1], "correction\treselected\tきかい\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t1"]).joined(separator: "\r\n")
        let decoded = CorrectionLedger(decoding: text)
        #expect(decoded.records.map(\.chosen) == ["講演", "機械"])
    }

    @Test("形式のバージョンが違うファイルと空のファイルは，空の記録として読む")
    func unknownVersion() {
        #expect(CorrectionLedger(decoding: "").isEmpty)
        #expect(CorrectionLedger(decoding: "hajime-corrections\t2\ncorrection\treselected\tきかい\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t1\n").isEmpty)
    }

    @Test("上限を超える行は読まない")
    func decodingLimit() {
        let lines = (0...DefaultSettings.maximumCorrectionRecords).map { "correction\treselected\tよみ\($0)\t機会\t機械\tstart\t\t1\t0\t1\t1\t\t1" }
        let decoded = CorrectionLedger(decoding: (["hajime-corrections\t1"] + lines).joined(separator: "\n"))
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
