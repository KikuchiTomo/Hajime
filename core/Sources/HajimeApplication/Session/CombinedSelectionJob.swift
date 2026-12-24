import HajimeDomain

/// 合議で，AI モデル・言語モデル・探索の点数を足して候補を選ぶ処理(CombinedSelection)を，1 歩ずつ進める手順
/// (打鍵の合間に少しずつ求めるため)．
///
/// 候補を集める(今の第 1 候補・読みにそろえた別のモデルの候補・言語モデルを使わない変換の文全体の候補)
/// → モデルごとに採点する(まとめて採点できるモデルは 1 歩で，できないモデルは 1 歩に 1 つずつ) → 足した点数で並べる．
/// 1 番目になりうる候補から採点し，1 番目が決まったらすぐに知らせる(decidedFirst)．並びは，すべての候補を採点して決める．
/// 変換器の型には触らない．モデルは「文の一覧と読みと左の文脈を渡すと対数確率が返る口」(SentenceScoring)だけで使い，
/// 使うモデルの数は重みの数で決める．モデルの種類・数・呼び方を替えても，この手順は変えずに済む
public struct CombinedSelectionJob {
    /// 言語モデルを使わない変換の，文全体の候補 1 つ
    public struct Searched {
        public var candidate: Candidate
        /// 探索の値
        public var value: Double
        /// 学習した重みで選び直すときに求めた点数．選び直していなければ nil
        public var learned: Double?

        public init(candidate: Candidate, value: Double, learned: Double? = nil) {
            self.candidate = candidate
            self.value = value
            self.learned = learned
        }
    }

    /// 候補と点数の求め方
    public struct Sources {
        /// 読みと，入力位置の前の文字(モデルに渡す)
        public var reading: String
        public var leftContext: String
        /// 言語モデルを使わない変換の，文全体の候補(よい順)．まだ求めている途中なら nil(もう一度呼んでもらう)
        public var searchCandidates: @MainActor () -> [Searched]?
        /// 採点するモデル(重みと同じ順)．先頭がメインのモデル(今の第 1 候補を出したモデル)
        public var models: [any SentenceScoring]
        /// 言語モデルと，データに渡す前の文字(入力位置の前の文字に，この入力で先に確定した文字を続けたもの)
        public var table: CharacterNGramModel
        public var tableContext: String
        /// 利用者が前に直した語を含む候補に足す点数(直した変換の記録．R-33)．記録のデータだけで決まり，採点が間に合ったかで変わらない
        public var preference: @MainActor (Candidate) -> Double
        /// 候補の語をその読みで読む割合の点(ReadingShares)
        public var readingShare: @MainActor (Candidate) -> Double
        /// 文がここで終わる見込み(0〜1)．0 なら，終わったときの点を求めない(今までどおり)
        public var endProbability: Double

        public init(reading: String, leftContext: String, searchCandidates: @escaping @MainActor () -> [Searched]?,
                    models: [any SentenceScoring], table: CharacterNGramModel, tableContext: String, preference: @escaping @MainActor (Candidate) -> Double = { _ in 0 },
                    readingShare: @escaping @MainActor (Candidate) -> Double = { _ in 0 }, endProbability: Double = 0) {
            self.preference = preference
            self.readingShare = readingShare
            // 句点や記号・英字で終わる読みには，文末を足しても終わりの点にならない
            self.endProbability = reading.last.map(SentenceEndMixture.canEnd) == true ? endProbability : 0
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
        /// 1 番目と 2 番目の点差．足した点数のほかの決まり(文末・書き方)で 1 番目が替わったときは，点差では確かさが分からないので nil
        public var margin: Double?
    }

    private struct Item {
        var candidate: Candidate
        var entry: CombinedSelection.Entry
        /// 採点を終えたモデルの数(先頭から)．採点できなかったら，それより後ろのモデルでは採点しない
        var scoredModels = 0
        var failed = false
        /// 後ろに文末を付けた文の点数(文がここで終わるときの点数)．付けて採点していなければ models は空
        var ended = CombinedSelection.Entry(models: [], table: 0, search: nil)
        var scoredEndModels = 0
        /// 候補のあとで語が切れる(句読点か助詞が続く)見込みの対数．入力の全体が 1 語のときだけ求める
        var boundary = 0.0
    }

