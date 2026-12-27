import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 自作のかな漢字変換のエンジン(azooKey の fork を使わない)．辞書(HJCD)は読むだけの 1 つの写しを，すべてのセッションで使う．
/// 探索のデータは起動のあとで裏で読み，読み終えたら次の変換から使う(それまでは辞書のコストと接続のコストだけで変換する)
@MainActor
public final class HajimeConverterEngine {
    /// 辞書の格子と組み立て．同梱の辞書を確かめ直して切り替えたら(useDictionary)作り直す
    private(set) var whole: WholeConversion
    let writing: CandidateWriting
    private let scorers = ScorerBox()
    private var readingShares: ReadingShares?
    /// 格子の設定(辞書を切り替えるときに同じ設定で作り直す)
    private let latticeSettings: LatticeConverter.Settings
    /// 入力の最初の動詞などを漢字で書くか(書き方の決まりの「文の頭」．今のエンジンと同じ)
    public var writesLeadingVerbInKanji = true
    public var onModelLoadFailure: ((_ model: String, _ reason: String) -> Void)?
    /// 学習のファイルを置くディレクトリ(nil なら学習をファイルに書かない)
    let memoryDirectory: URL?
    var learning: LearningMemory
    /// 書き出していない学習があるか
    var learningChanged = false
    var learningMode: LearningMode = .enabled
    let learningRules: LearningMemory.Rules
    /// 学ぶのを待っている語句と，1 回目の確定で学ばせなかった語句
    var phraseLearning = PhraseLearning<LearningMemory.Word>()
    /// ユーザー辞書・リンクした辞書・取り込んだ辞書の語(文の中の語にするもの)
    var userDictionary: [UserDictionaryEntry] = []
    var lastUserDictionary: [UserDictionaryEntry] = []
    var linkedDictionaryEntries: [UserDictionaryEntry] = []
    var auxiliaryWords: [AuxiliaryWord] = []
    var expandsTemplates = false
    /// 予測に使う辞書の読みの索引(同梱の辞書の reading-index.bin)．無ければ学習した語だけで予測する
    private(set) var readingIndex: ReadingIndex?
    /// 辞書の品詞の表と，それで付ける候補の語の印
    public let classes: PartOfSpeechTable
    let marks: PartOfSpeechMarks
    /// 仲裁役(古典の上位の候補を，迷ったときだけ nihongoKit の点数で選び直す)．モデルを読み終えるまでと，設定で使わないときは nil
    private(set) var arbiter: ConverterArbiter?
    /// 読んだ仲裁役(設定で使わないときも持っておき，使う設定に戻したらすぐ使う)
    private var loadedArbiter: ConverterArbiter?
    /// 設定の「AI を使う」と「nihongoKit を使う」
    private var aiUsage = DefaultSettings.settings.aiUsage
    private var nihongoKitEnabled = DefaultSettings.settings.nihongoKitEnabled
    /// 仲裁役の推論の列(1 本．モデルはこの列でだけ使う)
    let inferenceQueue = DispatchQueue(label: "HajimeConverterEngine.inference", qos: .userInitiated)
    /// 推論の終わりを待つか(評価の道具だけ．アプリは打鍵を待たせないよう待たない)
    public var waitsForInference = false
    /// 仲裁役で比べた候補と点数を，セッションが読みごとに覚えるか(評価の道具の --dump-arbiter だけ)
    public var recordsArbiterReports = false
    public var predictionTuning = PredictionTuning.standard
    /// 格子に足す語(学習を使う変換と使わない変換)．語が変わったら作り直す
    var extraWithLearning: ExtraWords?
    var extraWithoutLearning: ExtraWords?
    /// 足す語が変わった回数(セッションが覚えた変換を捨てるため)
    var extraGeneration = 0

