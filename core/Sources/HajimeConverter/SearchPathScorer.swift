import Foundation
import HajimeDomain

/// 経路の探索の中で足す点(大きいほど良い)．エンジンはこの口だけを知り，どの点を足すかは組み立てる側が決める(点数は独立した部品にする)
public protocol PathScorer {
    /// 経路の終わりの数文字(history)のあとに語(nil なら文の終わり)を足したときの点
    mutating func sequenceScore(of word: String?, after history: ScalarHistory, startsSentence: Bool) -> Float
    /// 語そのものの点(読みの前後など)．reading は読み全体，range はその語の読みの位置
    mutating func wordScore(of word: String, reading: [Character], range: Range<Int>, leftClass: Int) -> Float
    /// 履歴として見る文字の数(ScalarHistory.capacity 未満)
    var historyCount: Int { get }
}

/// 何も足さない(辞書のコストと接続のコストだけで探す)
public struct NoPathScorer: PathScorer {
    public init() {}
    public func sequenceScore(of word: String?, after history: ScalarHistory, startsSentence: Bool) -> Float { 0 }
    public func wordScore(of word: String, reading: [Character], range: Range<Int>, leftClass: Int) -> Float { 0 }
    public var historyCount: Int { 0 }
}

/// 自前の探索のデータ(文字 n-gram・語の並び・読みの前後)の点を足す．重みは今のエンジン(DefaultSettings の search… と reading…)と同じ
public struct SearchPathScorer: PathScorer, Sendable {
    public struct Weights: Sendable, Equatable {
        public var bundled: Float
        public var table: Float
        public var readingContext: Double
        public var readingPrior: Double

        public init(bundled: Float, table: Float, readingContext: Double, readingPrior: Double) {
            self.bundled = bundled
            self.table = table
            self.readingContext = readingContext
            self.readingPrior = readingPrior
        }
    }

    let model: SearchLanguageModel
    let languageModel: CharacterNGramModel
    /// 文字の並びの言語モデル(打ち間違いらしい語句の見分けにも使う)
    public var characterModel: CharacterNGramModel { languageModel }
    private let weights: Weights
    /// 読みの前後の点を足す語の左の品詞(内容語．辞書ごとの番号)
    private let contentClasses: [ClosedRange<Int>]
    /// 文の終わりとみなす字．経路の終わりがこれでなければ，文の終わりの点を足さない
    let sentenceEnds: Set<Unicode.Scalar>
    public let historyCount: Int
    /// 調べるときだけ，並べ直しの点を出す
    public var debugPrints = false
    /// 並べ直しの特徴に使う品詞の番号(辞書ごと)
    private let rankingClasses: SentenceRankingClasses
    /// 語をその読みで読む割合と，それに渡す品詞の種類．nil なら足さない
    private let readingShares: (shares: ReadingShares, classes: ShareClasses)?
    var sequences = SequenceScoreCache(count: DefaultSettings.searchScoreCacheCount)
    private var readings = ReadingContextCache()

    /// ReadingShares に渡す品詞の種類(辞書ごとの番号)
    public struct ShareClasses: Sendable, Equatable {
        public var standing: [ClosedRange<Int>]
        public var attaching: [ClosedRange<Int>]
        public var stem: [ClosedRange<Int>]
        public var noun: [ClosedRange<Int>]
        public var host: [ClosedRange<Int>]
        public var function: [ClosedRange<Int>]

        public init(standing: [ClosedRange<Int>], attaching: [ClosedRange<Int>], stem: [ClosedRange<Int>], noun: [ClosedRange<Int>],
                    host: [ClosedRange<Int>], function: [ClosedRange<Int>]) {
            self.standing = standing
            self.attaching = attaching
            self.stem = stem
            self.noun = noun
            self.host = host
            self.function = function
        }
    }

    public init(model: SearchLanguageModel, languageModel: CharacterNGramModel, weights: Weights, contentClasses: [ClosedRange<Int>],
                sentenceEnds: Set<Unicode.Scalar>, rankingClasses: SentenceRankingClasses,
                readingShares: (shares: ReadingShares, classes: ShareClasses)? = nil) {
        self.readingShares = readingShares
        self.rankingClasses = rankingClasses
        self.model = model
        self.languageModel = languageModel
        self.weights = weights
        self.contentClasses = contentClasses
        self.sentenceEnds = sentenceEnds
        historyCount = min(ScalarHistory.capacity - 1, max(model.sequences.order, languageModel.order) - 1)
    }

