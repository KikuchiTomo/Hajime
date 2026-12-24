import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 合議で点数を足して候補を選ぶ手順(CombinedSelectionJob)．変換器とモデルの代わりに，決まった候補と点数を渡して確かめる
@MainActor
@Suite("点数を足して候補を並べる手順")
struct CombinedSelectionJobTests {
    /// 言語モデルの点は使わない重み(データの点は別のテストで確かめる)
    private let weights = CombinedSelection.Weights(models: [1, 0.5], table: 0, search: 0.01, missing: 2)

    private func candidate(_ text: String) -> Candidate {
        Candidate(text: text, readingCount: 2, origin: .engine(id: 0))
    }

    /// 決まった候補と点数．calls に，求めた順を覚える
    @MainActor
    private final class Fake {
        var search: [(String, Double)] = []
        /// 学習した重みで求めた点数．表記ごと
        var learned: [String: Double] = [:]
        /// メインのモデルはまとめて採点でき，もう一方のモデルは 1 つずつ採点する(今の 2 つのモデルと同じ)
        let main = FakeSentenceScorer()
        let other = FakeSentenceScorer(scoresTogether: false)
        var table: [String: Float] = [:]
        var tableContext = ""
        var calls: [String] = []

        init() {
            main.onRequest = { [unowned self] in calls.append("main:" + $0.joined(separator: ",")) }
            other.onRequest = { [unowned self] in calls.append("other:" + $0.joined(separator: ",")) }
        }
    }

    private func sources(_ fake: Fake, reading: String = "あめ", endProbability: Double = 0) throws -> CombinedSelectionJob.Sources {
        CombinedSelectionJob.Sources(
            reading: reading, leftContext: "今日は",
            searchCandidates: { [self] in
                fake.calls.append("search")
                return fake.search.map { .init(candidate: candidate($0.0), value: $0.1, learned: fake.learned[$0.0]) }
            },
            models: [fake.main, fake.other], table: try LanguageModelTableWriter.model(fake.table), tableContext: fake.tableContext,
            endProbability: endProbability)
    }

    private func run(_ job: inout CombinedSelectionJob, _ fake: Fake, weights: CombinedSelection.Weights? = nil, learnedWeights: CombinedSelection.Weights? = nil,
                     searchCount: Int = 5, reading: String = "あめ", endProbability: Double = 0) throws -> (outcome: CombinedSelectionJob.Outcome, steps: Int) {
        let sources = try sources(fake, reading: reading, endProbability: endProbability)
        var steps = 0
        while true {
            steps += 1
            if let outcome = job.advance(sources, weights: weights ?? self.weights, learnedWeights: learnedWeights, searchCount: searchCount) { return (outcome, steps) }
        }
    }

    @Test("1 番目と 2 番目の点差を返す．候補が 1 つなら限りなく大きく，文末の見込みで 1 番目が替わったら点差では分からない")
    func margins() throws {
        let fake = Fake()
        fake.search = [("雨", -10), ("飴", -10)]
        (fake.main.table, fake.other.table) = (["雨": -1, "飴": -3], ["雨": -1, "飴": -2])
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        #expect(try #require(run(&job, fake).outcome.margin).isApproximately(2.5))
        let single = Fake()
        single.search = [("雨", -10)]
        (single.main.table, single.other.table) = (["雨": -1], ["雨": -1])
        var alone = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        #expect(try run(&alone, single).outcome.margin == .infinity)
        // 運 → うん のように，点の合計では 1 番目でない候補に替わったとき
        func word(_ text: String) -> Candidate {
            Candidate(text: text, readingCount: 2, origin: .engine(id: 0), words: [.init(text: text, readingCount: 2, startsWithNoun: true, nameKind: nil)])
        }
        let swapped = Fake()
        swapped.search = [("運", -10), ("うん", -10)]
        swapped.main.table = ["運": -1, "うん": -1.2, "運。": -9, "うん。": -1.2]
        swapped.other.table = swapped.main.table
        swapped.table = ["うん、": -0.1]
        var kana = CombinedSelectionJob(current: word("運"), challenger: nil)
        let outcome = try run(&kana, swapped, reading: "うん", endProbability: 0.9).outcome
        #expect(outcome.ranking.first?.text == "うん" && outcome.margin == nil)
    }

