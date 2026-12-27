import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 自作のエンジンの打ち間違いの訂正(R-02)．nihongoKit を自作の推論エンジンで動かし，読みの言語モデルとして使う(azooKey の fork を使わない)．
///
/// 候補は 3 つの道で集め，同じ物差し(読みの言語モデルの点 − 打ち間違いの手間)で比べる:
/// 1. 1 か所の打ち間違いを全部試し，変わったところの前後の変換のもっともらしさ(自作の変換器の最短の経路)で絞る(KeyEditSearch)
/// 2. 同じく全部試したものを，打ったままの読みを 1 回推論した分布で絞る．モデルがどこで驚き，直すとどれほど驚かなくなるかで選ぶ
///    (辞書の変換では見分けにくい，語の続き方の誤りを拾う)
/// 3. 変換で語にならずかなのまま残った部分のかなを変える(KanaEditSearch．言い違い・書き違い)
/// 1 か所を直すと打ったままよりよくなる候補があれば，それにもう 1 か所の打ち間違いを試す(2 か所の打ち間違い)．
/// 絞った候補だけを推論して採点する(NihongoKitReadingModel．直したところの近くだけを推論し直す)．
/// 採点のときに，読みのあとに句読点が来る確率(終わりらしさ)も一緒に求め，左の文脈があれば文脈を使わない点も付ける．
///
/// 打鍵を待たせないよう，入力を処理するメインスレッドとは別のこのアクターで求め，取り消されたら途中でやめる．
/// 推論の文脈は仲裁役(NihongoKitScorer)とは別に持つ(モデルのファイルはどちらも写像して読むので，重みの分のメモリは増えない)．学習はしない
public actor NihongoKitTypoService: TypoCorrecting {
    private let model: NihongoKitReadingModel
    private let converter: LatticeConverter
    private let marks: PartOfSpeechMarks

    /// - Parameters:
    ///   - file: nihongoKit の GGUF
    ///   - converter: 自作のエンジンの変換器(辞書を読むだけの写し．候補を絞るもっともらしさと，語にならない部分を求める)
    ///   - marks: 辞書の品詞の印(助詞・助動詞を見分ける)
    init(file: URL, converter: LatticeConverter, marks: PartOfSpeechMarks) throws {
        model = try NihongoKitReadingModel(file: file)
        self.converter = converter
        self.marks = marks
    }

    /// 自作のエンジンの辞書と品詞の表で作る．モデルを読めなければ投げる
    @MainActor
    public init(file: URL, engine: HajimeConverterEngine) throws {
        try self.init(file: file, converter: engine.whole.converter, marks: engine.marks)
    }

    /// 末尾の打ちかけのローマ字は，続きうるかなの確率の和で読みの確率を求める(NihongoKitReadingModel)
    public nonisolated var scoresPendingRomaji: Bool { true }

    /// 求めているあいだに呼んだ側が取り消したら(次のキーが来た，Space で待ちきれなかった)，途中でやめて空を返す．
    /// 求め終わった並びの候補は覚えておき，次に同じ並びを求めるときに使う
    public func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]] {
        var result: [String: [ReadingCorrection]] = [:]
        var previous = lastSearchedKeys
        for key in keys where !key.isEmpty {
            guard !Task.isCancelled else { return [:] }
            // 前に見直した部分は探し直さない(打っているあいだは新しく打った数文字だけを試すので速い)
            let from = KeyEditSearch.searchStart(keys: key, previous: previous)
            // 取り消したあとの結果は使わず，探した位置も進めない(次に同じキーで探し直す)
            guard let found = corrections(forKey: key, from: from, leftContext: leftContext) else { return [:] }
            previous = key
            lastSearchedKeys = key
            result[key] = found
        }
        return result
    }

    /// corrections と同じ並びを同じ順に求めて覚えておく．探した位置(lastSearchedKeys)は進めないので，
    /// あとで corrections を呼んだときの結果は，前もって求めなかったときと同じになる
    public func prefetch(forKeys keys: [String], leftContext: String?) async {
        var previous = lastSearchedKeys
        for key in keys where !key.isEmpty {
            guard !Task.isCancelled else { return }
            let from = KeyEditSearch.searchStart(keys: key, previous: previous)
            guard corrections(forKey: key, from: from, leftContext: leftContext) != nil else { return }
            previous = key
        }
    }

    /// 前の文で覚えたことと，推論のキャッシュを捨てる．評価の道具だけが文ごとに呼ぶ
    public func forgetPreviousInference() {
        lastSearchedKeys = nil
        memoized = [:]
        plausibilityCache = [:]
        model.forget()
    }

    /// 前に 1 か所の打ち間違いを探したキーの並び(見直しで求め終えたもの)
    private var lastSearchedKeys: String?

    private struct MemoKey: Hashable {
        var keys: String
        var leftContext: String?
        var from: Int
    }

    private var memoized: [MemoKey: [ReadingCorrection]] = [:]

    /// 1 つの並びの訂正の候補．取り消されたら nil
    private func corrections(forKey key: String, from: Int, leftContext: String?) -> [ReadingCorrection]? {
        let memoKey = MemoKey(keys: key, leftContext: leftContext, from: from)
        if let memoized = memoized[memoKey] { return memoized }
        let head = NihongoKitReadingModel.head(leftContext: leftContext)
        let reference = model.reference(typedKeys: key, head: head)
        let edits = keyEdits(of: key, from: from, reference: reference)
        guard !Task.isCancelled else { return nil }
        let kanaEdits = rankedKanaEdits(ofKeys: key, reference: reference)
        guard !Task.isCancelled else { return nil }
        // 読みの点と，一緒に求めた終わりらしさ(キーの並びごと)
        var scored: [String: NihongoKitReadingModel.Score] = [:]
        func likelihoods(_ keys: [String]) -> [Double?] {
            let scores = model.scores(forKeys: keys, head: head, reference: reference, shouldStop: { Task.isCancelled })
            for (key, score) in zip(keys, scores) { scored[key] = score }
            return scores.map { $0?.likelihood }
        }
        let singleCorrections = KeyEditSearch.scoredCorrections(of: key, ranked: edits, languageModel: likelihoods)
        guard !Task.isCancelled else { return nil }
        let keyCorrections = singleCorrections + secondEdits(of: singleCorrections, typedKeys: key, from: from, languageModel: likelihoods)
        guard !Task.isCancelled else { return nil }
        let kanaCorrections = KanaEditSearch.scoredCorrections(ranked: kanaEdits, languageModel: likelihoods)
        guard !Task.isCancelled else { return nil }
        // 読みがそこで終わる確率(次に句読点が来る確率の和)．採点のときに一緒に求めてあるので推論を足さない
        let merged = KeyEditSearch.merge(keyCorrections, kanaCorrections).map { correction in
            var correction = correction
            correction.endScore = scored[correction.keys]?.clauseEnd
            return correction
        }
        let result = withContextFreeScores(merged, leftContext: leftContext)
        guard !Task.isCancelled else { return nil }
        if memoized.count >= DefaultSettings.maximumMemoizedCorrections { memoized.removeAll() }
        memoized[memoKey] = result
        return result
    }

    /// 1 か所の打ち間違いの候補．全部試したものを，変換のもっともらしさで絞ったもの(KeyEditSearch.rankedEdits と同じ値)に，
    /// 打ったままの読みのモデルの分布で絞ったものを足す(同じキーの並びは 1 つ)
    private func keyEdits(of key: String, from: Int, reference: NihongoKitReadingModel.Reference?) -> [KeyEditSearch.Edit] {
        let original = KeyEditSearch.rawReading(of: key)
        guard !original.isEmpty else { return [] }
        let all = KeyEditSearch.edits(of: key, from: from)
        // 変換のもっともらしさの差から手間を引く(KeyEditSearch.rankedEdits と同じ)
        let local = all.map { ($0, KeyEditSearch.localGain(of: $0.reading, over: original, plausibility: plausibility(of:))) }
        let ranked = Self.best(local, costScale: 1, limit: DefaultSettings.typoConverterCandidateCount)
        guard !Task.isCancelled, let reference else { return ranked }
        let chosen = Set(ranked.map(\.keys))
        let gains = model.guidedGains(edited: all.map(\.reading), reference: reference)
        let rest = zip(all, gains).filter { !chosen.contains($0.0.keys) }
        let guided = Self.best(Array(rest), costScale: DefaultSettings.keyEditCostScale, limit: DefaultSettings.typoModelGuidedCandidateCount)
        // 変換で選んだ候補のうち，違い始めるところでモデルがずっと驚くもの(直すと読みが悪くなる)は採点しない
        let gain = Dictionary(zip(all.map(\.keys), gains), uniquingKeysWith: { first, _ in first })
        return ranked.filter { (gain[$0.keys] ?? 0) >= Self.hopelessGain } + guided
    }

    /// 違い始めるトークンの確率の差がこれより小さい候補は，採点しても打ったままに届かない
    private static let hopelessGain = DefaultSettings.typoHopelessFirstTokenGain

    /// 見込みから手間(× costScale)を引いた値の高い順に limit 件．同じ値はキーの並びの順．
    /// モデルの分布の見込みは言語モデルの点と同じ尺度なので，採点と同じ倍率(keyEditCostScale)で手間を引く
    private static func best(_ valued: [(KeyEditSearch.Edit, Double)], costScale: Double, limit: Int) -> [KeyEditSearch.Edit] {
        var scored: [(edit: KeyEditSearch.Edit, value: Double)] = []
        for (edit, value) in valued { scored.append((edit, value - edit.cost * costScale)) }
        scored.sort { $0.value != $1.value ? $0.value > $1.value : $0.edit.keys < $1.edit.keys }
        return scored.prefix(limit).map(\.edit)
    }

    /// 2 か所の打ち間違い．1 か所を直した候補のうち点数の高いもの(DefaultSettings.typoSecondEditSeedCount 件)に，
    /// もう 1 か所の打ち間違いを全部試し，変換のもっともらしさで絞って(typoSecondEditCandidateCount 件)採点する．手間は 2 か所の和
    private func secondEdits(of corrections: [ReadingCorrection], typedKeys: String, from: Int,
                             languageModel: ([String]) -> [Double?]) -> [ReadingCorrection] {
        // 元にするのは，手間を引いても打ったままより点の高い候補だけ(1 か所を直すと読みがよくなるもの)．
        // 打ち間違いの無い文では，ほとんどの候補が打ったままに届かないので，2 か所目は探さない
        let typed = corrections.first(where: \.isUnchanged)?.score ?? -.infinity
        let seeds = corrections.filter { !$0.isUnchanged && $0.score > typed }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.keys < $1.keys }.prefix(DefaultSettings.typoSecondEditSeedCount)
        var candidates: [(keys: String, reading: String, cost: Double)] = []
        var seen = Set(corrections.map(\.keys))
        for seed in seeds {
            guard !Task.isCancelled else { return [] }
            let ranked = KeyEditSearch.rankedEdits(of: seed.keys, from: from, limit: DefaultSettings.typoSecondEditCandidateCount, plausibility: plausibility(of:))
            for edit in ranked where edit.keys != typedKeys && seen.insert(edit.keys).inserted {
                candidates.append((edit.keys, edit.reading, seed.cost + edit.cost * DefaultSettings.keyEditCostScale))
            }
        }
        guard !candidates.isEmpty else { return [] }
        let scores = languageModel(candidates.map(\.keys))
        return zip(candidates, scores).compactMap { candidate, score in
            score.map { ReadingCorrection(keys: candidate.keys, reading: KanaWidth.katakana(from: candidate.reading), score: $0 - candidate.cost, cost: candidate.cost) }
        }
    }

    /// かなの単位の訂正の候補を絞る(KanaEditSearch.rankedEdits)．読みにかなにならない英字が残るときは探さない
    /// 違い始めるところでモデルがずっと驚くもの(hopelessGain)は除く
    private func rankedKanaEdits(ofKeys keys: String, reference: NihongoKitReadingModel.Reference?) -> [KanaEditSearch.RankedEdit] {
        let reading = KeyEditSearch.rawReading(of: keys)
        guard !reading.isEmpty, !reading.contains(where: \.isASCII) else { return [] }
        let ranked = KanaEditSearch.rankedEdits(
            of: reading,
            in: unconvertedSpans(of: reading),
            plausibility: plausibility(of:),
            unconverted: { self.unconvertedSpans(of: $0, minimumLength: 1) }
        )
        guard let reference, !ranked.isEmpty else { return ranked }
        let gains = model.guidedGains(edited: ranked.map(\.edit.reading), reference: reference)
        return zip(ranked, gains).filter { $0.1 >= Self.hopelessGain }.map(\.0)
    }

    // MARK: - 採点

    private func likelihoods(forKeys keys: [String], head: String) -> [Double?] {
        model.scores(forKeys: keys, head: head, reference: nil, shouldStop: { Task.isCancelled }).map { $0?.likelihood }
    }

    /// 左の文脈があるとき，打ったままと点数の高い候補(DefaultSettings.contextFreeCandidateCount 件)に，文脈を使わない点数を付ける．文脈が無ければ何もしない
    private func withContextFreeScores(_ corrections: [ReadingCorrection], leftContext: String?) -> [ReadingCorrection] {
        guard let leftContext, !leftContext.isEmpty, !Task.isCancelled else { return corrections }
        let top = corrections.filter { !$0.isUnchanged }.sorted { $0.score > $1.score }.prefix(DefaultSettings.contextFreeCandidateCount)
        let targets = corrections.filter(\.isUnchanged).prefix(1) + top
        guard targets.count > 1 else { return corrections }
        let scores = likelihoods(forKeys: targets.map(\.keys), head: NihongoKitReadingModel.head(leftContext: nil))
        var free: [String: Double] = [:]
        for (target, score) in zip(targets, scores) {
            if let score { free[target.keys] = score - target.cost }
        }
        return corrections.map { correction in
            var correction = correction
            correction.contextFreeScore = free[correction.keys]
            return correction
        }
    }

    // MARK: - 変換のもっともらしさ(自作の変換器)

    /// 読みを変換したときのもっともらしさ(最短の経路のコストの符号を変えたもの)．読みごとに覚えておく
    private var plausibilityCache: [String: Double] = [:]

    private func plausibility(of reading: String) -> Double {
        if let cached = plausibilityCache[reading] { return cached }
        // 取り消されたら変換せずにすぐ返す(覚えない)．残りの候補の計算を速く終わらせるため
        guard !Task.isCancelled else { return -.infinity }
        let value = converter.bestPath(for: reading).map { Double(-$0.cost) } ?? -.infinity
        if plausibilityCache.count > DefaultSettings.maximumPlausibilityCacheEntries { plausibilityCache.removeAll() }
        plausibilityCache[reading] = value
        return value
    }

    /// 読みを変換したとき，語にならずかなのまま残った部分(助詞・助動詞は除く)
    private func unconvertedSpans(of reading: String, minimumLength: Int = DefaultSettings.minimumUnconvertedSpanLength) -> [Range<Int>] {
        guard !Task.isCancelled, let path = converter.bestPath(for: reading) else { return [] }
        let scalars = Array(reading.unicodeScalars)
        var spans: [Range<Int>] = []
        for word in path.words {
            let ruby = String(String.UnicodeScalarView(scalars[word.range]))
            guard !marks.isFunctionWord(word.leftClass), word.surface == KanaWidth.hiragana(from: ruby) else { continue }
            if let last = spans.last, last.upperBound == word.range.lowerBound {
                spans[spans.count - 1] = last.lowerBound..<word.range.upperBound
            } else {
                spans.append(word.range)
            }
        }
        return spans.filter { $0.count >= minimumLength }
    }
}
