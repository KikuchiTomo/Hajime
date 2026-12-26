import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 自作のかな漢字変換のエンジン(azooKey の fork を使わない)．辞書(HJCD)は読むだけの 1 つの写しを，すべてのセッションで使う．
/// 探索のデータは起動のあとで裏で読み，読み終えたら次の変換から使う(それまでは辞書のコストと接続のコストだけで変換する)
@MainActor
public final class HajimeConverterEngine {
    let whole: WholeConversion
    let writing: CandidateWriting
    private let scorers = ScorerBox()
    private let readingShares: ReadingShares?
    /// 入力の最初の動詞などを漢字で書くか(書き方の決まりの「文の頭」．今のエンジンと同じ)
    public var writesLeadingVerbInKanji = true
    public var onModelLoadFailure: ((_ model: String, _ reason: String) -> Void)?
    public var onFusionActivity: (() -> Void)?

    /// - Parameters:
    ///   - dictionaryFile: 辞書(HJCD)
    ///   - readingShares: 語をその読みで読む割合のデータ(上位の候補の並べ直しで足す)
    public init(dictionaryFile: URL, readingShares: ReadingShares?) throws {
        let dictionary = try ConverterDictionary(contentsOf: dictionaryFile)
        var settings = LatticeConverter.Settings(
            beginClass: DefaultSettings.converterBeginClass, endClass: DefaultSettings.converterEndClass,
            unknownClass: DefaultSettings.converterUnknownClass, unknownCost: DefaultSettings.converterUnknownCost,
            maximumWordsPerSpan: DefaultSettings.converterMaximumWordsPerSpan,
            clauses: .init(attachingClasses: DefaultSettings.converterAttachingClasses, suffixClasses: DefaultSettings.converterSuffixClasses,
                           prefixClasses: DefaultSettings.converterPrefixClasses, noMeaning: DefaultSettings.converterNoMeaning))
        settings.stateCostMargin = DefaultSettings.converterStateCostMargin
        settings.maximumStatesPerPosition = DefaultSettings.converterMaximumStatesPerPosition
        settings.addsEndConnection = DefaultSettings.converterAddsEndConnection
        whole = WholeConversion(converter: LatticeConverter(dictionary: dictionary, settings: settings),
                                assembly: CandidateAssembly(settings: .standard),
                                settings: .init(beamWidth: DefaultSettings.converterBeamWidth,
                                                singleWord: (DefaultSettings.languageModelWeight, DefaultSettings.singleWordLanguageModelWeight,
                                                             DefaultSettings.singleWordPhraseEndWeight),
                                                phraseEnds: DefaultSettings.singleWordPhraseEnds))
        writing = CandidateWriting(contentClasses: DefaultSettings.converterContentWordClasses, limit: DefaultSettings.maximumRewriteMemoEntries)
        self.readingShares = readingShares
    }

    /// 探索のデータを使う変換に切り替える(次の変換から)
    public nonisolated func useSearchTables(_ tables: SearchTables) {
        scorers.set(SearchPathScorer.standard(model: tables.model, languageModel: tables.languageModel, readingShares: readingShares))
    }

    /// 今の探索のデータの点の部品(セッションが写して使う)．無ければ nil
    nonisolated var scorer: SearchPathScorer? { scorers.get() }

    /// 探索のデータを使う変換になっているか
    public nonisolated var hasSearchTables: Bool { scorers.get() != nil }

    /// 組み立てのときに入れた探索のデータを，確かめて(記録があればハッシュは求めずに)裏で読んで切り替える．
    /// 入れていなければ(notInstalled)何もせず，completion も呼ばない
    public func loadSearchTablesInBackground(at directory: URL, records: (any VerificationRecordStoring)?, appVersion: String,
                                             completion: @escaping @Sendable (SearchTables.LoadError) -> Void = { _ in }) {
        Task {
            let result = await Self.loadSearchTables(at: directory, records: records, appVersion: appVersion)
            switch result {
            case .success(let tables): useSearchTables(tables)
            case .failure(let error): if error != .notInstalled { completion(error) }
            }
        }
    }

    @concurrent
    private nonisolated static func loadSearchTables(at directory: URL, records: (any VerificationRecordStoring)?,
                                                      appVersion: String) async -> Result<SearchTables, SearchTables.LoadError> {
        StartupResources.verifiedSearchTables(at: directory, records: records, appVersion: appVersion)
    }

    public func makeSession() -> any KanaKanjiConverting & CandidateScoring & CandidateFusing {
        HajimeConverterSession(engine: self)
    }

    /// 設定を当てる(学習・ユーザー辞書はまだ持たない)
    public func apply(_ settings: Settings) {}

    public func setLinkedDictionaryEntries(_ entries: [UserDictionaryEntry]) {}