    public mutating func sequenceScore(of word: String?, after history: ScalarHistory, startsSentence: Bool) -> Float {
        if word == nil, !model.alwaysCountsEnd, !(history.last.map(sentenceEnds.contains) ?? false) { return 0 }
        let scores = model.sequenceScores(of: word, after: history, startsSentence: startsSentence, bundled: languageModel, cache: &sequences)
        return weights.bundled * scores.bundled + weights.table * scores.table
    }

    /// 上位の候補(よい順)を，学習した並べ直しの重み(SearchLanguageModel.ranked)で並べ直す．重みか共起のデータが無ければそのまま返す．
    /// 候補ごとの点の内訳(言語モデル・語の並び・読みの文脈・表記の出やすさ)は，探索の中で足したのと同じ計算を候補の語の並びでやり直して求める(今のエンジンと同じ)
    public mutating func reranked(_ paths: [LatticeConverter.Path], reading: String, context: String) -> [LatticeConverter.Path] {
        guard let values = rankedValues(paths, reading: reading, context: context) else { return paths }
        return paths.indices.sorted { values[$0] != values[$1] ? values[$0] > values[$1] : $0 < $1 }.map { paths[$0] }
    }

    /// 並べ直しの点(大きいほどよい)．paths と同じ順．重みか共起のデータが無ければ nil
    public mutating func rankedValues(_ paths: [LatticeConverter.Path], reading: String, context: String) -> [Float]? {
        guard paths.count > 1, model.ranking != nil, model.pairs != nil else { return nil }
        guard let ranked = model.ranked(rankingCandidates(paths, reading: reading, context: context), reading: reading, classes: rankingClasses) else { return nil }
        if debugPrints {
            for (index, path) in paths.enumerated() {
                print("    候補 \(index): \(path.text)  コスト \(String(format: "%.2f", path.cost))  学習の点 \(String(format: "%.3f", ranked.learned[index]))  新しい点 \(String(format: "%.2f", ranked.values[index]))")
            }
        }
        return ranked.values
    }

    /// 並べ直しの特徴(rankedValues と同じ計算)．paths と同じ順．重みか共起のデータが無ければ nil(学習の材料を書き出すため)
    public mutating func rankingFeatures(_ paths: [LatticeConverter.Path], reading: String, context: String) -> [SentenceRankingFeatures]? {
        guard model.ranking != nil, model.pairs != nil, !paths.isEmpty else { return nil }
        return model.rankingFeatures(of: rankingCandidates(paths, reading: reading, context: context), reading: reading, classes: rankingClasses)
    }

    /// 並べ直す候補(語の並びと探索の点の内訳)．内訳は，探索の中で足したのと同じ計算を候補の語の並びでやり直して求める
    private mutating func rankingCandidates(_ paths: [LatticeConverter.Path], reading: String, context: String) -> [SentenceRankingCandidate] {
        let characters = Array(reading)
        var contextHistory = ScalarHistory()
        let contextScalars = Array(context.unicodeScalars.suffix(historyCount))
        for scalar in contextScalars { contextHistory.append(scalar) }
        var described: [SentenceRankingCandidate] = []
        for path in paths {
            var written: [Unicode.Scalar] = []
            var bundled: Float = 0, table: Float = 0
            var contextScore = 0.0, prior = 0.0
            var words: [SentenceRankingCandidate.Word] = []
            for word in path.words + [nil] as [LatticeConverter.Word?] {
                let scores = sequenceParts(of: word?.surface, written: written, contextHistory: contextHistory, startsWithoutContext: contextScalars.isEmpty)
                bundled += scores.bundled
                table += scores.table
                guard let word else { break }
                written.append(contentsOf: word.surface.unicodeScalars)
                let wordScores = model.wordScores(of: word.surface, reading: characters, range: word.range,
                                                  isContent: contentClasses.contains { $0.contains(word.leftClass) }, cache: &readings)
                contextScore += wordScores.context
                prior += wordScores.prior
                words.append(.init(surface: word.surface, range: word.range, leftClass: word.leftClass, rightClass: word.rightClass, value: -word.cost))
            }
            described.append(SentenceRankingCandidate(text: path.text, words: words, total: -path.cost + share(of: path, reading: characters), bundled: bundled, table: table,
                                                      context: Float(contextScore), prior: Float(prior), connection: -path.meaningCost))
        }
        return described
    }