    /// - Parameters:
    ///   - dictionaryFile: 辞書(HJCD)
    ///   - readingShares: 語をその読みで読む割合のデータ(上位の候補の並べ直しで足す)
    ///   - memoryDirectory: 学習のファイルを置くディレクトリ．自作のエンジンの学習のファイルが無く，今のエンジンの学習のファイルがあれば読んで移す
    ///   - adjusting: 格子の設定を変えて測るとき(評価の道具)に，既定値を直す
    ///   - readingIndexFile: 予測に使う辞書の読みの索引
    ///   - versionString: 「ばーじょん」の候補に出すアプリの版
    public init(dictionaryFile: URL, readingShares: ReadingShares?, memoryDirectory: URL? = nil, readingIndexFile: URL? = nil, versionString: String? = nil,
                adjusting: (inout LatticeConverter.Settings) -> Void = { _ in }) throws {
        let dictionary = try ConverterDictionary(contentsOf: dictionaryFile)
        // 品詞の番号の意味は辞書の表から読む．表を入れていない辞書は辞書 0.6.2(azooKey の辞書の番号)の表
        let classes = try dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) } ?? .azooKey
        self.classes = classes
        marks = PartOfSpeechMarks(table: classes)
        let clauses = LatticeConverter.ClauseRules(attachingClasses: classes.attaching, suffixClasses: classes.suffix,
                                                   prefixClasses: classes.prefix, noMeaning: classes.noMeaning)
        var settings = LatticeConverter.Settings(
            beginClass: classes.begin, endClass: classes.end,
            unknownClass: classes.unknown, unknownCost: DefaultSettings.converterUnknownCost,
            maximumWordsPerSpan: DefaultSettings.converterMaximumWordsPerSpan, clauses: clauses)
        settings.stateCostMargin = DefaultSettings.converterStateCostMargin
        settings.maximumStatesPerPosition = DefaultSettings.converterMaximumStatesPerPosition
        settings.addsEndConnection = DefaultSettings.converterAddsEndConnection
        settings.wordCostLimit = DefaultSettings.converterWordCostLimit
        settings.wordCostLengthAllowance = DefaultSettings.converterWordCostLengthAllowance
        settings.limitsSymbolWordsOnly = DefaultSettings.converterLimitsSymbolWordsOnly
        settings.keepsDistinctTexts = DefaultSettings.converterKeepsDistinctTexts
        adjusting(&settings)
        latticeSettings = settings
        whole = WholeConversion(converter: LatticeConverter(dictionary: dictionary, settings: settings),
                                assembly: CandidateAssembly(settings: .standard(classes: classes)),
                                settings: .init(beamWidth: DefaultSettings.converterBeamWidth,
                                                singleWord: (DefaultSettings.languageModelWeight, DefaultSettings.singleWordLanguageModelWeight,
                                                             DefaultSettings.singleWordPhraseEndWeight),
                                                phraseEnds: DefaultSettings.singleWordPhraseEnds),
                                special: SpecialCandidates(settings: .standard(versionString: versionString, classes: classes)))
        writing = CandidateWriting(contentClasses: classes.contentWord, limit: DefaultSettings.maximumRewriteMemoEntries)
        self.readingShares = readingShares
        self.memoryDirectory = memoryDirectory
        readingIndex = readingIndexFile.flatMap { try? Data(contentsOf: $0, options: LanguageModelFile.readingOptions) }.flatMap { ReadingIndex(data: $0) }
        learningRules = .init(unlearnedClasses: classes.unlearned, clauses: clauses,
                              noMeaning: classes.noMeaning, maximumCount: DefaultSettings.converterLearningMaximumCount)
        let loaded = memoryDirectory.map { Self.loadLearning(from: $0) }
        learning = loaded?.memory ?? LearningMemory()
        // 今のエンジンの学習から移したものは，次に書き出すときに自作のエンジンの形で書く
        learningChanged = loaded?.migrated ?? false
        scorers.update(shares: .some(readingShares), build: makeScorer)
    }

    /// 仲裁役を使うか(モデルを読んだか)
    public var arbitrates: Bool { arbiter != nil }
    /// 仲裁役が比べる文の数の合計．一覧の文の候補がこれより少なければ，広げた探索の文を足してこの数まで比べる(0 なら足さない)
    public var arbiterWideCount = DefaultSettings.converterArbiterWideCount
    /// 深い候補の歯止め(一覧の文の候補の数より下の候補は，そろえた点が 1 位よりこの点差を超えて低ければ比べない)
    public var arbiterWideScoreGap = DefaultSettings.converterArbiterWideScoreGap
    /// 仲裁役が一覧より広く比べるときに，探索で残す経路の数(一覧の候補のあとに，この探索の文を足して比べる)
    public var arbiterSearchCount = DefaultSettings.converterArbiterSearchCount

    /// 探索を広げた文全体の候補(書き方を直したもの)．評価の道具が，仲裁役の比べる候補を書き出すのに使う．context は左の文脈
    public func widerSentences(for reading: String, context: String, searchCount: Int) -> [ConvertedCandidate] {
        guard var scorer = scorer else { return [] }
        let found = whole.sentences(reading, context: context, scorer: &scorer, extra: extraWords(includesLearning: true), count: searchCount)
        let startsSentence = writesLeadingVerbInKanji && (context.last.map { $0.isNewline || DefaultSettings.languageModelSentenceEnds.contains($0) } ?? true)
        let length = reading.unicodeScalars.count
        return writing.writing(found, startsSentence: startsSentence, contextWriting: true).filter { $0.readingCount == length }
    }

    /// 並べ直しの学習の材料 1 つ(候補 1 つ)．text は経路の表記，written はセッションと同じく書き方を直した表記，fitsReading は読みに合うか(合わない候補は一覧から外れる)
    public struct RankingSample: Sendable {
        public let text: String
        public let written: String
        public let fitsReading: Bool
        public let features: SentenceRankingFeatures
    }

    /// セッションと同じ探索で見つけた，並べ直す前の上位の候補と，その並べ直しの特徴(評価の道具が学習の材料を書き出すのに使う)．
    /// leftContext はセッションの左の文脈(nil なら前が分からない入力)．探索のデータか並べ直しの重みが無ければ nil
    public func rankingSamples(for reading: String, leftContext: String?) -> [RankingSample]? {
        guard var scorer = scorer,
              let found = whole.rankingSamples(reading, context: leftContext ?? "", scorer: &scorer, extra: extraWords(includesLearning: true)) else { return nil }
        let startsSentence = writesLeadingVerbInKanji && leftContext.map { $0.last.map { $0.isNewline || DefaultSettings.languageModelSentenceEnds.contains($0) } ?? true } ?? false
        return found.map { item in
            var words = item.path.writingWords(reading: reading)
            let fits = writing.fitsReading(words)
            if let rewritten = writing.rewritten(words, startsSentence: startsSentence) {
                for index in words.indices { words[index].text = rewritten[index] }
            }
            let written = (CandidateWriting.contextRewritten(words) ?? words.map(\.text)).joined()
            return RankingSample(text: item.path.text, written: written, fitsReading: fits, features: item.features)
        }
    }

    /// 仲裁役のモデルを使う(次の変換から．設定で AI を使わないときは，使う設定に戻してから)．rule は選び直す決まり
    public func useArbiter(model: any CandidateLanguageModel, rule: CandidateArbiter) {
        loadedArbiter = ConverterArbiter(model: model, rule: rule)
        refreshArbiter()
    }

    /// 設定の「AI を使う」と「nihongoKit を使う」を入れる(apply から)
    func applyAISettings(_ settings: Settings) {
        guard settings.aiUsage != aiUsage || settings.nihongoKitEnabled != nihongoKitEnabled else { return }
        aiUsage = settings.aiUsage
        nihongoKitEnabled = settings.nihongoKitEnabled
        refreshArbiter()
    }

    /// 設定に合わせて使う仲裁役を決め直す．「常に使う」では点差によらず選び直す．
    /// セッションが覚えた選び直しは捨てさせる(呼ぶのはモデルを読んだときと設定が変わったときだけ)
    private func refreshArbiter() {
        var chosen: ConverterArbiter?
        if let loaded = loadedArbiter, aiUsage != .never, nihongoKitEnabled {
            var rule = loaded.rule
            if aiUsage == .always { rule.scoreGap = .infinity }
            chosen = ConverterArbiter(model: loaded.model, rule: rule)
        }
        arbiter = chosen
        extraGeneration += 1
    }

    /// 探索のデータを使う変換に切り替える(次の変換から)
    public nonisolated func useSearchTables(_ tables: SearchTables) {
        scorers.update(tables: tables, build: makeScorer)
    }

    private nonisolated func makeScorer(_ tables: SearchTables, _ shares: ReadingShares?) -> SearchPathScorer {
        SearchPathScorer.standard(model: tables.model, languageModel: tables.languageModel, readingShares: shares, classes: classes)
    }

    /// 同梱の辞書を，確かめ直して合った辞書に切り替える(次の変換から)．品詞の表が今の辞書と違えば切り替えない(学習の品詞の番号が合わなくなるため．次の起動から使う)．
    /// 切り替えたら true
    func useDictionary(_ dictionary: ConverterDictionary, readingShares: ReadingShares?, readingIndex: ReadingIndex?) -> Bool {
        let table = (try? dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) }) ?? .azooKey
        guard table == classes else { return false }
        whole = WholeConversion(converter: LatticeConverter(dictionary: dictionary, settings: latticeSettings), assembly: whole.assembly,
                                settings: whole.settings, special: whole.special)
        self.readingShares = readingShares
        self.readingIndex = readingIndex
        scorers.update(shares: .some(readingShares), build: makeScorer)
        // セッションが覚えた変換を捨てさせる
        extraGeneration += 1
        return true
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

    public func warmUp() {}

    /// 変換に使うモデルは nihongoKit(仲裁役)．合議の相手のモデルは持たない
    public var modelStatuses: LanguageModelStatuses {
        let main: LanguageModelStatus = loadedArbiter == nil ? .missing : arbiter == nil ? .unused : .available
        return .init(main: main, second: .unused)
    }

    public var automaticJinenModel: JinenModelChoice? { nil }
}

