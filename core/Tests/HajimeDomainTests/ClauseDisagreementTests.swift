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

    private func thresholds(scoreMargin: Double = 3, fusionMargin: Double = 2, tagLimit: Int = 2, alternativeLimit: Int = 2, ratioLimit: Double = 0.5)
        -> ClauseDisagreement.Thresholds {
        ClauseDisagreement.Thresholds(scoreMargin: scoreMargin, fusionMargin: fusionMargin, tagLimit: tagLimit, alternativeLimit: alternativeLimit,
                                      ratioLimit: ratioLimit)
    }

    /// 変換器と点数を決めた候補 1 つの食い違い
    private func mark(_ index: Int, _ text: String, _ other: String, readers: [RereadingReader], scoreGap: Double? = nil, fusionMargin: Double? = nil) -> Mark {
        Mark(clauseIndex: index, clause: Clause(start: index * 2, count: 2, text: text),
             alternatives: [Alternative(text: other, readers: readers, scoreGap: scoreGap, fusionMargin: fusionMargin)], differingRange: 0..<text.count)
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

    @Test("2 つの変換器が同じ表記を出すと 1 つの候補にまとまり，合議の点数の差を持つ")
    func mergesReaders() {
        let other = ClauseDisagreement.Vote(reader: .otherModel, words: words([("伊藤", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)]), fusionMargin: -1)
        let classic = ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)]))
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: [other, classic], reading: reading).marks
        #expect(marks.map(\.clauseIndex) == [0, 1])
        #expect(marks[0].alternatives == [Alternative(text: "伊東さんは", readers: [.classic])])
        #expect(marks[1].alternatives == [Alternative(text: "異動します", readers: [.otherModel, .classic], fusionMargin: -1)])
    }

    @Test("合議が入れ替える前の第 1 候補は，点数が無くても必ず通る")
    func gatedReplacedMain() {
        let marks = [mark(0, "異動", "移動", readers: [.replacedMain], fusionMargin: 2.5)]
        #expect(ClauseDisagreement.gated(marks, clauseCount: 4, thresholds: thresholds(scoreMargin: -.infinity, fusionMargin: -.infinity)).count == 1)
    }

    @Test("相手のモデルだけの候補は，合議の点数の差で決める")
    func gatedOtherModel() {
        let near = [mark(0, "移動", "異動", readers: [.otherModel], fusionMargin: -1.5)]
        let far = [mark(0, "移動", "異動", readers: [.otherModel], fusionMargin: -2.5)]
        let unknown = [mark(0, "移動", "異動", readers: [.otherModel])]
        #expect(ClauseDisagreement.gated(near, clauseCount: 4, thresholds: thresholds()).count == 1)
        #expect(ClauseDisagreement.gated(far, clauseCount: 4, thresholds: thresholds()).isEmpty)
        #expect(ClauseDisagreement.gated(unknown, clauseCount: 4, thresholds: thresholds()).isEmpty)
        // 検証木の点数では通らない
        let scored = [mark(0, "移動", "異動", readers: [.otherModel], scoreGap: 0, fusionMargin: -2.5)]
        #expect(ClauseDisagreement.gated(scored, clauseCount: 4, thresholds: thresholds()).isEmpty)
    }

    @Test("2 つの変換器が同じ表記なら，どちらかの条件を 2 倍にゆるめて通す")
    func gatedAgreement() {
        let byFusion = [mark(0, "移動", "異動", readers: [.otherModel, .classic], scoreGap: 9, fusionMargin: -3.5)]
        let byScore = [mark(0, "移動", "異動", readers: [.otherModel, .classic], scoreGap: 5, fusionMargin: -9)]
        let neither = [mark(0, "移動", "異動", readers: [.otherModel, .classic], scoreGap: 7, fusionMargin: -5)]
        #expect(ClauseDisagreement.gated(byFusion, clauseCount: 4, thresholds: thresholds()).count == 1)
        #expect(ClauseDisagreement.gated(byScore, clauseCount: 4, thresholds: thresholds()).count == 1)
        #expect(ClauseDisagreement.gated(neither, clauseCount: 4, thresholds: thresholds()).isEmpty)
    }

    @Test("上限を超えたら，入れ替えた文節，2 つの変換器が同じ表記，相手のモデル，古典の順に選ぶ")
    func gatedOrder() {
        let marks = [
            mark(0, "伊藤", "伊東", readers: [.classic], scoreGap: -5),
            mark(1, "移動", "異動", readers: [.otherModel], fusionMargin: 1),
            mark(2, "会う", "合う", readers: [.otherModel, .classic], scoreGap: 2, fusionMargin: -1),
            mark(3, "帰る", "変える", readers: [.replacedMain], fusionMargin: 3),
        ]
        #expect(ClauseDisagreement.gated(marks, clauseCount: 9, thresholds: thresholds()).map(\.clauseIndex) == [2, 3])
        #expect(ClauseDisagreement.gated(marks, clauseCount: 9, thresholds: thresholds(tagLimit: 3)).map(\.clauseIndex) == [1, 2, 3])
    }

    @Test("候補が 2 つあるときは，相手のモデルの表記を先にする")
    func alternativeOrder() {
        let mark = Mark(clauseIndex: 0, clause: Clause(start: 0, count: 3, text: "移動"),
                        alternatives: [Alternative(text: "胃動", readers: [.classic], scoreGap: 1),
                                       Alternative(text: "異動", readers: [.otherModel], fusionMargin: 0)],
                        differingRange: 0..<2)
        let result = ClauseDisagreement.gated([mark], clauseCount: 4, thresholds: thresholds())
        #expect(result.first?.alternatives.map(\.text) == ["異動", "胃動"])
    }

    @Test("中身をログに出さない")
    func redacted() {
        let mark = mark(0, "移動", [("異動", 2)])
        #expect(!"\(mark)".contains("移動"))
        #expect(!"\(mark.clause)".contains("移動"))
        #expect(!"\(mark.alternatives[0])".contains("異動"))
        #expect(!String(reflecting: ClauseDisagreement.Vote(reader: .classic, words: words([("伊東", 3)]))).contains("伊東"))
    }

    @Test("2 つの変換器がそろって，見えているかなを漢字にした所だけを，かなと漢字の違いとして入れる", arguments: [
        ("なんの", "何の", "何の", true), ("なんの", "何の", "なんの", false), ("子どもが", "子供が", "子供が", true),
        ("者を", "ものを", "ものを", false), ("りんごを", "リンゴを", "リンゴを", false),
    ])
    func notationNeedsTwoReaders(shown: String, classic: String, other: String, expected: Bool) {
        let reading = "あいうえおか"
        let votes = [ClauseDisagreement.Vote(reader: .otherModel, words: [.init(text: other, readingCount: 3), .init(text: "見る", readingCount: 3)], fusionMargin: -9),
                     ClauseDisagreement.Vote(reader: .classic, words: [.init(text: classic, readingCount: 3), .init(text: "見る", readingCount: 3)])]
        let clauses = [ClauseDisagreement.Clause(start: 0, count: 3, text: shown), .init(start: 3, count: 3, text: "見る")]
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: votes, reading: reading).marks
        #expect(marks.flatMap(\.alternatives).map(\.text) == (expected ? [classic] : []))
        // 点数の条件に掛からずに見せる
        let shownMarks = ClauseDisagreement.gated(marks, clauseCount: clauses.count, thresholds: .standard)
        #expect(shownMarks.map(\.clauseIndex) == (expected ? [0] : []))
    }
}