    private enum Stage {
        case gathering
        case scoring
    }

    /// 次の 1 歩で採点するモデルと候補
    private struct Work {
        var model: Int
        var items: [Int]
    }

    /// 1 番目になる候補．すべての候補を採点し終える前に決まることがある(残りの候補が，どんな点数でも上回れないとき)．
    /// 決まったあとも残りを採点し，2 番目からの並びを決める
    public private(set) var decidedFirst: Candidate?
    /// 先に採点する候補の数(今の第 1 候補と別のモデルの候補)
    private let leadingCount: Int
    private var items: [Item]
    private var stage = Stage.gathering
    /// 探索の候補のすべてに，学習した重みで求めた点数があったか
    private var hasLearned = false
    /// 文がここで終わる見込みを混ぜて比べ直す候補の番号．まだ決めていなければ nil
    private var endContenders: [Int]?
    private var endProbability = 0.0
    /// 入力の全体が 1 語で，語が切れる見込みを足すと 1 番目が替わる候補の番号．文がここで終わる見込みでも同じ候補が 1 番目になれば，それに替える
    private var boundaryChallenger: Int?
    /// 文がここで終わるときに付ける記号．1 語だけの入力では，比べる候補のあとにいちばん続きやすいものを選ぶ(どう は ？)
    private var endMark = SentenceEndMixture.mark
    private let challengerText: String?

    /// - Parameters:
    ///   - current: 今の第 1 候補(メインのモデルの結果)
    ///   - challenger: 読みにそろえた別のモデルの候補．無いか，今の第 1 候補と同じ表記なら比べる候補に足さない
    ///   - endings: 今の第 1 候補の終わりを終助詞のかなにした文(SentenceEnding)．合議の前の選び直しと同じ候補を比べるために足す．無ければ空
    public init(current: Candidate, challenger: Candidate?, endings: [Candidate] = []) {
        items = [Item(candidate: current, entry: .init(models: [], table: 0, search: nil))]
        challengerText = challenger?.text
        if let challenger, challenger.text != current.text {
            items.append(Item(candidate: challenger, entry: .init(models: [], table: 0, search: nil)))
        }
        leadingCount = items.count
        for ending in endings where !items.contains(where: { $0.candidate.text == ending.text }) {
            items.append(Item(candidate: ending, entry: .init(models: [], table: 0, search: nil)))
        }
    }

