import HajimeDomain

/// 読み全体を変換して候補の一覧を作る: 探索(探索のデータの点を経路の中で足す) → 並べ直し → 1 語だけの入力の選び直し → 一覧の組み立て
public struct WholeConversion: Sendable {
    public struct Settings: Sendable {
        /// 格子の語ごとに残す状態の数
        public var beamWidth: Int
        /// 1 語だけの入力の選び直しの重み(言語モデル・弱めた言語モデル・句の終わり)と，句の終わりの字
        public var singleWord: (languageModel: Float, singleWord: Float, phraseEnd: Float)
        public var phraseEnds: [Character]

        public init(beamWidth: Int, singleWord: (languageModel: Float, singleWord: Float, phraseEnd: Float), phraseEnds: [Character]) {
            self.beamWidth = beamWidth
            self.singleWord = singleWord
            self.phraseEnds = phraseEnds
        }
    }

    public let converter: LatticeConverter
    public let assembly: CandidateAssembly
    public let settings: Settings
    /// 読み全体を決まった書き方に直す候補(nil なら出さない)
    public let special: SpecialCandidates?

    public init(converter: LatticeConverter, assembly: CandidateAssembly, settings: Settings, special: SpecialCandidates? = nil) {
        self.converter = converter
        self.assembly = assembly
        self.settings = settings
        self.special = special
    }

    /// 探索のデータの点を足して変換する
    public func convert(_ reading: String, context: String, scorer: inout SearchPathScorer, extra: ExtraWords = .empty) -> ConversionResult {
        let paths = converter.bestPaths(for: reading, context: context, scorer: &scorer, beamWidth: settings.beamWidth, extra: extra)
        let values = scorer.rankedValues(paths, reading: reading, context: context) ?? paths.map { -$0.cost }
        var sentences = Array(zip(paths, values)).map { (path: $0.0, value: $0.1) }
        // 1 語だけの入力は，経路の点を足さない候補で選び直す
        if paths.contains(where: { $0.words.count == 1 }) {
            var plainScorer = NoPathScorer()
            let plain = converter.bestPaths(for: reading, context: context, scorer: &plainScorer, beamWidth: settings.beamWidth, extra: extra)
            if let single = scorer.singleWordValues(searched: paths, plain: plain, context: context, weights: settings.singleWord, phraseEnds: settings.phraseEnds) {
                sentences = single
            }
        }
        return assembly.assemble(reading: reading, sentences: sentences, paths: paths, clauseLength: converter.firstClauseLength,
                                 startWords: converter.wordsFromStart(of: reading, extra: extra), special: special?.candidates(for: reading) ?? [])
    }

    /// convert と同じ探索で見つけた，並べ直す前の上位の候補と，その並べ直しの特徴(学習の材料を書き出すため)．重みか共起のデータが無ければ nil
    public func rankingSamples(_ reading: String, context: String, scorer: inout SearchPathScorer,
                               extra: ExtraWords = .empty) -> [(path: LatticeConverter.Path, features: SentenceRankingFeatures)]? {
        let paths = converter.bestPaths(for: reading, context: context, scorer: &scorer, beamWidth: settings.beamWidth, extra: extra)
        guard let features = scorer.rankingFeatures(paths, reading: reading, context: context) else { return nil }
        return Array(zip(paths, features)).map { (path: $0.0, features: $0.1) }
    }

    /// 探索で残す経路を count 本に広げ，文全体の候補を値のよい順に返す(仲裁役が一覧より広く比べるため．書き方は直さない)
    public func sentences(_ reading: String, context: String, scorer: inout SearchPathScorer, extra: ExtraWords = .empty, count: Int) -> [ConvertedCandidate] {
        let paths = converter.bestPaths(for: reading, context: context, scorer: &scorer, beamWidth: settings.beamWidth, variants: count, count: count, extra: extra)
        let values = scorer.rankedValues(paths, reading: reading, context: context) ?? paths.map { -$0.cost }
        return assembly.sentences(reading: reading, sentences: Array(zip(paths, values)).map { (path: $0.0, value: $0.1) })
    }

    /// 辞書のコストと接続のコストだけで変換する
    public func convert(_ reading: String, context: String, extra: ExtraWords = .empty) -> ConversionResult {
        var scorer = NoPathScorer()
        let paths = converter.bestPaths(for: reading, context: context, scorer: &scorer, beamWidth: settings.beamWidth, extra: extra)
        return assembly.assemble(reading: reading, sentences: paths.map { (path: $0, value: -$0.cost) }, paths: paths,
                                 clauseLength: converter.firstClauseLength, startWords: converter.wordsFromStart(of: reading, extra: extra),
                                 special: special?.candidates(for: reading) ?? [])
    }
}