    @Test("1 語だけの入力は，語が切れる見込みと文がここで終わる見込みの両方が同じ候補を選んだときだけ 1 番目を替える(運 → うん)．名前と漢字で書く語は替えない")
    func singleWord() throws {
        func word(_ text: String, name: Bool = false) -> Candidate {
            Candidate(text: text, readingCount: 2, origin: .engine(id: 0), words: [.init(text: text, readingCount: 2, startsWithNoun: true, nameKind: name ? .person : nil)])
        }
        func fake(_ first: String, _ kana: String, ended: Double = -9) -> Fake {
            let fake = Fake()
            fake.search = [(first, -10), (kana, -10)]
            fake.main.table = [first: -1, kana: -1.2, first + "。": ended, kana + "。": -1.2]
            fake.other.table = fake.main.table
            // かなのあとには句読点が続き，漢字のあとには続かない
            fake.table = [String(kana.suffix(2)) + "、": -0.1]
            return fake
        }
        func first(_ current: Candidate, _ fake: Fake, reading: String) throws -> String? {
            var job = CombinedSelectionJob(current: current, challenger: nil)
            return try run(&job, fake, reading: reading, endProbability: 0.9).outcome.ranking.first?.text
        }
        #expect(try first(word("運"), fake("運", "うん"), reading: "うん") == "うん")
        // 選んだ候補には印が付く(あとの決まりで替えないため)
        var marked = CombinedSelectionJob(current: word("運"), challenger: nil)
        #expect(try run(&marked, fake("運", "うん"), reading: "うん", endProbability: 0.9).outcome.ranking.map(\.isWordEndChoice) == [true, false])
        // 見込みが割れたときは，どの候補にも付かない
        var split = CombinedSelectionJob(current: word("運"), challenger: nil)
        #expect(try run(&split, fake("運", "うん", ended: -0.5), reading: "うん", endProbability: 0.9).outcome.ranking.allSatisfy { !$0.isWordEndChoice })
        // 文がここで終わる見込みが漢字の側なら替えない
        #expect(try first(word("運"), fake("運", "うん", ended: -0.5), reading: "うん") == "運")
        #expect(try first(word("運", name: true), fake("運", "うん"), reading: "うん") == "運")
        // 1 語なら漢字で書くと決めてある語
        #expect(try first(word("稲"), fake("稲", "いね"), reading: "いね") == "稲")
        // 付ける記号は，候補のあとに続きやすいもの(どう？)
        let question = fake("同", "どう", ended: -0.5)
        (question.main.table["同？"], question.main.table["どう？"]) = (-9, -0.1)
        question.other.table = question.main.table
        question.table = ["どう？": -0.1, "どう。": -3]
        #expect(try first(word("同"), question, reading: "どう") == "どう")
        #expect(!question.calls.contains { $0.contains("。") })
        // 語が切れる見込みで替わらなければ，文末を付けて採点しない
        let settled = fake("運", "うん")
        settled.table = ["は運、": -0.1]
        settled.tableContext = "今日は"
        #expect(try first(word("運"), settled, reading: "うん") == "運")
        #expect(!settled.calls.contains { $0.contains("。") })
    }

