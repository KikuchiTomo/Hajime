import HajimeDomain

/// 合議で，言語モデル・言語モデルの表・探索の点数を足して候補を選ぶ処理(CombinedSelection)を，1 歩ずつ進める手順
/// (打鍵の合間に少しずつ求めるため)．
///
/// 候補を集める(今の第 1 候補・読みにそろえた別のモデルの候補・言語モデルを使わない変換の文全体の候補)
/// → モデルごとに採点する(まとめて採点できるモデルは 1 歩で，できないモデルは 1 歩に 1 つずつ) → 足した点数で並べる．
/// 変換器の型には触らない．モデルは「文の一覧と読みと左の文脈を渡すと対数確率が返る口」(SentenceScoring)だけで使い，
/// 使うモデルの数は重みの数で決める．モデルの種類・数・呼び方を替えても，この手順は変えずに済む
public struct CombinedSelectionJob {
    /// 候補と点数の求め方
    public struct Sources {
        /// 読みと，入力位置の前の文字(モデルに渡す)
        public var reading: String
        public var leftContext: String
        /// 言語モデルを使わない変換の，文全体の候補と探索の値(よい順)
        public var searchCandidates: @MainActor () -> [(candidate: Candidate, value: Double)]
        /// 採点するモデル(重みと同じ順)．先頭がメインのモデル(今の第 1 候補を出したモデル)
        public var models: [any SentenceScoring]
        /// 言語モデルの表と，表に渡す前の文字(入力位置の前の文字に，この入力で先に確定した文字を続けたもの)
        public var table: CharacterNGramModel
        public var tableContext: String

        public init(reading: String, leftContext: String, searchCandidates: @escaping @MainActor () -> [(candidate: Candidate, value: Double)],
                    models: [any SentenceScoring], table: CharacterNGramModel, tableContext: String) {
            self.reading = reading
            self.leftContext = leftContext
            self.searchCandidates = searchCandidates
            self.models = models
            self.table = table
            self.tableContext = tableContext
        }
    }

    /// 並べた結果
    public struct Outcome {
        /// 足した点数の高い順の候補．採点できた候補だけ
        public var ranking: [Candidate]
        /// 今の第 1 候補と別のモデルの候補を，先頭の 2 つのモデルで測った点数(合議の点数の差を求めるのに使う)．
        /// モデルが 1 つのときと，どれかの点数が無いときは nil
        public var arbitration: FirstCandidateArbitration.Scores?
        /// 候補ごとの点数(評価の道具が，点数の付き方を確かめるのに使う)
        public var report: [CombinedSelectionReport]
    }

    private struct Item {
        var candidate: Candidate
        var entry: CombinedSelection.Entry
    }

    private enum Stage {
        case gathering
        /// 何番目のモデルで，items の何番目から採点するか
        case scoring(model: Int, from: Int)
    }

    private var items: [Item]
    private var stage = Stage.gathering
    private let challengerText: String?

    /// - Parameters:
    ///   - current: 今の第 1 候補(メインのモデルの結果)
    ///   - challenger: 読みにそろえた別のモデルの候補．無いか，今の第 1 候補と同じ表記なら比べる候補に足さない
    public init(current: Candidate, challenger: Candidate?) {
        items = [Item(candidate: current, entry: .init(models: [], table: 0, search: nil))]
        challengerText = challenger?.text
        if let challenger, challenger.text != current.text {
            items.append(Item(candidate: challenger, entry: .init(models: [], table: 0, search: nil)))
        }
    }

