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

    @Test("見えている文を渡すと，変換をやり直さずにその文の語の並びで分ける．語の並びが無ければ Zenzai を使わない変換の区切りに合わせる")
    func clausesOfGivenSentence() {
        let judge = RereadingJudge(converter: converter(), scorer: nil)
        let given = Candidate(text: "伊東さんは異動します", readingCount: reading.count, origin: .combined,
                              words: words([("伊東", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)]))
        #expect(judge.clauses(of: reading, sentence: given) == [.init(start: 0, count: 6, text: "伊東さんは"), .init(start: 6, count: 6, text: "異動します")])
        let wordless = Candidate(text: "伊東さんは異動します", readingCount: reading.count, origin: .combined)
        #expect(judge.clauses(of: reading, sentence: wordless) == [.init(start: 0, count: 6, text: "伊東さんは"), .init(start: 6, count: 6, text: "異動します")])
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

    @Test("合議が第 1 候補にしなかった相手のモデルの文は，相手のモデルの結果として比べる")
    func fusionVoteNotAdopted() throws {
        let converter = converter()
        converter.candidateWords["伊藤さんは異動します"] = words([("伊藤", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)])
        let fuser = FakeCandidateFuser(converter: converter, results: [reading: ("伊藤さんは異動します", false)])
        fuser.margins[reading] = -1.5
        let judge = RereadingJudge(converter: converter, scorer: nil, fuser: fuser)
        // 求め終えるまでは比べる結果が無い
        #expect(judge.fusionVote(for: reading) == nil)
        fuser.prepareFusion(for: reading)
        let vote = try #require(judge.fusionVote(for: reading))
        #expect(vote.reader == .otherModel)
        #expect(vote.fusionMargin == -1.5)
        let clauses = try #require(judge.clauses(of: reading))
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading).marks
        #expect(marks.map(\.clauseIndex) == [1])
        #expect(marks.first?.alternatives == [.init(text: "異動します", readers: [.otherModel], fusionMargin: -1.5)])
    }

    @Test("合議が第 1 候補を入れ替えたときは，入れ替える前の第 1 候補の結果として比べる")
    func fusionVoteAdopted() throws {
        let converter = converter()
        converter.candidateWords["伊藤さんは異動します"] = words([("伊藤", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)])
        let fuser = FakeCandidateFuser(converter: converter, results: [reading: ("伊藤さんは異動します", true)])
        fuser.margins[reading] = 2.5
        fuser.prepareFusion(for: reading)
        let judge = RereadingJudge(converter: converter, scorer: nil, fuser: fuser)
        let vote = try #require(judge.fusionVote(for: reading))
        #expect(vote.reader == .replacedMain)
        // 見えている文は相手のモデルの文になっている
        let clauses = try #require(judge.clauses(of: reading))
        #expect(clauses.map(\.text) == ["伊藤さんは", "異動します"])
        let marks = ClauseDisagreement.marks(clauses: clauses, votes: [vote], reading: reading).marks
        #expect(marks.first?.alternatives.map(\.text) == ["移動します"])
        #expect(marks.first?.alternatives.first?.readers == [.replacedMain])
    }

    @Test("合議が一致したとき，合議するものが無いときは比べる結果が無い")
    func noFusionVote() {
        let converter = converter()
        let fuser = FakeCandidateFuser(converter: converter, results: [:])
        fuser.prepareFusion(for: reading)
        #expect(fuser.fusionOutcome(for: reading) == .agreed)
        #expect(RereadingJudge(converter: converter, scorer: nil, fuser: fuser).fusionVote(for: reading) == nil)
        #expect(RereadingJudge(converter: converter, scorer: nil).fusionVote(for: reading) == nil)
    }

    @Test("合議の結果だけの文節は採点しない")
    func scoresOnlyClassic() throws {
        let scorer = FakeCandidateScorer(["移動します": -2, "異動します": -1])
        let judge = RereadingJudge(converter: converter(), scorer: scorer)
        let clauses = try #require(judge.clauses(of: reading))
        let marks = [ClauseDisagreement.Mark(clauseIndex: 1, clause: clauses[1],
                                             alternatives: [.init(text: "異動します", readers: [.otherModel], fusionMargin: 0)], differingRange: 0..<1)]
        #expect(judge.scored(marks, clauses: clauses, reading: reading, limit: 3) == marks)
        #expect(scorer.requests.isEmpty)
    }

    @Test("Zenzai を使わない変換の語が無ければ票は無い")
    func noVote() {
        #expect(RereadingJudge(converter: FakeConverter(), scorer: nil).classicVote(for: reading) == nil)
    }
}