    /// 1 歩進める．並べ終えたら結果を返す
    /// - Parameters:
    ///   - weights: 点数にかける重み．モデルの重みの数だけ，sources.models を先頭から使う
    ///   - learnedWeights: 探索の候補のすべてに，学習した重みで求めた点数があるときに，weights の代わりに使う重み．モデルの数は weights と同じにする．
    ///     nil ならいつも weights を使う
    ///   - searchCount: 言語モデルを使わない変換の候補を，上から何件まで比べるか
    ///   - promotionMargin: 第 1 候補のかなを漢字にしただけの表記を，点数の差がこの値以内なら前に出す(NotationPromotion)．0 なら出さない
    @MainActor
    public mutating func advance(_ sources: Sources, weights baseWeights: CombinedSelection.Weights, learnedWeights: CombinedSelection.Weights? = nil,
                                 searchCount: Int, promotionMargin: Double = 0) -> Outcome? {
        let weights = hasLearned ? learnedWeights ?? baseWeights : baseWeights
        // 学習した重みを使うときは，今の重みでも 1 番目になりうる候補を採点する(並びは 2 つの重みの 1 番目で決める)
        let alternative: CombinedSelection.Weights? = hasLearned && learnedWeights != nil ? baseWeights : nil
        let models = sources.models.prefix(weights.models.count)
        switch stage {
        case .gathering:
            guard let searched = sources.searchCandidates() else { return nil }
            let compared = searched.prefix(searchCount)
            hasLearned = !compared.isEmpty && compared.allSatisfy { $0.learned != nil }
            for found in compared {
                // 同じ表記がもうあれば，その候補に探索の値だけを入れる(今の第 1 候補と別のモデルの候補を先に採点するため，順は変えない)
                if let index = items.firstIndex(where: { $0.candidate.text == found.candidate.text }) {
                    if items[index].entry.search == nil {
                        items[index].entry.search = found.value
                        items[index].entry.learned = found.learned
                    }
                } else {
                    items.append(Item(candidate: found.candidate, entry: .init(models: [], table: 0, search: found.value, learned: found.learned)))
                }
            }
            for index in items.indices {
                items[index].entry.table = Self.tableScore(items[index].candidate.text, sources)
                items[index].entry.preference = sources.preference(items[index].candidate)
                items[index].entry.readingShare = sources.readingShare(items[index].candidate)
                items[index].entry.models = Array(repeating: nil, count: models.count)
            }
            endProbability = sources.endProbability
            stage = .scoring
        case .scoring:
            let together = models.map(\.scoresTogether)
            if let work = nextEndWork(scoresTogether: together) {
                let texts = work.items.map { items[$0].candidate.text + endMark }
                guard let scores = models[work.model].logProbabilities(of: texts, reading: sources.reading + endMark,
                                                                       leftContext: sources.leftContext) else { return nil }
                for (index, score) in zip(work.items, scores) {
                    items[index].ended.models[work.model] = score
                    items[index].scoredEndModels = work.model + 1
                }
                updateDecision(modelCount: models.count, weights: weights, alternative: alternative, promotionMargin: promotionMargin)
                return nil
            }
            guard let work = nextWork(scoresTogether: together, weights: weights, alternative: alternative, promotionMargin: promotionMargin) else {
                return outcome(weights, alternative: alternative, promotionMargin: promotionMargin)
            }
            // まだ推論が終わっていなければ，同じ所をもう一度呼んでもらう
            guard let scores = models[work.model].logProbabilities(of: work.items.map { items[$0].candidate.text }, reading: sources.reading,
                                                                   leftContext: sources.leftContext) else { return nil }
            for (index, score) in zip(work.items, scores) {
                items[index].entry.models[work.model] = score
                items[index].scoredModels = work.model + 1
                items[index].failed = score == nil
            }
            prepareEnds(sources, modelCount: models.count, weights: weights, alternative: alternative, promotionMargin: promotionMargin)
            updateDecision(modelCount: models.count, weights: weights, alternative: alternative, promotionMargin: promotionMargin)
        }
        return nil
    }

    /// 1 番目になりうる候補を採点し終えたら，文がここで終わるときの点数を求める候補を決める．
    /// 終わる見込みを混ぜても 1 番目を上回れない候補は求めない(ほとんどの文では残る候補が 1 つなので，推論は増えない)
    @MainActor
    private mutating func prepareEnds(_ sources: Sources, modelCount: Int, weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?,
                                      promotionMargin: Double) {
        guard endProbability > 0, endContenders == nil,
              isResolved(modelCount: modelCount, weights: weights, alternative: alternative, promotionMargin: promotionMargin) else { return }
        let totals = CombinedSelection.totals(items.map(\.entry), weights: weights)
        // 文末の点を使うのは，1 番目の終わりが，文を終われない形のときだけ(SentenceEnding)．終われる形どうしの順は変えない
        guard let first = ordered(weights, alternative: alternative, promotionMargin: promotionMargin).first, totals[first] != nil else {
            endContenders = []
            return
        }
        if SentenceEnding.proposal(for: items[first].candidate, reading: sources.reading) == nil {
            // 1 語だけの入力でも，続きのある語の始めの字(運営の 運)の点が高く出るので，語が切れる見込みで 1 番目が替わるときは，文末の点も求めて確かめる
            guard Self.mayReplace(items[first].candidate, reading: sources.reading, among: items.map(\.candidate)) else {
                endContenders = []
                return
            }
            guard items.allSatisfy({ $0.failed || $0.scoredModels >= modelCount }) else { return }
            for index in items.indices {
                items[index].boundary = Double(sources.table.logProbability(ofAny: DefaultSettings.wordBoundaryFollowers, after: sources.tableContext + items[index].candidate.text))
            }
            let best = items.indices.filter { totals[$0] != nil }.max { (totals[$0] ?? 0) + items[$0].boundary < (totals[$1] ?? 0) + items[$1].boundary }
            guard let best, best != first else {
                endContenders = []
                return
            }
            boundaryChallenger = best
            endMark = SentenceEndMixture.likelyMark(after: [first, best].map { (items[$0].candidate.text, totals[$0] ?? 0) }) { mark, text in
                Double(sources.table.logProbability(of: mark, after: sources.tableContext + text, countsEnd: false))
            }
        }
        // 1 番目が文を終われないときは，点の差に関わらず，合議の候補をすべて比べる(合議の前の選び直しと答えが割れないように)．採点が残っていれば待つ
        guard items.allSatisfy({ $0.failed || $0.scoredModels >= modelCount }) else { return }
        let rivals = items.indices.filter { $0 != first && totals[$0] != nil }
        endContenders = rivals.isEmpty ? [] : [first] + rivals
        for index in endContenders ?? [] {
            // 文末の点はモデルの点だけにする(言語モデルの点は，付けない文のものを使う)
            items[index].ended = items[index].entry
            items[index].ended.models = Array(repeating: nil, count: modelCount)
        }
    }