/// 探索のデータの点の部品の入れ物．裏で読み終えたスレッドが入れ，変換のたびに読む
private final class ScorerBox: @unchecked Sendable {
    // @unchecked Sendable: 中身は NSLock で守る(入れるのは裏のスレッド，読むのはメインのスレッド)
    private let lock = NSLock()
    private var scorer: SearchPathScorer?
    private var loadedTables: SearchTables?
    private var shares: ReadingShares?

    /// 探索のデータか，語をその読みで読む割合(辞書と一緒に替わる)を入れ替え，探索のデータがあれば点の部品を作り直す．
    /// 入れ替えと作り直しを同じ鍵の中で行い，裏で読み終えた探索のデータと辞書の切り替えが重なっても，新しいほうの組で作る
    func update(tables newTables: SearchTables? = nil, shares newShares: ReadingShares?? = nil,
                build: (SearchTables, ReadingShares?) -> SearchPathScorer) {
        lock.withLock {
            if let newTables { loadedTables = newTables }
            if let newShares { shares = newShares }
            if let loadedTables { scorer = build(loadedTables, shares) }
        }
    }

    func get() -> SearchPathScorer? { lock.withLock { scorer } }
}

extension PartOfSpeechTable {
    /// 並べ直しの特徴に使う品詞の番号: 固有名詞(一般・人名・組織・地域)と文の終わり．
    /// 辞書 0.6.2 の表(azooKey の番号)では SentenceRankingClasses.dictionary062 と同じになる
    var rankingClasses: SentenceRankingClasses {
        .init(properNouns: [properNoun...properNoun] + person + [organization...organization, place...place], end: end)
    }
}