    /// 1 語だけの入力の選び直し(「つくる」が「作」に，「まなぶ」が「学」にならないように)．
    /// 経路の点は 1 語だけの入力を 2 語に分けることがあるので，1 語だけの入力かどうかは，経路の点を足さない候補(plain．辞書のコストと接続だけ)を
    /// 「辞書の値 + 言語モデルの点」で並べたときの 1 番目が 1 語かで決める．1 語なら，plain を「辞書の値 + 弱めた言語モデルの点 + 候補のすぐあとで句が終わる見込み」で並べ直して返す．
    /// 1 語だけの入力でなければ nil(経路の点を足した候補をそのまま使う)
    public func singleWordChoice(searched: [LatticeConverter.Path], plain: [LatticeConverter.Path], context: String,
                                 weights: (languageModel: Float, singleWord: Float, phraseEnd: Float), phraseEnds: [Character]) -> [LatticeConverter.Path]? {
        singleWordValues(searched: searched, plain: plain, context: context, weights: weights, phraseEnds: phraseEnds)?.map(\.path)
    }

    /// singleWordChoice と同じ並びを，選び直しの点(大きいほどよい)と組にして返す
    public func singleWordValues(searched: [LatticeConverter.Path], plain: [LatticeConverter.Path], context: String,
                                 weights: (languageModel: Float, singleWord: Float, phraseEnd: Float),
                                 phraseEnds: [Character]) -> [(path: LatticeConverter.Path, value: Float)]? {
        guard searched.contains(where: { $0.words.count == 1 }), plain.count > 1 else { return nil }
        let sentenceEnds = DefaultSettings.languageModelSentenceEnds
        func sentence(_ text: String) -> (score: Float, ends: Bool) {
            let ends = text.last.map(sentenceEnds.contains) ?? false
            return (languageModel.logProbability(of: text, after: context, countsEnd: ends), ends)
        }
        let detected = plain.max { -$0.cost + weights.languageModel * sentence($0.text).score < -$1.cost + weights.languageModel * sentence($1.text).score }
        guard let detected, detected.words.count == 1 else { return nil }
        let scored = plain.map { path -> (path: LatticeConverter.Path, value: Float) in
            let (score, ends) = sentence(path.text)
            var value = -path.cost + weights.singleWord * score
            if !ends { value += weights.phraseEnd * languageModel.logProbability(ofAny: phraseEnds, after: context + path.text) }
            return (path, value)
        }
        if debugPrints {
            for item in scored { print("    1 語の選び直し: \(item.path.text)  コスト \(String(format: "%.2f", item.path.cost))  点 \(String(format: "%.2f", item.value))  語 \(item.path.words.count)") }
        }
        return scored.enumerated().sorted { $0.element.value != $1.element.value ? $0.element.value > $1.element.value : $0.offset < $1.offset }.map(\.element)
    }