    public func warmUp() {}

    public func flushLearning() {}

    public func flushLearningBeforeExit(within limit: Duration) -> Bool { true }

    public func resetLearning() {}

    /// AI のモデルはまだ持たない
    public var modelStatuses: LanguageModelStatuses { .init(main: .missing, second: .missing) }

    public var automaticJinenModel: JinenModelChoice? { nil }
}

/// 探索のデータの点の部品の入れ物．裏で読み終えたスレッドが入れ，変換のたびに読む
private final class ScorerBox: @unchecked Sendable {
    // @unchecked Sendable: 中身は NSLock で守る(入れるのは裏のスレッド，読むのはメインのスレッド)
    private let lock = NSLock()
    private var scorer: SearchPathScorer?

    func set(_ scorer: SearchPathScorer) { lock.withLock { self.scorer = scorer } }

    func get() -> SearchPathScorer? { lock.withLock { scorer } }
}

extension SearchPathScorer {
    /// 既定の重みと品詞の範囲で作る(アプリと評価の道具で同じ値)
    public static func standard(model: SearchLanguageModel, languageModel: CharacterNGramModel, readingShares: ReadingShares?) -> SearchPathScorer {
        SearchPathScorer(model: model, languageModel: languageModel,
                         weights: .init(bundled: DefaultSettings.searchBundledWeight, table: DefaultSettings.searchTableWeight,
                                        readingContext: DefaultSettings.readingContextWeight, readingPrior: DefaultSettings.readingPriorWeight),
                         contentClasses: DefaultSettings.converterContentWordClasses,
                         sentenceEnds: Set(DefaultSettings.languageModelSentenceEnds.flatMap(\.unicodeScalars)),
                         readingShares: readingShares.map { shares in
                             (shares, ShareClasses(standing: DefaultSettings.converterStandingClasses, attaching: DefaultSettings.converterShareAttachingClasses,
                                                   stem: DefaultSettings.converterStemClasses, noun: DefaultSettings.converterNounClasses,
                                                   host: DefaultSettings.converterHostClasses, function: DefaultSettings.converterAttachingClasses))
                         })
    }
}

extension CandidateAssembly.Settings {
    /// 既定値(今のエンジンと同じ並べ方)
    public static var standard: Self {
        .init(sentenceCount: DefaultSettings.converterSentenceCandidateCount, clauseCount: DefaultSettings.converterClauseCandidateCount,
              specialIndex: DefaultSettings.converterSpecialCandidateIndex, katakanaValue: DefaultSettings.converterKatakanaValue,
              hiraganaValue: DefaultSettings.converterHiraganaValue, uppercasedValue: DefaultSettings.converterUppercasedValue,
              asTypedClass: DefaultSettings.converterAsTypedClass, asTypedMeaning: DefaultSettings.converterAsTypedMeaning,
              katakanaFactors: DefaultSettings.converterKatakanaFactors, noMeaning: DefaultSettings.converterNoMeaning)
    }
}

/// 自作のエンジンのセッション(入力欄ごと)．変換の結果は読みごとに覚え，確定や文脈が変わったら捨てる
@MainActor
final class HajimeConverterSession: KanaKanjiConverting, CandidateScoring, CandidateFusing {
    private struct Converted {
        var all: [HajimeDomain.Candidate]
        var clauses: [HajimeDomain.Candidate]
        var sentence: ConvertedCandidate?
    }

    private let engine: HajimeConverterEngine
    private var leftContext: String?
    /// 同じ入力の中で先に確定した文字(残りの読みの変換の文脈になる)
    private var committedText = ""
    private var cache: [String: Converted] = [:]
    private var plainCache: [String: Converted] = [:]
    private var engineCandidates: [Int: ConvertedCandidate] = [:]
    private var nextID = 0

    init(engine: HajimeConverterEngine) {
        self.engine = engine
    }

    // MARK: 変換

    func candidates(for reading: String) -> [HajimeDomain.Candidate] {
        converted(reading).all
    }