extension SearchPathScorer {
    /// 既定の重みと，辞書の品詞の表の範囲で作る(アプリと評価の道具で同じ値)
    public static func standard(model: SearchLanguageModel, languageModel: CharacterNGramModel, readingShares: ReadingShares?,
                                classes: PartOfSpeechTable) -> SearchPathScorer {
        SearchPathScorer(model: model, languageModel: languageModel,
                         weights: .init(bundled: DefaultSettings.searchBundledWeight, table: DefaultSettings.searchTableWeight,
                                        readingContext: DefaultSettings.readingContextWeight, readingPrior: DefaultSettings.readingPriorWeight),
                         contentClasses: classes.contentWord,
                         sentenceEnds: Set(DefaultSettings.languageModelSentenceEnds.flatMap(\.unicodeScalars)),
                         rankingClasses: classes.rankingClasses,
                         readingShares: readingShares.map { shares in
                             (shares, ShareClasses(standing: classes.standing, attaching: classes.shareAttaching,
                                                   stem: classes.stem, noun: classes.shareNoun,
                                                   host: classes.host, function: classes.attaching))
                         })
    }
}

extension SpecialCandidates.Settings {
    /// 既定値(今のエンジンと同じ値)．品詞は辞書の表から
    public static func standard(versionString: String?, classes: PartOfSpeechTable) -> Self {
        .init(westernYearValue: DefaultSettings.converterWesternYearValue, eraYearValue: DefaultSettings.converterEraYearValue,
              alternativeEraYearValue: DefaultSettings.converterAlternativeEraYearValue, numberValue: DefaultSettings.converterNumberFormValue,
              characterValue: DefaultSettings.converterCharacterCodeValue, versionValue: DefaultSettings.converterVersionValue,
              emailValue: DefaultSettings.converterEmailValue, emailWithoutNameValue: DefaultSettings.converterEmailWithoutNameValue,
              properNounClass: classes.asTyped, commonNounClass: classes.commonNoun,
              generalMeaning: classes.asTypedMeaning, yearMeaning: classes.yearMeaning,
              versionString: versionString, emailDomains: DefaultSettings.converterEmailDomains)
    }
}