    /// preferringKanjiWord と同じ決まりを，一覧の候補に当てる(学習した語とユーザー辞書の語は替えない)
    public func preferringKanjiWord(_ candidates: [ConvertedCandidate]) -> [ConvertedCandidate] {
        guard let first = candidates.first, first.words.count == 1, let kana = first.words.first, EmojiRelevance.isHiragana(first.text),
              !kana.isLearned, !kana.isFromUserDictionary else { return candidates }
        let kanaLikelihood = model.spellingLikelihood(of: first.text, ruby: kana.ruby)
        let hiragana = KanaWidth.hiragana(from: kana.ruby)
        let index = candidates.firstIndex { candidate in
            guard candidate.words.count == 1, let word = candidate.words.first, word.ruby == kana.ruby, EmojiRelevance.containsKanji(candidate.text) else { return false }
            if let kanaLikelihood, let likelihood = model.spellingLikelihood(of: candidate.text, ruby: kana.ruby) {
                return word.leftClass == kana.leftClass && likelihood >= kanaLikelihood
            }
            return KanjiPreferredWords.contains(reading: hiragana, written: candidate.text)
        }
        guard let index else { return candidates }
        var result = candidates
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    /// 1 番目がひらがなだけの 1 語のとき(「まつ」「つらい」)，同じ読みで同じ品詞の漢字の語が，実際の文で同じかそれ以上によく書かれる表記なら，
    /// それを 1 番目にする(待つ，辛い)．どちらがよく書かれるかは読みの文脈のデータで決め，データが無いか知らない書き方なら，
    /// 漢字とかなの書き方の方針の一覧(KanjiPreferredWords)にある漢字の語を前に出す(今のエンジンと同じ決まり)
    public func preferringKanjiWord(_ paths: [LatticeConverter.Path], reading: String) -> [LatticeConverter.Path] {
        guard let first = paths.first, first.words.count == 1, let kana = first.words.first, EmojiRelevance.isHiragana(first.text) else { return paths }
        let ruby = String(String.UnicodeScalarView(reading.unicodeScalars.map { scalar in
            (0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
        }))
        let kanaLikelihood = model.spellingLikelihood(of: first.text, ruby: ruby)
        let hiragana = KanaWidth.hiragana(from: ruby)
        let index = paths.firstIndex { path in
            guard path.words.count == 1, let word = path.words.first, word.range == kana.range, EmojiRelevance.containsKanji(path.text) else { return false }
            if let kanaLikelihood, let likelihood = model.spellingLikelihood(of: path.text, ruby: ruby) {
                return word.leftClass == kana.leftClass && likelihood >= kanaLikelihood
            }
            return KanjiPreferredWords.contains(reading: hiragana, written: path.text)
        }
        guard let index else { return paths }
        var result = paths
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    /// 語をその読みで読む割合の点(今のエンジンの選び直しと同じく，1 語で立つ体言は数えない)
    private func share(of path: LatticeConverter.Path, reading: [Character]) -> Float {
        guard let readingShares else { return 0 }
        let classes = readingShares.classes
        func inside(_ ranges: [ClosedRange<Int>], _ value: Int) -> Bool { ranges.contains { $0.contains(value) } }
        let words = path.words.map { word -> ReadingShares.Word in
            let ruby = String(String.UnicodeScalarView(String(reading[word.range]).unicodeScalars.map { scalar in
                (0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
            }))
            let kind: ReadingShares.Word.Kind = inside(classes.standing, word.leftClass) ? .standing : inside(classes.attaching, word.leftClass) ? .attaching
                : inside(classes.stem, word.leftClass) ? .stem : .other
            return .init(surface: word.surface, ruby: ruby, kind: kind, holdsNext: inside(classes.host, word.rightClass),
                         joinsPrevious: inside(classes.noun, word.leftClass), startsWithFunctionWord: inside(classes.function, word.leftClass))
        }
        return Float(readingShares.shares.score(of: words, includesStanding: false, preceding: nil))
    }

    /// 書いた字(written)のあとに語(nil なら文の終わり)を足したときの，重みを掛ける前の点(探索の中と同じ履歴の作り方)
    private mutating func sequenceParts(of word: String?, written: [Unicode.Scalar], contextHistory: ScalarHistory,
                                        startsWithoutContext: Bool) -> (bundled: Float, table: Float) {
        let isWhole = written.count <= historyCount
        var recent = isWhole ? contextHistory : ScalarHistory()
        for scalar in written.suffix(historyCount) { recent.append(scalar) }
        recent.keep(last: historyCount)
        if word == nil, !model.alwaysCountsEnd, !(recent.last.map(sentenceEnds.contains) ?? false) { return (0, 0) }
        return model.sequenceScores(of: word, after: recent, startsSentence: isWhole && startsWithoutContext, bundled: languageModel, cache: &sequences)
    }

    public mutating func wordScore(of word: String, reading: [Character], range: Range<Int>, leftClass: Int) -> Float {
        guard model.readingContext != nil else { return 0 }
        let isContent = contentClasses.contains { $0.contains(leftClass) }
        guard isContent || model.wordSplits != nil else { return 0 }
        let scores = model.wordScores(of: word, reading: reading, range: range, isContent: isContent, cache: &readings)
        return Float(weights.readingContext * scores.context + weights.readingPrior * scores.prior)
    }
}

/// 調べ用: 包んだ部品の呼ばれた回数とかかった時間を数える
public struct TimedPathScorer<Base: PathScorer>: PathScorer {
    public var base: Base
    public private(set) var sequenceCalls = 0
    public private(set) var wordCalls = 0
    public private(set) var sequenceTime: Duration = .zero
    public private(set) var wordTime: Duration = .zero
    private let clock = ContinuousClock()

    public init(_ base: Base) { self.base = base }

    public mutating func sequenceScore(of word: String?, after history: ScalarHistory, startsSentence: Bool) -> Float {
        let began = clock.now
        defer { sequenceCalls += 1; sequenceTime += clock.now - began }
        return base.sequenceScore(of: word, after: history, startsSentence: startsSentence)
    }

    public mutating func wordScore(of word: String, reading: [Character], range: Range<Int>, leftClass: Int) -> Float {
        let began = clock.now
        defer { wordCalls += 1; wordTime += clock.now - began }
        return base.wordScore(of: word, reading: reading, range: range, leftClass: leftClass)
    }

    public var historyCount: Int { base.historyCount }
}