    /// 並びの順の候補．2 つの見込みがそろって 1 番目に選んだ候補には印を付ける．見込みが割れたときは 1 番目が替わらないので，付かない
    private func ranked(_ order: [Int]) -> [Candidate] {
        var candidates = order.map { items[$0].candidate }
        if let boundaryChallenger, order.first == boundaryChallenger { candidates[0].isWordEndChoice = true }
        return candidates
    }

    /// 1 語だけの入力の 1 番目を，語が切れる見込みと文がここで終わる見込みで替えてよいか．
    /// 1 語の名前と，1 語なら漢字で書くと決めてある語(KanjiPreferredWords．稲，最も)は替えない
    private static func mayReplace(_ first: Candidate, reading: String, among candidates: [Candidate]) -> Bool {
        let covers = { (words: [Candidate.Word]) in words.count == 1 && words[0].readingCount == reading.count }
        // 語の並びの無い候補(モデルだけが出したかな)は，ほかの候補が 1 語なら 1 語とみる
        guard first.words.isEmpty ? candidates.contains(where: { covers($0.words) }) : covers(first.words) else { return false }
        return first.words.first?.nameKind == nil && !KanjiPreferredWords.contains(reading: reading, written: first.text)
    }

    /// 文末を付けて採点するもの．残っていなければ nil
    private func nextEndWork(scoresTogether: [Bool]) -> Work? {
        let waiting = (endContenders ?? []).filter { index in
            // 前のモデルで採点できなかった候補は，後ろのモデルでは採点しない
            let done = items[index].scoredEndModels
            return done < scoresTogether.count && (done == 0 || items[index].ended.models[done - 1] != nil)
        }
        guard let model = waiting.map({ items[$0].scoredEndModels }).min() else { return nil }
        let chosen = waiting.filter { items[$0].scoredEndModels == model }
        return Work(model: model, items: scoresTogether[model] ? chosen : Array(chosen.prefix(1)))
    }

    /// 1 番目になりうる候補をすべて採点し終えたか
    private func isResolved(modelCount: Int, weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) -> Bool {
        items[0].scoredModels >= modelCount && !items[0].failed
            && items.prefix(leadingCount).allSatisfy { $0.failed || $0.scoredModels >= modelCount }
            && contenders(modelCount: modelCount, weights: weights, alternative: alternative, promotionMargin: promotionMargin).isEmpty
    }

    /// 次に採点するもの．今の第 1 候補と別のモデルの候補 → 1 番目になりうる候補 → 残りの候補の順に，先頭のモデルから採点する．
    /// 採点するものが残っていなければ nil
    private func nextWork(scoresTogether: [Bool], weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) -> Work? {
        let waiting = items.indices.filter { !items[$0].failed && items[$0].scoredModels < scoresTogether.count }
        let leading = waiting.filter { $0 < leadingCount }
        if !leading.isEmpty { return work(leading, scoresTogether) }
        if decidedFirst == nil {
            let best = contenders(modelCount: scoresTogether.count, weights: weights, alternative: alternative, promotionMargin: promotionMargin)
            if !best.isEmpty { return work(best, scoresTogether) }
        }
        return waiting.isEmpty ? nil : work(waiting, scoresTogether)
    }

