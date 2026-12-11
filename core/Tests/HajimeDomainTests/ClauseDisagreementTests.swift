import HajimeDomain
import Testing

@Suite("文節ごとに変換の結果を比べる")
struct ClauseDisagreementTests {
    private typealias Clause = ClauseDisagreement.Clause
    private typealias Mark = ClauseDisagreement.Mark
    private typealias Alternative = ClauseDisagreement.Alternative

    private let reading = "いとうさんはいどうします"
    private let clauses = [Clause(start: 0, count: 6, text: "伊藤さんは"), Clause(start: 6, count: 6, text: "移動します")]

    private func words(_ pairs: [(String, Int)]) -> [Candidate.Word] {
        pairs.map { Candidate.Word(text: $0.0, readingCount: $0.1) }
    }

    private func thresholds(scoreMargin: Double = 3, tagLimit: Int = 2, alternativeLimit: Int = 2, ratioLimit: Double = 0.5)
        -> ClauseDisagreement.Thresholds {
        ClauseDisagreement.Thresholds(scoreMargin: scoreMargin, tagLimit: tagLimit, alternativeLimit: alternativeLimit, ratioLimit: ratioLimit)
    }

    private func mark(_ index: Int, _ text: String, _ alternatives: [(String, Double?)]) -> Mark {
        Mark(clauseIndex: index, clause: Clause(start: index * 2, count: 2, text: text),
             alternatives: alternatives.map { Alternative(text: $0.0, readers: [.classic], scoreGap: $0.1) }, differingRange: 0..<text.count)
    }

    @Test("別の字を出した文節だけが割れになり，違う部分の範囲が入る")
    func marksDifferingClause() {
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)]))
        let result = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading)
        #expect(result.marks.count == 1)
        #expect(result.marks.first?.clauseIndex == 0)
        #expect(result.marks.first?.alternatives == [Alternative(text: "伊東さんは", readers: [.classic])])
        #expect(result.marks.first?.differingRange == 1..<2)
        #expect(result.dropped == ClauseDisagreement.Dropped())
    }

    @Test("表記の違いだけの文節は割れにならない")
    func notationOnly() {
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("いとう", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)]))
        #expect(ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading).marks.isEmpty)
    }

    @Test("語が文節の境目をまたぐ票は，その文節で棄権し，落とした数に入る")
    func misaligned() {
        // 「は」と「移動」が 1 語になっていて，境目で切れない
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("伊藤", 3), ("さん", 2), ("歯異動", 4), ("します", 3)]))
        let result = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading)
        #expect(result.marks.isEmpty)
        #expect(result.dropped.misaligned == 1)
    }

    @Test("境目をまたいでも，つなぐと同じ表記なら落とした数に入れない")
    func misalignedButSame() {
        let reading = "ほんをよんだ"
        let clauses = [Clause(start: 0, count: 2, text: "本"), Clause(start: 2, count: 4, text: "を読んだ")]
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("本を読", 4), ("んだ", 2)]))
        let result = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading)
        #expect(result.marks.isEmpty)
        #expect(result.dropped.misaligned == 0)
    }

    @Test("語の並びが読み全体を覆わない票は使わない")
    func uncovered() {
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3)]))
        let result = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading)
        #expect(result.marks.isEmpty)
        #expect(result.dropped.uncovered == 1)
    }

    @Test("英数字を含む文節は割れにならない")
    func alphanumeric() {
        let reading = "ばん3をだす"
        let clauses = [Clause(start: 0, count: 4, text: "版3を"), Clause(start: 4, count: 2, text: "出す")]
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("番", 2), ("3", 1), ("を", 1), ("出す", 2)]))
        let result = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading)
        #expect(result.marks.isEmpty)
        #expect(result.dropped.alphanumeric == 1)
    }

    @Test("比べない文節は割れにならない")
    func excluded() {
        let vote = ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)]))
        #expect(ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading, excluded: [0]).marks.isEmpty)
    }

    @Test("点数の差がしきい値を超える候補と，採点していない候補は落ちる")
    func gatedByScore() {
        let marks = [mark(0, "移動", [("異動", 2.5), ("胃動", 4)]), mark(1, "会う", [("合う", nil)]), mark(2, "伊藤", [("伊東", 3.5)])]
        let result = ClauseDisagreement.gated(marks, clauseCount: 8, thresholds: thresholds())
        #expect(result.map(\.clauseIndex) == [0])
        #expect(result.first?.alternatives.map(\.text) == ["異動"])
    }

    @Test("割れが文節の半分を超えると 1 つも見せない")
    func gatedByRatio() {
        let marks = [mark(0, "移動", [("異動", 1)]), mark(1, "会う", [("合う", 1)])]
        #expect(ClauseDisagreement.gated(marks, clauseCount: 3, thresholds: thresholds()).isEmpty)
        #expect(ClauseDisagreement.gated(marks, clauseCount: 4, thresholds: thresholds()).count == 2)
    }

    @Test("上限を超えた割れは点数の差が大きいものから落ち，文の頭からの順で返る")
    func gatedByLimit() {
        let marks = [mark(0, "移動", [("異動", 2)]), mark(1, "会う", [("合う", 2.9)]), mark(2, "伊藤", [("伊東", 1)])]
        let result = ClauseDisagreement.gated(marks, clauseCount: 8, thresholds: thresholds())
        #expect(result.map(\.clauseIndex) == [0, 2])
    }

    @Test("中身をログに出さない")
    func redacted() {
        let mark = mark(0, "移動", [("異動", 2)])
        #expect(!"\(mark)".contains("移動"))
        #expect(!"\(mark.clause)".contains("移動"))
        #expect(!"\(mark.alternatives[0])".contains("異動"))
        #expect(!String(reflecting: ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3)]))).contains("伊東"))
    }
}