    @Test("1 番目が文を終われない形なら，文末を付けた文も採点し，続きの要る形を下げる．終われる形なら採点しない")
    func mixesSentenceEnd() throws {
        func sentence(_ text: String, inflected: Bool) -> Candidate {
            var last = Candidate.Word(text: String(text.suffix(1)), readingCount: 1, startsWithNoun: !inflected)
            last.endsWithInflectedWord = inflected
            let head = Candidate.Word(text: "先", readingCount: 1, endsWithParticle: true)
            return Candidate(text: text, readingCount: 2, origin: .engine(id: 0), words: [head, last])
        }
        func fake(_ first: String) -> Fake {
            let fake = Fake()
            fake.search = [(first, -10), ("先ね", -10), ("雨", -10)]
            fake.main.table = [first: -1, "先ね": -1.2, "雨": -20, first + "。": -9, "先ね。": -1.2]
            fake.other.table = [first: -1, "先ね": -1, "雨": -20, first + "。": -9, "先ね。": -1]
            return fake
        }
        let mixed = fake("先寝")
        var job = CombinedSelectionJob(current: sentence("先寝", inflected: true), challenger: nil)
        #expect(try run(&job, mixed, reading: "きね", endProbability: 0.5).outcome.ranking.map(\.text) == ["先ね", "先寝", "雨"])
        #expect(job.decidedFirst?.text == "先ね")
        // 終助詞にした文が，変換の候補に無く，付けない点で大きく離れていても比べる(早く寝 -3.95 と 早くね -6.90 の差は 2.95)
        let far = fake("先寝")
        far.search = [("先寝", -10), ("雨", -10)]
        (far.main.table["先ね"], far.main.table["先ね。"]) = (-6, -1.2)
        job = CombinedSelectionJob(current: sentence("先寝", inflected: true), challenger: nil, endings: [sentence("先ね", inflected: false)])
        #expect(try run(&job, far, reading: "きね", endProbability: 0.9).outcome.ranking.first?.text == "先ね")
        // 見込みが 0 のときと，名詞で終わるとき
        let open = fake("先寝")
        job = CombinedSelectionJob(current: sentence("先寝", inflected: true), challenger: nil)
        #expect(try run(&job, open, reading: "きね").outcome.ranking.first?.text == "先寝")
        #expect(!open.calls.contains { $0.contains("。") })
        let noun = fake("先根")
        job = CombinedSelectionJob(current: sentence("先根", inflected: false), challenger: nil)
        #expect(try run(&job, noun, reading: "きね", endProbability: 0.5).outcome.ranking.first?.text == "先根")
        #expect(!noun.calls.contains { $0.contains("。") })
    }

    @Test("探索の候補のすべてに学習した重みの点数があるときだけ，そのための重みで並べる(学習した重みの 1 番目の漢字が多いときだけ)")
    func usesLearnedScores() throws {
        let learnedWeights = CombinedSelection.Weights(models: [1, 0.5], table: 0, search: 0, learned: 1, missing: 0)
        let fake = Fake()
        fake.search = [("飴玉", -10), ("雨", -12)]
        fake.main.table = ["雨": -1, "飴玉": -2]
        fake.other.table = ["雨": -1, "飴玉": -2]
        // 雨: -1.5 - 5 = -6.5，飴玉: -3 - 1 = -4
        fake.learned = ["飴玉": -1, "雨": -5]
        var all = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let learned = try run(&all, fake, learnedWeights: learnedWeights).outcome
        #expect(learned.ranking.map(\.text) == ["飴玉", "雨"])
        #expect(learned.report.map(\.learned) == [-5, -1])
        #expect(learned.report.map(\.total) == [-6.5, -4])
        // 学習した重みの 1 番目(雨: -2.5，飴玉: -8)の漢字が多くなければ，今の重みの並び
        fake.learned = ["飴玉": -5, "雨": -1]
        var same = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        #expect(try run(&same, fake, learnedWeights: learnedWeights).outcome.ranking.map(\.text) == ["雨", "飴玉"])
        // 点数の無い候補が 1 つでもあれば，探索の値の重みを使う．雨: -1.5 - 0.12，飴玉: -3 - 0.1
        fake.learned = ["飴玉": -1]
        var part = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        #expect(try run(&part, fake, learnedWeights: learnedWeights).outcome.ranking.map(\.text) == ["雨", "飴玉"])
    }