    /// 候補のうち，採点の済んだモデルがいちばん少ないものを 1 歩で採点する．まとめて採点できないモデルには，1 歩を短くするため 1 つずつ渡す
    private func work(_ candidates: [Int], _ scoresTogether: [Bool]) -> Work? {
        guard let model = candidates.map({ items[$0].scoredModels }).min() else { return nil }
        let chosen = candidates.filter { items[$0].scoredModels == model }
        return Work(model: model, items: scoresTogether[model] ? chosen : Array(chosen.prefix(1)))
    }

    /// まだ採点し終えていないが，1 番目になりうる候補(上限の高い順)．
    /// 対数確率は 0 以下なので，採点していないモデルの点数を 0 とした値が，その候補の点数の上限になる
    private func contenders(modelCount: Int, weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) -> [Int] {
        let first = contenders(modelCount: modelCount, weights: weights, promotionMargin: promotionMargin)
        guard let alternative else { return first }
        return first + contenders(modelCount: modelCount, weights: alternative, promotionMargin: promotionMargin).filter { !first.contains($0) }
    }

    /// 漢字側に寄せる規則(NotationPromotion)が第 1 候補を替えうるので，上限が最高点より promotionMargin 以内の候補も，採点して決める
    private func contenders(modelCount: Int, weights: CombinedSelection.Weights, promotionMargin: Double) -> [Int] {
        let bounds = CombinedSelection.totals(items.map { item in
            var entry = item.entry
            for model in item.scoredModels..<max(modelCount, item.scoredModels) where !item.failed { entry.models[model] = 0 }
            return entry
        }, weights: weights)
        let complete = items.indices.filter { !items[$0].failed && items[$0].scoredModels >= modelCount }
        let best = complete.compactMap { bounds[$0] }.max()
        let open = items.indices.filter { !items[$0].failed && items[$0].scoredModels < modelCount }
        // 上限が求まらない候補と，重みが負で上限にならないときは，省かない
        guard let best, weights.models.allSatisfy({ $0 >= 0 }) else { return open }
        return open.filter { (bounds[$0] ?? .infinity) >= best - max(promotionMargin, 0) }.sorted { (bounds[$0] ?? .infinity, $1) > (bounds[$1] ?? .infinity, $0) }
    }

    /// 1 番目が決まったら覚える．今の第 1 候補を採点できなかったときは並びを使わないので，決めない
    private mutating func updateDecision(modelCount: Int, weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) {
        guard decidedFirst == nil, isResolved(modelCount: modelCount, weights: weights, alternative: alternative, promotionMargin: promotionMargin),
              endProbability <= 0 || endContenders != nil, nextEndWork(scoresTogether: Array(repeating: true, count: modelCount)) == nil else { return }
        decidedFirst = ranked(ordered(weights, alternative: alternative, promotionMargin: promotionMargin)).first
    }

    /// 言語モデルの文の点数．文の終わりの点は，句点などで終わる候補にだけ足す(文の変換の再ランキングと同じ)
    private static func tableScore(_ text: String, _ sources: Sources) -> Double {
        let ends = text.last.map(DefaultSettings.languageModelSentenceEnds.contains) ?? false
        return Double(sources.table.logProbability(of: text, after: sources.tableContext, countsEnd: ends))
    }

    /// 並び．学習した重みを使うときは，今の重みの並びとの 1 番目の漢字の数で選ぶ(CombinedSelection.order)．
    /// そのあと，かなを漢字に替えただけの表記が僅差なら前に出す(NotationPromotion)
    private func ordered(_ weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) -> [Int] {
        let entries = items.map(\.entry)
        let texts = items.map(\.candidate.text)
        let order = alternative.map { CombinedSelection.order(entries, texts: texts, base: $0, learned: weights) } ?? CombinedSelection.order(entries, weights: weights)
        let promoted = NotationPromotion.promoted(order, totals: CombinedSelection.totals(entries, weights: weights), texts: texts, margin: promotionMargin)
        guard let endContenders, !endContenders.isEmpty else { return promoted }
        let mixed = SentenceEndMixture.reordered(promoted, totals: CombinedSelection.totals(entries, weights: weights), ended: endedTotals(weights), probability: endProbability)
        // 1 語だけの入力では，語が切れる見込みと，文がここで終わる見込みの 2 つが同じ候補を選んだときだけ替える
        if let boundaryChallenger, mixed.first != boundaryChallenger { return promoted }
        return mixed
    }

