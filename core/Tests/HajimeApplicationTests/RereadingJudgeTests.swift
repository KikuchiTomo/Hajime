import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@Suite("読み直しの文節・票・点数")
@MainActor
struct RereadingJudgeTests {
    private let reading = "いとうさんはいどうします"

    private func words(_ pairs: [(String, Int)]) -> [Candidate.Word] {
        pairs.map { Candidate.Word(text: $0.0, readingCount: $0.1) }
    }

    /// 見えている文は「伊藤さんは移動します」，Zenzai を使わない変換は「伊東さんは異動します」
    private func converter() -> FakeConverter {
        let converter = FakeConverter([reading: [("伊藤さんは移動します", nil)]])
        converter.candidateWords["伊藤さんは移動します"] = words([("伊藤", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)])
        converter.words[reading] = words([("伊東", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)])
        return converter
    }

    @Test("見えている文の文節と，Zenzai を使わない変換の票から割れを求め，点数の差を入れる")
    func clausesVoteAndScores() throws {
        let scorer = FakeCandidateScorer(["伊藤さんは": -1, "伊東さんは": -3.5, "移動します": -2, "異動します": -1])
        let judge = RereadingJudge(converter: converter(), scorer: scorer)
        let clauses = try #require(judge.clauses(of: reading))
        #expect(clauses == [.init(start: 0, count: 6, text: "伊藤さんは"), .init(start: 6, count: 6, text: "移動します")])
        let vote = try #require(judge.classicVote(for: reading))
        #expect(vote.reader == .classic)
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading).marks
        #expect(marks.map(\.clauseIndex) == [0, 1])

        let scored = judge.scored(marks, clauses: clauses, reading: reading, limit: 3)
        #expect(scored.map { $0.alternatives.map(\.scoreGap) } == [[2.5], [-1]])
        // 文節の読みを，前後の文節の字を文脈にして採点する
        #expect(scorer.requests.map(\.reading) == ["いとうさんは", "いどうします"])
        #expect(scorer.requests.map(\.texts) == [["伊藤さんは", "伊東さんは"], ["移動します", "異動します"]])
        #expect(scorer.requests.map(\.before) == ["", "伊藤さんは"])
        #expect(scorer.requests.map(\.after) == ["移動します", ""])
    }

    @Test("採点は文の頭から上限の数まで．採点できなければ差は入らない")
    func scoringLimit() throws {
        let scorer = FakeCandidateScorer(["伊藤さんは": -1, "伊東さんは": -3.5])
        let judge = RereadingJudge(converter: converter(), scorer: scorer)
        let clauses = try #require(judge.clauses(of: reading))
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: [try #require(judge.classicVote(for: reading))], reading: reading).marks
        #expect(judge.scored(marks, clauses: clauses, reading: reading, limit: 1).map { $0.alternatives.map(\.scoreGap) } == [[2.5], [nil]])
        #expect(scorer.requests.count == 1)
        // 点数が返らない表記
        #expect(judge.scored(marks, clauses: clauses, reading: reading, limit: 3).map { $0.alternatives.map(\.scoreGap) } == [[2.5], [nil]])
        // 採点するものが無い
        let unscored = RereadingJudge(converter: converter(), scorer: nil).scored(marks, clauses: clauses, reading: reading, limit: 3)
        #expect(unscored == marks)
    }

    @Test("文節が 1 つの読みと，上限を超える読みは比べない")
    func noClauses() {
        let single = FakeConverter(["いどう": [("移動", nil)]])
        single.candidateWords["移動"] = words([("移動", 3)])
        single.words["いどう"] = words([("移動", 3)])
        #expect(RereadingJudge(converter: single, scorer: nil).clauses(of: "いどう") == nil)

        let unit = "いとうさんはいどうします"
        let long = String(repeating: unit, count: 6)
        #expect(long.count > DefaultSettings.rereadingMaximumReadingLength)
        let text = String(repeating: "伊藤さんは移動します", count: 6)
        let many = FakeConverter([long: [(text, nil)]])
        many.candidateWords[text] = (0..<6).flatMap { _ in words([("伊藤", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)]) }
        #expect(RereadingJudge(converter: many, scorer: nil).clauses(of: long) == nil)
    }

    @Test("Zenzai を使わない変換の語が無ければ票は無い")
    func noVote() {
        #expect(RereadingJudge(converter: FakeConverter(), scorer: nil).classicVote(for: reading) == nil)
    }
}