    /// 1 歩進める．並べ終えたら結果を返す
    /// - Parameters:
    ///   - weights: 点数にかける重み．モデルの重みの数だけ，sources.models を先頭から使う
    ///   - searchCount: 言語モデルを使わない変換の候補を，上から何件まで比べるか
    @MainActor
    public mutating func advance(_ sources: Sources, weights: CombinedSelection.Weights, searchCount: Int) -> Outcome? {
        let models = sources.models.prefix(weights.models.count)
        switch stage {
        case .gathering:
            for found in sources.searchCandidates().prefix(searchCount) {
                // 同じ表記がもうあれば，その候補に探索の値だけを入れる(今の第 1 候補と別のモデルの候補を先に採点するため，順は変えない)
                if let index = items.firstIndex(where: { $0.candidate.text == found.candidate.text }) {
                    if items[index].entry.search == nil { items[index].entry.search = found.value }
                } else {
                    items.append(Item(candidate: found.candidate, entry: .init(models: [], table: 0, search: found.value)))
                }
            }
            for index in items.indices {
                items[index].entry.table = Self.tableScore(items[index].candidate.text, sources)
                items[index].entry.models = Array(repeating: nil, count: models.count)
            }
            stage = .scoring(model: 0, from: 0)
        case .scoring(let model, let from):
            guard model < models.count else { return outcome(weights) }
            // 前のモデルで採点できなかった候補は並べないので，あとのモデルでは採点しない
            let waiting = items.indices.dropFirst(from).filter { index in items[index].entry.models.prefix(model).allSatisfy { $0 != nil } }
            guard let first = waiting.first else {
                stage = .scoring(model: model + 1, from: 0)
                // 採点が残っていなければ，この 1 歩で次のモデルに進む
                return advance(sources, weights: weights, searchCount: searchCount)
            }
            // まとめて採点できないモデルには，1 歩を短くするため 1 つずつ渡す
            let chosen = models[model].scoresTogether ? Array(waiting) : [first]
            // まだ推論が終わっていなければ，同じ所をもう一度呼んでもらう
            guard let scores = models[model].logProbabilities(of: chosen.map { items[$0].candidate.text }, reading: sources.reading,
                                                              leftContext: sources.leftContext) else { return nil }
            for (index, score) in zip(chosen, scores) { items[index].entry.models[model] = score }
            stage = models[model].scoresTogether ? .scoring(model: model + 1, from: 0) : .scoring(model: model, from: first + 1)
        }
        return nil
    }

    /// 言語モデルの表の文の点数．文の終わりの点は，句点などで終わる候補にだけ足す(文の変換の再ランキングと同じ)
    private static func tableScore(_ text: String, _ sources: Sources) -> Double {
        let ends = text.last.map(DefaultSettings.languageModelSentenceEnds.contains) ?? false
        return Double(sources.table.logProbability(of: text, after: sources.tableContext, countsEnd: ends))
    }

    private func outcome(_ weights: CombinedSelection.Weights) -> Outcome {
        let entries = items.map(\.entry)
        let totals = CombinedSelection.totals(entries, weights: weights)
        let ranking = CombinedSelection.order(entries, weights: weights).map { items[$0].candidate }
        var arbitration: FirstCandidateArbitration.Scores?
        let current = items[0].entry.models
        if let challengerText, items[0].candidate.text != challengerText,
           let challenger = items.first(where: { $0.candidate.text == challengerText })?.entry.models, current.count >= 2, challenger.count >= 2,
           let currentByMain = current[0], let currentByOther = current[1], let challengerByMain = challenger[0], let challengerByOther = challenger[1] {
            arbitration = .init(currentByMain: currentByMain, challengerByMain: challengerByMain,
                                currentByOther: currentByOther, challengerByOther: challengerByOther)
        }
        let report = zip(items, totals).map { item, total in
            CombinedSelectionReport(text: item.candidate.text, models: item.entry.models, table: item.entry.table, search: item.entry.search,
                                    total: total)
        }
        return Outcome(ranking: ranking, arbitration: arbitration, report: report)
    }
}

/// 点数を足して選ぶときに，候補 1 つに付いた点数(評価の道具用)
public struct CombinedSelectionReport: Sendable, Equatable {
    public var text: String
    /// モデルごとの対数確率(重みと同じ順)．採点できなければ nil
    public var models: [Double?]
    public var table: Double
    public var search: Double?
    /// 足した点数．採点できなかった候補は nil
    public var total: Double?

    public init(text: String, models: [Double?], table: Double, search: Double?, total: Double?) {
        self.text = text
        self.models = models
        self.table = table
        self.search = search
        self.total = total
    }
}

extension CombinedSelectionReport: CustomStringConvertible, CustomDebugStringConvertible {
    // 表記は入力内容そのものなので，ログには採点できたかだけを出す
    public var description: String { "CombinedSelectionReport(scored: \(total != nil))" }
    public var debugDescription: String { description }
}

/// 点数を足して選んだときの点数を出せるもの(評価の道具が，変換のセッションから取り出す)
@MainActor
public protocol CombinedSelectionReporting: AnyObject {
    /// 読みの候補ごとの点数(比べた順)．求めていないか，点数を足して選ばなかったときは空
    func combinedSelectionReport(for reading: String) -> [CombinedSelectionReport]
}