    @Test("今の第 1 候補・別のモデルの候補・探索の候補を集め，1 番目になりうる候補から採点する．まとめて採点できないモデルは 1 つずつ")
    func gathersAndScores() throws {
        let fake = Fake()
        fake.search = [("飴", -10), ("雨", -12), ("亜目", -30)]
        fake.main.table = ["雨": -1, "天": -4, "飴": -2, "亜目": -9]
        fake.other.table = ["雨": -6, "天": -5, "飴": -1, "亜目": -9]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: candidate("天"))
        let (outcome, steps) = try run(&job, fake)
        // 今の第 1 候補と別のモデルの候補を先に採点する．探索にもあった表記は足さない．
        // メインのモデルで採点すると亜目は 1 番目になりえないので，飴を先に採点し，亜目は最後にする
        #expect(fake.calls == ["search", "main:雨,天", "other:雨", "other:天", "main:飴,亜目", "other:飴", "other:亜目"])
        #expect(job.decidedFirst?.text == "飴")
        // 集める・採点 6 回・並べる
        #expect(steps == 8)
        // モデルには読みと入力位置の前の文字を渡す
        #expect(fake.main.requests.first?.reading == "あめ")
        #expect(fake.main.requests.first?.leftContext == "今日は")
        #expect(fake.other.requests.allSatisfy { $0.reading == "あめ" && $0.leftContext == "今日は" })
        // 雨: -1 - 3 - 0.12 = -4.12，天: -4 - 2.5 - 0.3 + 2 = -4.8，飴: -2 - 0.5 - 0.1 = -2.6，亜目: -9 - 4.5 - 0.3 = -13.8
        #expect(outcome.ranking.map(\.text) == ["飴", "雨", "天", "亜目"])
        #expect(outcome.arbitration == .init(currentByMain: -1, challengerByMain: -4, currentByOther: -6, challengerByOther: -5))
        #expect(outcome.report.map(\.text) == ["雨", "天", "飴", "亜目"])
        #expect(outcome.report.map(\.search) == [-12, nil, -10, -30])
        #expect(outcome.report.map(\.models) == [[-1, -6], [-4, -5], [-2, -1], [-9, -9]])
    }

    @Test("モデルの重みが 1 つなら，先頭のモデルだけで採点して並べる(モデルを 1 つにしても同じ手順で選べる)")
    func singleModel() throws {
        let fake = Fake()
        fake.search = [("飴", -10), ("雨", -12), ("亜目", -30)]
        fake.main.table = ["雨": -3, "天": -4, "飴": -2, "亜目": -9]
        fake.other.table = ["雨": -1, "天": -1, "飴": -100, "亜目": -1]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: candidate("天"))
        let (outcome, steps) = try run(&job, fake, weights: .init(models: [1], table: 0, search: 0.01, missing: 2))
        // 2 つ目のモデルは呼ばない．集める・採点 2 回・並べるの 4 歩で終わる
        #expect(fake.calls == ["search", "main:雨,天", "main:飴,亜目"])
        #expect(steps == 4)
        // 雨: -3 - 0.12 = -3.12，天: -4 - 0.3 + 2 = -2.3，飴: -2 - 0.1 = -2.1，亜目: -9 - 0.3 = -9.3
        #expect(outcome.ranking.map(\.text) == ["飴", "天", "雨", "亜目"])
        #expect(outcome.report.map(\.models) == [[-3], [-4], [-2], [-9]])
        // 合議の点数の差は 2 つのモデルの点数から求めるので，モデルが 1 つのときは無い
        #expect(outcome.arbitration == nil)
    }

    @Test("どのモデルもまとめて採点できるなら，今の第 1 候補とほかの候補を，モデルごとに 1 回ずつ採点する")
    func scoresTogether() throws {
        let fake = Fake()
        fake.other.scoresTogether = true
        fake.search = [("飴", -10), ("雨", -10)]
        fake.main.table = ["雨": -1, "飴": -2]
        fake.other.table = ["雨": -6, "飴": -1]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let (outcome, steps) = try run(&job, fake)
        #expect(fake.calls == ["search", "main:雨", "other:雨", "main:飴", "other:飴"])
        #expect(steps == 6)
        // 雨: -1 - 3 - 0.1 = -4.1，飴: -2 - 0.5 - 0.1 = -2.6
        #expect(outcome.ranking.map(\.text) == ["飴", "雨"])
    }

    @Test("探索の候補は上から決めた数まで比べる")
    func limitsSearchCandidates() throws {
        let fake = Fake()
        fake.search = [("飴", -10), ("亜目", -30), ("あめ", -40)]
        fake.main.table = ["雨": -1, "飴": -2, "亜目": -9, "あめ": -1]
        fake.other.table = fake.main.table
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let (outcome, _) = try run(&job, fake, searchCount: 2)
        #expect(Set(outcome.ranking.map(\.text)) == ["雨", "飴", "亜目"])
        #expect(outcome.arbitration == nil)
    }

    @Test("別のモデルの候補が今の第 1 候補と同じ表記なら，1 つの候補として比べる")
    func sameChallenger() throws {
        let fake = Fake()
        fake.search = [("飴", -10)]
        fake.main.table = ["雨": -1, "飴": -5]
        fake.other.table = ["雨": -1, "飴": -5]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: candidate("雨"))
        let (outcome, _) = try run(&job, fake)
        #expect(outcome.ranking.map(\.text) == ["雨", "飴"])
        #expect(outcome.arbitration == nil)
    }

    @Test("メインのモデルで採点できなかった候補は，もう一方のモデルでも採点せず，並べない")
    func skipsUnscoredCandidates() throws {
        let fake = Fake()
        fake.search = [("飴", -10), ("亜目", -30)]
        fake.main.table = ["雨": -1, "亜目": -3]
        fake.other.table = ["雨": -1, "亜目": -3]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let (outcome, _) = try run(&job, fake)
        #expect(fake.calls == ["search", "main:雨", "other:雨", "main:飴,亜目", "other:亜目"])
        #expect(outcome.ranking.map(\.text) == ["雨", "亜目"])
    }

    @Test("残りの候補がどんな点数でも上回れなければ，採点し終える前に 1 番目が決まる．決まった 1 番目は，すべて採点した並びの 1 番目と同じ")
    func decidesFirstEarly() throws {
        let fake = Fake()
        // 飴と亜目は，対数確率がいちばん高い 0 でも，雨の -1.5 を下回る
        fake.search = [("雨", -10), ("飴", -200), ("亜目", -300)]
        fake.main.table = ["雨": -1, "飴": -0.1, "亜目": -0.1]
        fake.other.table = fake.main.table
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let sources = try sources(fake)
        while job.decidedFirst == nil { #expect(job.advance(sources, weights: weights, searchCount: 5) == nil) }
        #expect(job.decidedFirst?.text == "雨")
        #expect(fake.calls == ["search", "main:雨", "other:雨"])
        let (outcome, _) = try run(&job, fake)
        #expect(outcome.ranking.map(\.text) == ["雨", "飴", "亜目"])
    }

    @Test("今の第 1 候補を採点できなければ，並びに入らない(呼ぶ側は第 1 候補を替えない)")
    func currentUnscored() throws {
        let fake = Fake()
        fake.search = [("飴", -10)]
        fake.main.table = ["飴": -2]
        fake.other.table = ["飴": -2]
        var job = CombinedSelectionJob(current: candidate("雨"), challenger: nil)
        let (outcome, _) = try run(&job, fake)
        #expect(outcome.ranking.map(\.text) == ["飴"])
    }

    @Test("言語モデルの点は，前の文字に続く文として付け，文の終わりの点は句点などで終わる候補にだけ足す")
    func scoresWithTable() throws {
        let fake = Fake()
        fake.search = [("雨", -10), ("雨。", -10)]
        fake.main.table = ["飴": 0, "雨": 0, "雨。": 0]
        fake.other.table = fake.main.table
        // 3 文字までの並びのデータ．無い並びは 1 文字ずつ短くして引き，短くするたびに -1 を足す
        fake.table = ["飴": -5, "雨": -1, "は雨": -0.5, "。": -0.5, "$": -0.25]
        fake.tableContext = "今日は"
        var job = CombinedSelectionJob(current: candidate("飴"), challenger: nil)
        let (outcome, _) = try run(&job, fake, weights: .init(models: [0, 0], table: 1, search: 0, missing: 0))
        // 飴: -5 - 2，雨: 「は雨」-0.5 - 1，雨。: 雨 -1.5，。 -0.5 - 2，終わり -0.25 - 2
        #expect(outcome.report.map(\.table) == [-7, -1.5, -6.25])
        #expect(outcome.ranking.map(\.text) == ["雨", "雨。", "飴"])
    }
}

private extension Double {
    func isApproximately(_ other: Double) -> Bool { abs(self - other) < 1e-6 }
}