    func clauseCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        converted(reading).clauses
    }

    func segmentCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        converted(reading).all
    }

    func dictionaryCandidates(for reading: String) -> [HajimeDomain.Candidate] {
        converted(reading, usesScorer: false).all
    }

    func plausibility(of reading: String) -> Double {
        guard !reading.isEmpty, let best = engine.whole.converter.bestPath(for: reading) else { return -.infinity }
        return Double(-best.cost)
    }

    func segmentationWords(for reading: String) -> [HajimeDomain.Candidate.Word] {
        guard let sentence = converted(reading).sentence else { return [] }
        return Self.words(of: sentence)
    }

    func typoCorrections(forKeys keys: String) -> [ReadingCorrection] { [] }

    func languageModelScores(forKeys keys: [String]) -> [Double?] { keys.map { _ in nil } }

    func setLeftContext(_ text: String?) {
        guard text != leftContext else { return }
        leftContext = text
        invalidate()
    }

    // MARK: 確定と学習(学習はまだ持たない)

    func didCommit(_ candidate: HajimeDomain.Candidate) {
        committedText += candidate.text
        invalidate()
    }

    func didCommitWithoutLearning(_ candidate: HajimeDomain.Candidate) {
        didCommit(candidate)
    }

    func endComposition() {
        committedText = ""
        invalidate()
        engineCandidates = [:]
    }

    func forget(_ candidate: HajimeDomain.Candidate) {}

    func forgetLastCommit() -> Bool { false }

    func reopenLastCommit() {}

    func suspendLearningUntilEnd() {}

    // MARK: 採点と合議(AI のモデルはまだ持たない)

    func scores(of texts: [String], reading: String, before: String, after: String) -> [Double?] { texts.map { _ in nil } }

    func cachedScores(of texts: [String], reading: String, before: String, after: String) -> [Double?]? { nil }

    var prefersPrecomputedScores: Bool { false }

    var canFuse: Bool { false }

    func prepareFusion(for reading: String, keepingFirst: Bool) {}

    func advanceFusion(for reading: String) -> Bool { true }

    func hasFusion(for reading: String) -> Bool { true }

    func fusionOutcome(for reading: String) -> FusionOutcome? { nil }

    var prefersPrecomputedFusion: Bool { false }

    // MARK: 中身

    private func invalidate() {
        cache = [:]
        plainCache = [:]
    }

    /// 入力の最初の語が文の頭か．入力位置の前に文字が無いか，前の文が句点などで終わっている(今のエンジンと同じ)
    private var startsSentence: Bool {
        guard engine.writesLeadingVerbInKanji, committedText.isEmpty, let leftContext else { return false }
        guard let last = leftContext.last else { return true }
        return last.isNewline || DefaultSettings.languageModelSentenceEnds.contains(last)
    }

    private func converted(_ reading: String, usesScorer: Bool = true) -> Converted {
        if let found = (usesScorer ? cache : plainCache)[reading] { return found }
        guard !reading.isEmpty else { return Converted(all: [], clauses: [], sentence: nil) }
        let context = (leftContext ?? "") + committedText
        var scorer = usesScorer ? engine.scorer : nil
        let result: ConversionResult
        if var found = scorer {
            result = engine.whole.convert(reading, context: context, scorer: &found)
            scorer = found
        } else {
            result = engine.whole.convert(reading, context: context)
        }
        // 1 語の入力で漢字の語を前に出す処理のあとに書き方を直す(先に直すと，かなで書く読みの語がまた漢字に戻る)
        let main = engine.writing.writing(committedText.isEmpty ? scorer?.preferringKanjiWord(result.main) ?? result.main : result.main,
                                          startsSentence: startsSentence, contextWriting: true)
        let firstClauses = engine.writing.writing(result.firstClauses, startsSentence: false, contextWriting: false)
        var seen = Set<String>()
        var all: [HajimeDomain.Candidate] = []
        for candidate in main + firstClauses where seen.insert(candidate.text).inserted {
            all.append(register(candidate, readingLength: reading.count))
        }
        var clauseSeen = Set<String>()
        var clauses: [HajimeDomain.Candidate] = []
        for candidate in firstClauses where clauseSeen.insert(candidate.text).inserted {
            clauses.append(register(candidate, readingLength: reading.count))
        }
        let length = reading.unicodeScalars.count
        let value = Converted(all: all, clauses: clauses, sentence: main.first { $0.readingCount == length })
        if usesScorer { cache[reading] = value } else { plainCache[reading] = value }
        return value
    }

    private func register(_ candidate: ConvertedCandidate, readingLength: Int) -> HajimeDomain.Candidate {
        let id = nextID
        nextID += 1
        engineCandidates[id] = candidate
        var result = HajimeDomain.Candidate(
            text: candidate.text, readingCount: min(candidate.readingCount, readingLength), origin: .engine(id: id), score: Double(candidate.value),
            trailingWord: candidate.words.last.map { .init(readingCount: $0.ruby.count, textCount: $0.surface.count) },
            words: Self.words(of: candidate))
        if candidate.words.count == 1 { result.dictionaryValue = Double(candidate.words[0].value) }
        return result
    }

    private static func words(of candidate: ConvertedCandidate) -> [HajimeDomain.Candidate.Word] {
        candidate.words.map { PartOfSpeechMarks.word(text: $0.surface, ruby: $0.ruby, leftClass: $0.leftClass, rightClass: $0.rightClass) }
    }
}