extension CandidateAssembly.Settings {
    /// 既定値(今のエンジンと同じ並べ方)．品詞は辞書の表から
    public static func standard(classes: PartOfSpeechTable) -> Self {
        .init(sentenceCount: DefaultSettings.converterSentenceCandidateCount, clauseCount: DefaultSettings.converterClauseCandidateCount,
              specialIndex: DefaultSettings.converterSpecialCandidateIndex, katakanaValue: DefaultSettings.converterKatakanaValue,
              hiraganaValue: DefaultSettings.converterHiraganaValue, uppercasedValue: DefaultSettings.converterUppercasedValue,
              asTypedClass: classes.asTyped, asTypedMeaning: classes.asTypedMeaning,
              katakanaFactors: DefaultSettings.converterKatakanaFactors, noMeaning: classes.noMeaning)
    }
}

/// 自作のエンジンのセッション(入力欄ごと)．変換の結果は読みごとに覚え，確定や文脈が変わったら捨てる
@MainActor
final class HajimeConverterSession: KanaKanjiConverting, CandidateScoring, CandidateFusing {
    struct Converted {
        var all: [HajimeDomain.Candidate]
        var clauses: [HajimeDomain.Candidate]
        var sentence: ConvertedCandidate?
    }

    let engine: HajimeConverterEngine
    private(set) var leftContext: String?
    /// 同じ入力の中で先に確定した文字(残りの読みの変換の文脈になる)
    private(set) var committedText = ""
    private var cache: [String: Converted] = [:]
    private var plainCache: [String: Converted] = [:]
    private var predictionCache: [String: [HajimeDomain.Candidate]] = [:]
    /// 打鍵の経路では，手元に無い変換を待たずに裏で求める(KanaKanjiConverting.setDeferring)
    private var deferring = false
    private var deferredMiss = false
    private var arrivalObserver: (@MainActor () -> Void)?
    /// 裏で求めている読み
    private var inFlight: Set<String> = []
    /// 覚えた変換を捨てた回数(裏の変換が，捨てる前に始めたものかを見分ける)
    private(set) var generation = 0
    /// 仲裁役で選んだ結果(読みごと)と，求めている推論(HajimeConverterArbiter.swift)
    var arbiterChoices: [String: ArbiterChoice] = [:]
    var arbiterRun: ArbiterInference?
    var arbiterKeepsFirst = false
    /// 仲裁役で比べた候補と点数(engine.recordsArbiterReports のときだけ．読みごと)
    var arbiterReports: [String: ArbiterReport] = [:]
    /// 覚えた変換を作ったときの，格子に足す語の世代(学習やユーザー辞書が変わったら捨てる)
    private var cachedGeneration = -1
    private var engineCandidates: [Int: ConvertedCandidate] = [:]
    private var lastEngineCandidates: [Int: ConvertedCandidate] = [:]
    private var nextID = 0
    /// 入力を終えるまで学習を使わず，学ばない(キー設定の表の「学習を使わずに変換」)
    private var learningSuspended = false
    /// この入力で学んだ語と，最後に終えた入力で学んだ語(学習の取り消しに使う)
    private var committedInComposition: [[LearningMemory.Word]] = []
    private var committedAnyInComposition = false
    private var lastCommitted: [[LearningMemory.Word]] = []

    init(engine: HajimeConverterEngine) {
        self.engine = engine
    }

    // MARK: 変換