    /// 文末を付けた文の，足した点数．付けて採点していない候補は nil
    private func endedTotals(_ weights: CombinedSelection.Weights) -> [Double?] {
        // 探索の値の無い候補を埋める値は，付けないときと同じにそろえるため，全部の候補を渡して求める
        let totals = CombinedSelection.totals(items.map { $0.ended.models.isEmpty ? $0.entry : $0.ended }, weights: weights)
        return zip(items, totals).map { $0.ended.models.isEmpty ? nil : $1 }
    }

    private func margin(of first: Candidate?, _ entries: [CombinedSelection.Entry], _ weights: CombinedSelection.Weights, _ alternative: CombinedSelection.Weights?) -> Double? {
        // 2 つの重みのうち，1 番目を選んだほうの点差を見る
        for weights in [weights, alternative].compactMap({ $0 }) {
            let order = CombinedSelection.order(entries, weights: weights), totals = CombinedSelection.totals(entries, weights: weights)
            guard let best = order.first, items[best].candidate.text == first?.text, let total = totals[best] else { continue }
            return order.dropFirst().first.flatMap { totals[$0] }.map { total - $0 } ?? .infinity
        }
        return nil
    }

    private func outcome(_ weights: CombinedSelection.Weights, alternative: CombinedSelection.Weights?, promotionMargin: Double) -> Outcome {
        let entries = items.map(\.entry)
        let totals = CombinedSelection.totals(entries, weights: weights)
        let ranking = ranked(ordered(weights, alternative: alternative, promotionMargin: promotionMargin))
        var arbitration: FirstCandidateArbitration.Scores?
        let current = items[0].entry.models
        if let challengerText, items[0].candidate.text != challengerText,
           let challenger = items.first(where: { $0.candidate.text == challengerText })?.entry.models, current.count >= 2, challenger.count >= 2,
           let currentByMain = current[0], let currentByOther = current[1], let challengerByMain = challenger[0], let challengerByOther = challenger[1] {
            arbitration = .init(currentByMain: currentByMain, challengerByMain: challengerByMain,
                                currentByOther: currentByOther, challengerByOther: challengerByOther)
        }
        let ended = endedTotals(weights)
        let report = items.indices.map { index in
            let item = items[index]
            return CombinedSelectionReport(text: item.candidate.text, models: item.entry.models, table: item.entry.table, search: item.entry.search,
                                           learned: item.entry.learned, readingShare: item.entry.readingShare, total: totals[index], endedTotal: ended[index])
        }
        return Outcome(ranking: ranking, arbitration: arbitration, report: report, margin: margin(of: ranking.first, entries, weights, alternative))
    }
}

/// 点数を足して選ぶときに，候補 1 つに付いた点数(評価の道具用)
public struct CombinedSelectionReport: Sendable, Equatable {
    public var text: String
    /// モデルごとの対数確率(重みと同じ順)．採点できなければ nil
    public var models: [Double?]
    public var table: Double
    public var search: Double?
    /// 学習した重みで求めた点数．選び直していないか，探索の候補に無ければ nil
    public var learned: Double?
    /// 語をその読みで読む割合の点(ReadingShares)
    public var readingShare: Double
    /// 足した点数．採点できなかった候補は nil
    public var total: Double?
    /// 後ろに文末を付けた文の，足した点数．求めなかった候補は nil
    public var endedTotal: Double?

    public init(text: String, models: [Double?], table: Double, search: Double?, learned: Double? = nil, readingShare: Double = 0, total: Double?,
                endedTotal: Double? = nil) {
        self.endedTotal = endedTotal
        self.text = text
        self.models = models
        self.table = table
        self.search = search
        self.learned = learned
        self.readingShare = readingShare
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