    func candidates(for reading: String) -> [HajimeDomain.Candidate] {
        checkGeneration()
        // 打鍵の経路では，手元に無い変換を待たずに空を返し，裏で求める(届いたら arrivalObserver で知らせる)
        if deferring, !reading.isEmpty, cache[reading] == nil {
            convertInBackground(reading)
            deferredMiss = true
            return []
        }
        return applyingArbiter(converted(reading).all, reading: reading)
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

    /// 打ち間違いの判定で比べるもっともらしさ．表示する変換と同じ点(探索のデータの言語モデルの点を含む)．
    /// 辞書の語のコストだけ(plausibility)では，打ち間違えた読みも短い語をつないで安く読めてしまい(「ひている」を「日 + ている」)，正しい読みとの差が小さい
    func typoPlausibility(of reading: String) -> Double {
        return converted(reading).sentence.map { Double($0.value) } ?? -.infinity
    }

    func segmentationWords(for reading: String) -> [HajimeDomain.Candidate.Word] {
        guard let sentence = converted(reading).sentence else { return [] }
        return words(of: sentence)
    }

    func predictions(for reading: String) -> [HajimeDomain.Candidate] {
        guard !reading.isEmpty else { return [] }
        checkGeneration()
        if let cached = predictionCache[reading] { return cached }
        if deferring, cache[reading] == nil {
            convertInBackground(reading)
            deferredMiss = true
            return []
        }
        let learned = learningSuspended || engine.learningMode == .disabled ? [] : engine.learning.all
        let entries = predictionEntries(for: reading, best: converted(reading).sentence, tuning: engine.predictionTuning, learned: learned,
                                        index: engine.readingIndex, typoCheck: PhraseTypoCheck(model: engine.scorer?.characterModel))
        let predictions = entries.prefix(DefaultSettings.suggestionCount).map { entry -> HajimeDomain.Candidate in
            // 予測は打った読み全体を置き換える
            var prediction = register(entry.candidate, readingLength: reading.count)
            prediction.isLearned = entry.isLearned || entry.candidate.words.last?.isLearned == true
            // 語句全体の読み．予測を選んで読みを補うのに使う
            prediction.reading = KanaWidth.hiragana(from: entry.candidate.words.map(\.ruby).joined())
            return prediction
        }
        predictionCache[reading] = predictions
        return predictions
    }

    func alignedWords(of text: String, reading: String) -> [HajimeDomain.Candidate.Word]? {
        guard let path = aligned(text, reading: reading) else { return nil }
        let rubies = KanaWidth.katakana(from: reading).map(String.init)
        let words = path.words.map { word in
            engine.marks.word(text: word.surface, ruby: rubies[word.range.clamped(to: rubies.indices)].joined(), leftClass: word.leftClass,
                              rightClass: word.rightClass)
        }
        guard words.map(\.text).joined() == text, words.reduce(0, { $0 + $1.readingCount }) == reading.count else { return nil }
        return words
    }

    func alignedScore(of text: String, reading: String) -> Double? {
        aligned(text, reading: reading).map { Double(-$0.cost) }
    }

    /// 表記を読みにそろえた経路(学習とユーザー辞書の語も使う)
    private func aligned(_ text: String, reading: String) -> LatticeConverter.Path? {
        guard !text.isEmpty, !reading.isEmpty, reading.unicodeScalars.count == reading.count else { return nil }
        return engine.whole.converter.alignedPath(text: text, reading: reading, extra: engine.extraWords(includesLearning: !learningSuspended))
    }

    func typoCorrections(forKeys keys: String) -> [ReadingCorrection] { [] }

    func languageModelScores(forKeys keys: [String]) -> [Double?] { keys.map { _ in nil } }

    func setLeftContext(_ text: String?) {
        guard text != leftContext else { return }
        leftContext = text
        invalidate()
    }

    // MARK: 確定と学習

    func didCommit(_ candidate: HajimeDomain.Candidate) {
        committedAnyInComposition = true
        committedText += candidate.text
        // つないだ候補は，元の語(エンジンの候補)を学ぶ
        let parts = engineWords(of: candidate) ?? candidate.learnedParts.compactMap { engineWords(of: $0) }.flatMap { $0 }
        if !learningSuspended, !parts.isEmpty {
            engine.learn(parts)
            committedInComposition.append(parts)
        }
        invalidate()
    }

    func didCommitWithoutLearning(_ candidate: HajimeDomain.Candidate) {
        committedAnyInComposition = true
        committedText += candidate.text
        invalidate()
    }

    func learnPhrase(_ candidates: [HajimeDomain.Candidate], chosen: Bool) {
        guard !learningSuspended else { return }
        let words = candidates.flatMap { candidate -> [ConvertedWord] in
            if case .engine(let id) = candidate.origin { engineCandidates[id]?.words ?? [] } else { [] }
        }
        // 語の並びが候補の読みを覆わなければ(語を持たない候補が混じるとき)，一部だけを覚えないようにやめる
        let length = words.reduce(0) { $0 + $1.ruby.count }
        guard let first = words.first, let last = words.last, length == candidates.reduce(0, { $0 + $1.readingCount }),
              length >= DefaultSettings.minimumLearnedPhraseLength else { return }
        let phrase = LearningMemory.Word(ruby: words.map(\.ruby).joined(), surface: words.map(\.surface).joined(), leftClass: first.leftClass,
                                         rightClass: last.rightClass, meaning: last.meaning)
        engine.awaitPhrase(phrase, words: words, chosen: chosen)
        committedInComposition.append([phrase])
        invalidate()
    }

    func settleLastPhrase(erased: Bool) {
        guard let discarded = engine.settleLastPhrase(erased: erased) else { return }
        // 学ばなかった語句は，あとで最後の学習を取り消しても消さない(前に学んだ分を残す)
        lastCommitted.removeAll { $0 == [discarded] }
    }

    func endComposition() {
        committedText = ""
        learningSuspended = false
        // 学ばなかった入力(学習を使わない変換)も最後の確定にし，その前の入力の学習を取り消さないようにする
        if committedAnyInComposition { lastCommitted = committedInComposition }
        committedAnyInComposition = false
        committedInComposition = []
        // 候補の id は使い回さないので，前の入力の候補を残しても別の候補と取り違えない
        if !engineCandidates.isEmpty { lastEngineCandidates = engineCandidates }
        engineCandidates = [:]
        invalidate()
    }

    func forget(_ candidate: HajimeDomain.Candidate) {
        guard let words = engineWords(of: candidate) else { return }
        engine.forget(words)
        invalidate()
    }

    func forget(_ candidate: HajimeDomain.Candidate, readingRange range: Range<Int>) {
        guard let words = engineWords(of: candidate) else { return }
        // 読みの range に掛かる語だけを消す(語の読みはカタカナで，字の数はひらがなの読みと同じ)
        var start = 0
        let covered = words.filter { word in
            defer { start += word.ruby.count }
            return start < range.upperBound && start + word.ruby.count > range.lowerBound
        }
        guard !covered.isEmpty else { return }
        engine.forget(covered)
        invalidate()
    }

    func forgetLastCommit() -> Bool {
        guard !lastCommitted.isEmpty else { return false }
        // まだ学んでいない語句は，学ぶのをやめるだけにする(前に確定して学んだ分は消さない)
        settleLastPhrase(erased: true)
        let targets = lastCommitted
        lastCommitted = []
        engine.forget(targets.flatMap { $0 })
        invalidate()
        return true
    }

    func reopenLastCommit() {
        engineCandidates.merge(lastEngineCandidates) { current, _ in current }
    }

    func suspendLearningUntilEnd() {
        guard !learningSuspended else { return }
        learningSuspended = true
        invalidate()
    }

    func setAuxiliaryWords(_ words: [AuxiliaryWord]) {
        if engine.setAuxiliaryWords(words) { invalidate() }
    }

    /// エンジンの候補の語を，学ぶ語の並びにする．エンジンの候補でなければ nil
    private func engineWords(of candidate: HajimeDomain.Candidate) -> [LearningMemory.Word]? {
        guard case .engine(let id) = candidate.origin, let found = engineCandidates[id] else { return nil }
        return found.words.map { LearningMemory.Word(ruby: $0.ruby, surface: $0.surface, leftClass: $0.leftClass, rightClass: $0.rightClass, meaning: $0.meaning) }
    }

    // MARK: 採点(AI のモデルで文節を採点する口はまだ持たない．仲裁役は HajimeConverterArbiter.swift)

    func scores(of texts: [String], reading: String, before: String, after: String) -> [Double?] { texts.map { _ in nil } }

    func cachedScores(of texts: [String], reading: String, before: String, after: String) -> [Double?]? { nil }

    var prefersPrecomputedScores: Bool { false }


    // MARK: 中身

    private func invalidate() {
        arbiterChoices = [:]
        cache = [:]
        plainCache = [:]
        predictionCache = [:]
        inFlight = []
        generation += 1
    }

    /// 入力の最初の語が文の頭か．入力位置の前に文字が無いか，前の文が句点などで終わっている(今のエンジンと同じ)
    private var startsSentence: Bool {
        guard engine.writesLeadingVerbInKanji, committedText.isEmpty, let leftContext else { return false }
        guard let last = leftContext.last else { return true }
        return last.isNewline || DefaultSettings.languageModelSentenceEnds.contains(last)
    }

    /// 変換に要るもの(裏のスレッドへ渡せる値だけ)
    struct ConversionInputs: Sendable {
        var whole: WholeConversion
        var writing: CandidateWriting
        var scorer: SearchPathScorer?
        var extra: ExtraWords
        var context: String
        var startsSentence: Bool
        /// 1 語の入力で漢字の語を前に出すか(同じ入力の中で先に確定した文字が無いとき)
        var prefersKanjiWord: Bool
    }

    /// 書き方を直したあとの候補(登録する前)
    private struct Computed: Sendable {
        var main: [ConvertedCandidate]
        var firstClauses: [ConvertedCandidate]
    }

    func inputs(usesScorer: Bool) -> ConversionInputs {
        // 辞書の候補(usesScorer が false)は学習を使わない(今のエンジンと同じ)
        ConversionInputs(whole: engine.whole, writing: engine.writing, scorer: usesScorer ? engine.scorer : nil,
                         extra: engine.extraWords(includesLearning: usesScorer && !learningSuspended), context: (leftContext ?? "") + committedText,
                         startsSentence: startsSentence, prefersKanjiWord: committedText.isEmpty)
    }

    /// 読みを変換し，書き方を直す(メインのスレッドの状態を使わない)
    private nonisolated static func compute(_ reading: String, _ inputs: ConversionInputs) -> Computed {
        var scorer = inputs.scorer
        let result: ConversionResult
        if var found = scorer {
            result = inputs.whole.convert(reading, context: inputs.context, scorer: &found, extra: inputs.extra)
            scorer = found
        } else {
            result = inputs.whole.convert(reading, context: inputs.context, extra: inputs.extra)
        }
        // 1 語の入力で漢字の語を前に出す処理のあとに書き方を直す(先に直すと，かなで書く読みの語がまた漢字に戻る)
        let main = inputs.writing.writing(inputs.prefersKanjiWord ? scorer?.preferringKanjiWord(result.main) ?? result.main : result.main,
                                          startsSentence: inputs.startsSentence, contextWriting: true)
        return Computed(main: main, firstClauses: inputs.writing.writing(result.firstClauses, startsSentence: false, contextWriting: false))
    }

    @concurrent
    private nonisolated static func computeInBackground(_ reading: String, _ inputs: ConversionInputs) async -> Computed {
        compute(reading, inputs)
    }

    /// 書き方を直した候補を，一覧の候補として登録する
    private func converted(from computed: Computed, reading: String) -> Converted {
        var seen = Set<String>()
        var all: [HajimeDomain.Candidate] = []
        for candidate in computed.main + computed.firstClauses where seen.insert(candidate.text).inserted {
            all.append(register(candidate, readingLength: reading.count))
        }
        var clauseSeen = Set<String>()
        var clauses: [HajimeDomain.Candidate] = []
        for candidate in computed.firstClauses where clauseSeen.insert(candidate.text).inserted {
            clauses.append(register(candidate, readingLength: reading.count))
        }
        let length = reading.unicodeScalars.count
        return Converted(all: all, clauses: clauses, sentence: computed.main.first { $0.readingCount == length })
    }

    private func checkGeneration() {
        if cachedGeneration != engine.extraGeneration {
            invalidate()
            cachedGeneration = engine.extraGeneration
        }
    }

    func converted(_ reading: String, usesScorer: Bool = true) -> Converted {
        checkGeneration()
        if let found = (usesScorer ? cache : plainCache)[reading] { return found }
        guard !reading.isEmpty else { return Converted(all: [], clauses: [], sentence: nil) }
        let value = converted(from: Self.compute(reading, inputs(usesScorer: usesScorer)), reading: reading)
        if usesScorer { cache[reading] = value } else { plainCache[reading] = value }
        return value
    }

    /// 手元に無い変換を裏で求め始める．求め終えたら手元に置き，届いたことを知らせる．途中で文脈や学習が変わったら捨てる
    private func convertInBackground(_ reading: String) {
        checkGeneration()
        guard !reading.isEmpty, cache[reading] == nil, !inFlight.contains(reading) else { return }
        inFlight.insert(reading)
        let started = generation
        let inputs = inputs(usesScorer: true)
        Task { [weak self] in
            let computed = await Self.computeInBackground(reading, inputs)
            guard let self, started == self.generation else { return }
            self.inFlight.remove(reading)
            self.cache[reading] = self.converted(from: computed, reading: reading)
            self.arrivalObserver?()
        }
    }

    func setDeferring(_ deferring: Bool) {
        self.deferring = deferring
    }

    func consumeDeferredMiss() -> Bool {
        defer { deferredMiss = false }
        return deferredMiss
    }

    func setArrivalObserver(_ observer: (@MainActor () -> Void)?) {
        arrivalObserver = observer
    }

    func prefetchCandidates(for reading: String) -> Bool {
        checkGeneration()
        guard !reading.isEmpty, cache[reading] == nil else { return true }
        convertInBackground(reading)
        return false
    }

    func register(_ candidate: ConvertedCandidate, readingLength: Int) -> HajimeDomain.Candidate {
        let id = nextID
        nextID += 1
        engineCandidates[id] = candidate
        var result = HajimeDomain.Candidate(
            text: candidate.text, readingCount: min(candidate.readingCount, readingLength), origin: .engine(id: id), score: Double(candidate.value),
            trailingWord: candidate.words.last.map { .init(readingCount: $0.ruby.count, textCount: $0.surface.count) },
            words: words(of: candidate))
        if candidate.words.count == 1 { result.dictionaryValue = Double(candidate.words[0].value) }
        return result
    }

    private func words(of candidate: ConvertedCandidate) -> [HajimeDomain.Candidate.Word] {
        candidate.words.map { engine.marks.word(text: $0.surface, ruby: $0.ruby, leftClass: $0.leftClass, rightClass: $0.rightClass) }
    }
}
