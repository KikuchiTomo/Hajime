import Foundation
import HajimeApplication
import HajimeDomain

/// 読みごとに決まった候補を返す変換エンジン．変換の質はエンジンの性能なので，core のテストでは固定する
@MainActor
public final class FakeConverter: KanaKanjiConverting {
    public var table: [String: [(text: String, readingCount: Int?)]]
    /// 文節格子のための，読みの先頭の文節の候補．点数は並び順から付ける(先が高い)
    public var clauseTable: [String: [(text: String, readingCount: Int)]]
    /// 文節の候補の点数が 1 つ下がるごとにいくつ下がるか．既定の 3 は確信度が高い差．読みごとに変えられる
    public var clauseScoreStep: [String: Double] = [:]
    public private(set) var committed: [Candidate] = []
    public private(set) var endCount = 0
    /// 読みごとの点数(読みとしてのもっともらしさ)．無い読みは 0
    public var scores: [String: Double] = [:]

    public init(_ table: [String: [(text: String, readingCount: Int?)]] = [:], clauses: [String: [(text: String, readingCount: Int)]] = [:]) {
        self.table = table
        self.clauseTable = clauses
    }

    public func clauseCandidates(for reading: String) -> [Candidate] {
        guard !reading.isEmpty else { return [] }
        return (clauseTable[reading] ?? []).enumerated().map { index, entry in
            Candidate(text: entry.text, readingCount: entry.readingCount, origin: .engine(id: 1000 + index), score: -Double(index) * (clauseScoreStep[reading] ?? 3),
                      words: candidateWords[entry.text] ?? [])
        }
    }

    /// 文節の読みだけの候補．本物は文節の読みだけを変換する．ここでは，その読みで始まる読みの文節の候補のうち，
    /// 長さが文節の読みと同じものを集める(文節の候補の表を後ろの読みごとに書いておけば，文節の読みだけでも同じ候補になる)
    public func segmentCandidates(for reading: String) -> [Candidate] {
        guard !reading.isEmpty else { return [] }
        var seen = Set<String>()
        let fromClauses = clauseTable.keys.sorted { ($0.count, $0) < ($1.count, $1) }.filter { $0.hasPrefix(reading) }
            .flatMap { clauseCandidates(for: $0) }
            .filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }
        return fromClauses + candidates(for: reading).filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }
    }

    /// 候補の文字列ごとの末尾の語．ライブ変換で打っている途中の語をかなのまま見せるかの確認に使う
    public var trailingWords: [String: Candidate.TrailingWord] = [:]
    /// 候補の文字列ごとの語の並び(本物のエンジンの候補が持つもの)．直した語句の位置を求めるのに使う
    public var candidateWords: [String: [Candidate.Word]] = [:]

    /// 入力中の表示を求めているか(setTyping)と，候補を求めた読みごとにそのときの値
    public private(set) var typing = false
    public private(set) var requests: [(reading: String, typing: Bool)] = []

    public func setTyping(_ typing: Bool) {
        self.typing = typing
        // 入力中の表示を求めた(Zenzai なしで済ませた)ことにする
        if typing, defersWhileTyping { deferredPending = true }
    }

    /// 入力中の表示を Zenzai なしで求めたことにし，打鍵の合間の変換(performDeferredConversion)を待たせる
    public var defersWhileTyping = false
    /// 打鍵の合間の変換を求めたときに呼ぶ(テストで時計を進めて，長くかかったことにする)
    public var onDeferredConversion: (() -> Void)?
    public private(set) var deferredConversionCount = 0
    private var deferredPending = false

    public var hasDeferredConversion: Bool { deferredPending }

    public func performDeferredConversion() {
        deferredPending = false
        deferredConversionCount += 1
        onDeferredConversion?()
    }

    /// 打鍵の経路で変換を待たせない作り(setDeferring)をまねるか．true なら，待たない設定のあいだ，まだ届いていない読みには
    /// 空(読みのもっともらしさは -∞)を返し，deliverDeferred で届ける
    public var supportsDeferring = false
    private var deferring = false
    private var deferredMiss = false
    private var delivered: Set<String> = []
    /// 待たずに裏へ回した読み(届ける前)．もっともらしさは「p:読み」
    public private(set) var pendingDeferred: [String] = []
    private var arrivalObserver: (@MainActor () -> Void)?

    public func setDeferring(_ deferring: Bool) { self.deferring = deferring && supportsDeferring }
    public func consumeDeferredMiss() -> Bool {
        defer { deferredMiss = false }
        return deferredMiss
    }
    public func setArrivalObserver(_ observer: (@MainActor () -> Void)?) { arrivalObserver = observer }

    /// 打鍵が止まったあとに使う変換を裏で求めるよう頼まれた読み(prefetchCandidates)
    public private(set) var prefetched: [String] = []
    public func prefetchCandidates(for reading: String) -> Bool {
        guard supportsDeferring, !reading.isEmpty, !delivered.contains(reading) else { return true }
        prefetched.append(reading)
        if !pendingDeferred.contains(reading) { pendingDeferred.append(reading) }
        return false
    }

    /// 裏へ回した読みを届ける(届いたものがあれば，届いたときの処理を呼ぶ)
    public func deliverDeferred() {
        guard !pendingDeferred.isEmpty else { return }
        delivered.formUnion(pendingDeferred)
        pendingDeferred = []
        arrivalObserver?()
    }

    /// 待たずに裏へ回すなら true．待って求めたものは届いたことにする
    private func defers(_ key: String) -> Bool {
        guard supportsDeferring else { return false }
        guard deferring, !delivered.contains(key) else {
            delivered.insert(key)
            pendingDeferred.removeAll { $0 == key }
            return false
        }
        deferredMiss = true
        if !pendingDeferred.contains(key) { pendingDeferred.append(key) }
        return true
    }

    /// 打鍵が止まる前の表示だけに使う変換(AI モデルが遅い環境の，AI モデルを使わない変換)．無い読みは table と同じ
    public var typingTable: [String: [(text: String, readingCount: Int?)]] = [:]

    public func candidates(for reading: String) -> [Candidate] {
        // 本物と同じく，空の読みには空の配列を返す
        guard !reading.isEmpty else {
            requests.append((reading, typing))
            return []
        }
        if defers(reading) { return [] }
        requests.append((reading, typing))
        return ((typing ? typingTable[reading] : nil) ?? table[reading] ?? []).enumerated().map { index, entry in
            var candidate = Candidate(text: entry.text, readingCount: entry.readingCount ?? reading.count, origin: .engine(id: index), score: scores[reading] ?? 0,
                                      trailingWord: trailingWords[entry.text], words: candidateWords[entry.text] ?? [])
            candidate.isLearned = learnedTexts.contains(entry.text)
            return candidate
        }
    }

    /// 読みごとの語の並び(文節の区切りを決める)
    public var words: [String: [Candidate.Word]] = [:]
    public var languageModelScores: [String: Double] = [:]
    public var predictionTexts: [String: [String]] = [:]
    /// 辞書だけを引いた候補(文節の先頭の語を選び直すときに使う)．無い読みは candidates と同じ
    public var dictionaryTable: [String: [String]] = [:]
    public func dictionaryCandidates(for reading: String) -> [Candidate] {
        dictionaryTable[reading]?.enumerated().map { Candidate(text: $0.element, readingCount: reading.count, origin: .engine(id: 5000 + $0.offset)) }
            ?? candidates(for: reading)
    }
    /// 前に選んで学習した語の表記
    public var learnedTexts: Set<String> = []
    public func segmentationWords(for reading: String) -> [Candidate.Word] { words[reading] ?? [] }
    /// 辞書に 1 語としてある語の表記
    public var listedWords: Set<String> = []
    public func alignedWords(of text: String, reading: String) -> [Candidate.Word]? {
        listedWords.contains(text) ? [Candidate.Word(text: text, readingCount: reading.count)] : nil
    }
    /// 文ごとの言語モデルの点．無い文は 0(どの文も同じ点)．nil ならデータが無いものとして振る舞う
    public var sentenceScoreTable: [String: Double]? = [:]
    public func sentenceScores(of texts: [String]) -> [Double]? { sentenceScoreTable.map { table in texts.map { table[$0] ?? 0 } } }
    /// 語の区切りを裏で求める作り(prepareSegmentationWords)をまねるとき，求め終えるまでに呼び直す回数．0 なら手元にあるものとして返す
    public var segmentationPreparationDelay = 0
    public func prepareSegmentationWords(for reading: String) -> Bool {
        guard segmentationPreparationDelay > 0 else { return true }
        segmentationPreparationDelay -= 1
        return false
    }
    public func languageModelScores(forKeys keys: [String]) -> [Double?] { keys.map { languageModelScores[$0] } }
    /// 確定した履歴(学習)にある予測の語句
    public var learnedPredictions: Set<String> = []
    /// 予測の語句の読み(語句ごと)．無い語句は読みを教えない
    public var predictionReadings: [String: String] = [:]
    /// 予測をエンジンの候補(確定すると学ぶ)にするか．既定は学ばない候補
    public var predictionsAreLearnable = false
    public func predictions(for reading: String) -> [Candidate] {
        (predictionTexts[reading] ?? []).enumerated().map { index, text in
            var candidate = Candidate(text: text, readingCount: reading.count, origin: predictionsAreLearnable ? .engine(id: 2000 + index) : .variant(.hiragana))
            candidate.isLearned = learnedPredictions.contains(text)
            candidate.reading = predictionReadings[text]
            return candidate
        }
    }
    public func plausibility(of reading: String) -> Double {
        if defers("p:" + reading) { return -.infinity }
        if let score = scores[reading] { return score }
        // 動作の名詞を置いた文は，決めていなければ，名詞を置いた文と同じ点にする
        if reading.contains(DefaultSettings.englishActionPlaceholder) {
            return plausibility(of: reading.replacing(DefaultSettings.englishActionPlaceholder, with: DefaultSettings.englishWordPlaceholder))
        }
        // 英単語の代わりに名詞を置いた文(EnglishSentence)は，決めていなければ，前と後ろの読みの点の和にする
        let parts = reading.components(separatedBy: DefaultSettings.englishWordPlaceholder)
        if parts.count == 2 { return parts.reduce(0) { $0 + ($1.isEmpty ? 0 : plausibility(of: $1)) } }
        // ローマ字として読めずに残った英字があれば，本物のエンジンと同じくもっともらしくない
        if table[reading] == nil, reading.contains(where: { $0.isASCII && $0.isLetter && $0.isLowercase }) { return DefaultSettings.unconvertiblePlausibility }
        // 点を決めていなければ，訂正の候補の読みは辞書でも支持するものとする
        if corrections.values.joined().contains(where: { $0.cost > 0 && KanaWidth.hiragana(from: $0.reading) == reading }) { return Self.supportedPlausibility }
        return table[reading] == nil ? -.infinity : 0
    }
    private static let supportedPlausibility = 100.0
    /// 打ったキーごとの，打ち間違いを直した読みの候補
    public var corrections: [String: [ReadingCorrection]] = [:]
    public func typoCorrections(forKeys keys: String) -> [ReadingCorrection] { corrections[keys] ?? [] }
    public private(set) var leftContext: String?
    public func setLeftContext(_ text: String?) { leftContext = text }
    public func didCommit(_ candidate: Candidate) {
        committedAnyInComposition = true
        committed.append(candidate)
        // 本物と同じく，学習を使わない変換で確定した語は学ばない(取り消すものに数えない)
        if !learningSuspended { committedInComposition.append(candidate) }
    }
    public func didCommitWithoutLearning(_ candidate: Candidate) {
        committedAnyInComposition = true
        committedWithoutLearning.append(candidate)
    }

    /// 学ばせずに確定した候補と，全体を 1 つとして学ばせた語句
    public private(set) var committedWithoutLearning: [Candidate] = []
    public private(set) var learnedPhrases: [String] = []

    /// 語句を学ぶかを決めた記録(消したか)
    public private(set) var settledPhrases: [Bool] = []
    /// 選び直した候補として渡された語句
    public private(set) var chosenPhrases: [String] = []
    private var awaitsPhrase = false
    public func settleLastPhrase(erased: Bool) {
        guard awaitsPhrase else { return }
        awaitsPhrase = false
        settledPhrases.append(erased)
    }

    public func learnPhrase(_ candidates: [Candidate], chosen: Bool) {
        guard !learningSuspended else { return }
        awaitsPhrase = true
        if chosen { chosenPhrases.append(candidates.map(\.text).joined()) }
        learnedPhrases.append(candidates.map(\.text).joined())
        committedInComposition += candidates
    }
    /// 取り込んだ辞書から渡された語(最後に渡されたもの)
    public private(set) var auxiliaryWords: [AuxiliaryWord] = []
    public func setAuxiliaryWords(_ words: [AuxiliaryWord]) { auxiliaryWords = words }
    public func endComposition() {
        endCount += 1
        delivered = []
        pendingDeferred = []
        learningSuspended = false
        // 本物と同じく，学ばなかった入力も最後の確定にする
        if committedAnyInComposition { lastCommitted = committedInComposition }
        committedAnyInComposition = false
        committedInComposition = []
    }

    /// 学習から消した候補
    public private(set) var forgotten: [Candidate] = []
    /// 学習を使わずに変換しているか(入力を終えると戻る)
    public private(set) var learningSuspended = false
    /// 学習を使わずに変換したことがあるか
    public private(set) var suspendCount = 0
    private var committedInComposition: [Candidate] = []
    private var committedAnyInComposition = false
    private var lastCommitted: [Candidate] = []
    /// 確定を取り消して，最後に確定した入力の候補を戻した回数
    public private(set) var reopenCount = 0
    public func reopenLastCommit() { reopenCount += 1 }

    public func forget(_ candidate: Candidate) { forgotten.append(candidate) }
    /// 読みの一部だけを学習から消したときの，候補と読みの範囲
    public private(set) var forgottenRanges: [(text: String, range: Range<Int>)] = []
    public func forget(_ candidate: Candidate, readingRange range: Range<Int>) { forgottenRanges.append((candidate.text, range)) }

    public func forgetLastCommit() -> Bool {
        guard !lastCommitted.isEmpty else { return false }
        forgotten += lastCommitted
        lastCommitted = []
        return true
    }

    public func suspendLearningUntilEnd() {
        learningSuspended = true
        suspendCount += 1
    }
}

@MainActor
public final class FakeLexicon: EnglishLexicon {
    public var words: Set<String>
    public var suggestionTable: [String: [String]]
    /// 小文字で打った語の決まった書き方(「iphone」→ iPhone)
    public var spellings: [String: String] = [:]

    /// 日本語の文の中に出る割合の対数(DefaultSettings.uncountedEnglishWordLogRatio と違う語だけ)
    public var logRatios: [String: Double] = [:]

    public init(words: Set<String> = [], suggestions: [String: [String]] = [:]) {
        self.words = words
        self.suggestionTable = suggestions
    }

    /// 日本語の書き方のほうが多く使われる語
    public var japaneseWords: Set<String> = []
    public func isOftenerJapanese(_ word: String) -> Bool { japaneseWords.contains(word) }
    /// 読みが日本語の書き方としてありえない語
    public var impossibleReadings: Set<String> = ["file", "save", "hello", "line"]
    public func hasImpossibleReading(_ word: String) -> Bool { impossibleReadings.contains(word) }
    public func logRatio(of word: String) -> Double { logRatios[word] ?? DefaultSettings.uncountedEnglishWordLogRatio }

    /// OS のスペルチェッカーだけが知る語
    public var spellCheckerOnlyWords: Set<String> = []
    public func isListed(_ word: String) -> Bool { !spellCheckerOnlyWords.contains(word) }

    public func isWord(_ text: String) -> Bool { words.contains(text.lowercased()) }
    public func spelling(of word: String) -> String? { spellings[word] }
    public func suggestions(for text: String) -> [String] { suggestionTable[text] ?? [] }
}

@MainActor
public final class FakeSettings: SettingsStoring {
    public var current: Settings

    public init(_ settings: Settings = DefaultSettings.settings) {
        self.current = settings
    }

    /// 起動したときに開けず，次に変えるときに読めた設定のファイルの代わり．入れておくと，本物(FileSettingsStore)と同じく，変える前に読む
    public var lateFile: Settings?

    public func update(_ change: (inout Settings) -> Void) throws {
        if let lateFile { current = lateFile }
        lateFile = nil
        change(&current)
    }
}

/// メモリの中だけに持つ直した変換の記録．本物(FileCorrectionLedgerStore)と同じく，学習が無効なら空を返し，有効でなければ書かない
@MainActor
public final class FakeCorrectionLedgerStore: CorrectionLedgerStoring {
    private let settings: any SettingsReading
    private var stored = CorrectionLedger()
    public private(set) var flushCount = 0

    public init(settings: any SettingsReading) {
        self.settings = settings
    }

    public var ledger: CorrectionLedger { settings.current.learning == .disabled ? CorrectionLedger() : stored }

    public func update(_ change: (inout CorrectionLedger) -> Void) {
        guard settings.current.learning == .enabled else { return }
        change(&stored)
    }

    public func flush() { flushCount += 1 }
    public func removeAll() { stored = CorrectionLedger() }
    public func remove(where matches: (CorrectionRecord) -> Bool) { stored.remove(where: matches) }
    public private(set) var learningNoticeShown = false
    public func markLearningNoticeShown() { learningNoticeShown = true }
    public private(set) var shownProposals: Set<CorrectionStyleProposal> = []
    public func proposalShown(_ proposal: CorrectionStyleProposal) -> Bool { shownProposals.contains(proposal) }
    public func markProposalShown(_ proposal: CorrectionStyleProposal) { shownProposals.insert(proposal) }
}

/// メモリの中だけに持つ，変換器が学習した語句
@MainActor
public final class FakeLearnedPhrases: LearnedPhraseStoring {
    public private(set) var phrases: [LearnedEntry]

    public init(_ phrases: [LearnedEntry] = []) { self.phrases = phrases }

    public func learnedPhrases() -> [LearnedEntry] { phrases }
    public func forget(_ removed: [LearnedEntry]) { phrases.removeAll { phrase in removed.contains { $0.text == phrase.text } } }
}

/// 決まった日付を返す暦．2026 年 10 月 26 日(月) 14:05 を今日とし，ずらした日は日だけを足す(月をまたがない範囲で使う)
@MainActor
public final class FakeCalendar: CalendarReading {
    public init() {}
    public func now() -> CalendarDate { CalendarDate(year: 2026, month: 10, day: 26, weekday: 2, hour: 14, minute: 5) }
    public func day(offsetFromToday offset: Int) -> CalendarDate {
        CalendarDate(year: 2026, month: 10, day: 26 + offset, weekday: (2 + offset - 1) % 7 + 1)
    }
}

/// 辞書の id と語ごとに決まったまとまりを返す連想の辞書(R-18)．本物の索引のファイルと同じく，まとまりの語は引いた語を除いたもの
@MainActor
public final class FakeAssociationLookup: AssociationLookup {
    public var groups: [String: [String: [AssociationGroup]]]
    /// 引いた語(引いた順)
    public private(set) var queries: [String] = []

    public init(_ groups: [String: [String: [AssociationGroup]]] = [:]) {
        self.groups = groups
    }

    public func groups(for word: String, in dictionary: AssociationDictionary) -> [AssociationGroup] {
        queries.append(word)
        return groups[dictionary.id]?[word] ?? []
    }
}

/// 決まった意味の辞書を返す(R-08)
@MainActor
public final class FakeUsageDictionaryProvider: UsageDictionaryProviding {
    public let usageDictionary: UsageDictionary?

    public init(_ dictionary: UsageDictionary?) {
        usageDictionary = dictionary
    }
}

/// 決まった語を返す同梱の英語の語の辞書(R-24)
@MainActor
public final class FakeEnglishTermProvider: EnglishTermProviding {
    public let englishTerms: EnglishTermDictionary?

    public init(_ terms: [String]) {
        self.englishTerms = EnglishTermDictionary(terms: terms)
    }

    /// 語のファイルの中身から作る(かなの読みを持つ行を入れるとき)
    public init(text: String) {
        self.englishTerms = EnglishTermDictionary(text: text)
    }
}

/// 絵文字のデータの代わり．読みごとの絵文字と名前を返し，確定した絵文字と読みを覚える
@MainActor
public final class FakeEmoji: EmojiLooking {
    public let table: [String: [String]]
    public let names: [String: String]
    public private(set) var committed: [(emoji: String, reading: String)] = []

    public init(_ table: [String: [String]], names: [String: String] = [:]) {
        self.table = table
        self.names = names
    }

    /// 文節の語(word)は覚えておく(テストで確かめる)．照らし合わせはパレットのデータ(EmojiRelevance)でするので，ここでは読みだけで引く
    public private(set) var words: [String: EmojiWord] = [:]
    public func emoji(for reading: String, word: EmojiWord, limit: Int) -> [String] {
        words[reading] = word
        return Array((table[reading] ?? []).prefix(limit))
    }
    public func name(of emoji: String) -> String? { names[emoji] }
    public func didCommit(_ emoji: String, reading: String) { committed.append((emoji, reading)) }
}

/// 決まったデータを渡すパレットのデータ(R-26)．index を nil にすると読み込み中として振る舞う
@MainActor
public final class FakePaletteCatalog: PaletteCatalogProviding {
    public var index: PaletteIndex?

    /// kanji は漢字のパレットのデータ(data/palette/kanji.tsv の形)
    public init(_ text: String, kanji: String = "") {
        self.index = PaletteIndex(catalog: PaletteCatalog(text: text), kanji: KanjiTable(text: kanji))
    }
}

/// メモリの中だけに持つパレットの使い方
@MainActor
public final class FakePaletteUsageStore: PaletteUsageStoring {
    public private(set) var usage: PaletteUsage
    public private(set) var saveCount = 0

    public init(_ usage: PaletteUsage = PaletteUsage()) {
        self.usage = usage
    }

    public func update(_ change: (inout PaletteUsage) -> Void) {
        let before = usage
        change(&usage)
        if usage != before { saveCount += 1 }
    }
}

/// 表記ごとの点数をデータから返す採点(検証木の代わり)．問い合わせを覚える
@MainActor
public final class FakeCandidateScorer: CandidateScoring {
    /// 表記 → 点数．無い表記は nil(採点できなかった)
    public var table: [String: Double]
    public private(set) var requests: [(texts: [String], reading: String, before: String, after: String)] = []

    public init(_ table: [String: Double] = [:]) {
        self.table = table
    }

    /// 採点が遅い環境として振る舞うか
    public var prefersPrecomputedScores = false
    /// scores で答えた問い(cachedScores が答える)
    private var answered: Set<[String]> = []

    public func scores(of texts: [String], reading: String, before: String, after: String) -> [Double?] {
        requests.append((texts, reading, before, after))
        answered.insert([reading, before, after] + texts)
        return texts.map { table[$0] }
    }

    public func cachedScores(of texts: [String], reading: String, before: String, after: String) -> [Double?]? {
        answered.contains([reading, before, after] + texts) ? texts.map { table[$0] } : nil
    }
}

/// 表記ごとの対数確率をデータから返す採点(SentenceScoring)．問い合わせを覚える
@MainActor
public final class FakeSentenceScorer: SentenceScoring {
    /// 表記 → 対数確率．無い表記は nil(採点できなかった)
    public var table: [String: Double]
    public var scoresTogether: Bool
    public private(set) var requests: [(texts: [String], reading: String, leftContext: String)] = []
    /// 問い合わせのたびに呼ぶ(ほかの問い合わせとの順を確かめるため)
    public var onRequest: (([String]) -> Void)?

    public init(_ table: [String: Double] = [:], scoresTogether: Bool = true) {
        self.table = table
        self.scoresTogether = scoresTogether
    }

    public func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]? {
        requests.append((texts, reading, leftContext))
        onRequest?(texts)
        return texts.map { table[$0] }
    }
}

/// 決まった表記を合議の結果として重ねるもの(ADR 0016 の案 2)．求め終えると，FakeConverter の読みの候補の先頭(first)か 2 番目に表記を入れる
@MainActor
public final class FakeCandidateFuser: CandidateFusing {
    private let converter: FakeConverter
    /// 読み → (重ねる表記, 第 1 候補にするか)
    public var results: [String: (text: String, first: Bool)]
    /// 求め終えるまでの歩の数
    public var stepsToFinish: Int
    /// 合議が遅い環境として振る舞うか
    public var prefersPrecomputedFusion = false
    /// 読みごとに進めた歩の数
    public private(set) var steps: [String: Int] = [:]
    /// prepareFusion で一度に求めた読み
    public private(set) var prepared: [String] = []
    private var finished: Set<String> = []
    /// 読み → 合議の点数の差(fusionOutcome の margin)．無い読みは nil(採点できなかった)
    public var margins: [String: Double] = [:]
    private var outcomes: [String: FusionOutcome] = [:]
    /// 読み → 点数を足して並べた表記(よい順)．求め終えると，FakeConverter の読みの候補の先頭にこの順で入れる(results より優先する)
    public var rankings: [String: [String]] = [:]
    private var ranked: [String: [Candidate]] = [:]

    public init(converter: FakeConverter, results: [String: (text: String, first: Bool)], stepsToFinish: Int = 3) {
        self.converter = converter
        self.results = results
        self.stepsToFinish = stepsToFinish
    }

    public func prepareFusion(for reading: String, keepingFirst: Bool) {
        guard !finished.contains(reading) else { return }
        prepared.append(reading)
        finish(reading, keepingFirst: keepingFirst)
    }

    public func advanceFusion(for reading: String) -> Bool {
        guard !finished.contains(reading) else { return true }
        steps[reading, default: 0] += 1
        if steps[reading, default: 0] >= stepsToFinish { finish(reading) }
        return finished.contains(reading)
    }

    public func hasFusion(for reading: String) -> Bool {
        finished.contains(reading)
    }

    /// 求め終えていない読みは nil，結果を持たない読みは一致，持つ読みは違った(第 1 候補にしたかは results の first)
    public func fusionOutcome(for reading: String) -> FusionOutcome? {
        finished.contains(reading) ? outcomes[reading] ?? .agreed : nil
    }

    public func fusionRanking(for reading: String) -> [Candidate] {
        ranked[reading] ?? []
    }

    private func finish(_ reading: String, keepingFirst: Bool = false) {
        finished.insert(reading)
        if var texts = rankings[reading] {
            let entries = converter.table[reading] ?? []
            // 第 1 候補を替えないよう頼まれたら，今の第 1 候補を並びの先頭に移す
            if keepingFirst, let current = entries.first?.text, let index = texts.firstIndex(of: current) { texts.insert(texts.remove(at: index), at: 0) }
            let leading = texts.map { text -> (text: String, readingCount: Int?) in (text, nil) }
            converter.table[reading] = leading + entries.filter { !texts.contains($0.text) }
            ranked[reading] = texts.map { Candidate(text: $0, readingCount: reading.count, origin: .engine(id: 3000)) }
            return
        }
        guard var result = results[reading] else { return }
        if keepingFirst { result.first = false }
        // converter.candidates(for:) は求めた読みを記録するので，データを直に引く
        if let entry = converter.table[reading]?.first(where: { ($0.readingCount ?? reading.count) == reading.count }) {
            let current = Candidate(text: entry.text, readingCount: reading.count, origin: .engine(id: 0), words: converter.candidateWords[entry.text] ?? [])
            let challenger = Candidate(text: result.text, readingCount: reading.count, origin: .engine(id: 3000),
                                       words: converter.candidateWords[result.text] ?? [])
            outcomes[reading] = .differs(challenger: challenger, current: current, adopted: result.first, margin: margins[reading])
        }
        var entries = (converter.table[reading] ?? []).filter { $0.text != result.text }
        entries.insert((result.text, nil), at: result.first ? 0 : min(1, entries.count))
        converter.table[reading] = entries
    }
}

/// メモリの中に一覧を持つ，リンクした辞書の一覧の保存先．failsToSave を立てると保存に失敗する
@MainActor
public final class FakeLinkedDictionaryListStore: LinkedDictionaryListStoring {
    public struct SaveFailed: Error {}
    public var list: [LinkedDictionary]
    public var failsToSave = false

    public init(_ list: [LinkedDictionary] = []) {
        self.list = list
    }

    public func load() -> [LinkedDictionary] { list }
    public func save(_ list: [LinkedDictionary]) throws {
        if failsToSave { throw SaveFailed() }
        self.list = list
    }
}

/// メモリの中にファイルを持つ，リンクした辞書のファイルを読むフェイク．パスごとに内容か失敗を置き，読んだ回数を数える．
/// 本物の実装と同じく，メインスレッドを使わずに答える(ほかのテストがメインスレッドを長く使っていても，待つ時間の上限を過ぎない)．
/// hold したパスの確認は release するまで返らない(応えないボリュームのファイルと，確認しているあいだの一覧の変更を試すのに使う)
public actor FakeLinkedDictionaryFiles: LinkedDictionaryFileReading {
    private struct File {
        var stamp: LinkedDictionaryFileStamp
        var result: Result<LinkedDictionaryContent, LinkedDictionaryFailure>
    }

    private var files: [String: File] = [:]
    public private(set) var readCount = 0
    private var stampCounts: [String: Int] = [:]
    private var held: Set<String> = []
    private var gates: [String: [CheckedContinuation<Void, Never>]] = [:]
    /// hold したパスの確認が始まるのを待っているもの
    private var holdWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    /// ファイルを置く(書き換える)．modifiedAt は更新時刻(秒)
    public func put(_ path: String, _ entries: [UserDictionaryEntry], modifiedAt: TimeInterval, size: Int? = nil) {
        files[path] = File(stamp: LinkedDictionaryFileStamp(modifiedAt: Date(timeIntervalSince1970: modifiedAt), size: size ?? entries.count),
                           result: .success(LinkedDictionaryContent(entries: entries)))
    }

    /// 読むと失敗するファイルを置く
    public func putFailure(_ path: String, _ failure: LinkedDictionaryFailure, modifiedAt: TimeInterval) {
        files[path] = File(stamp: LinkedDictionaryFileStamp(modifiedAt: Date(timeIntervalSince1970: modifiedAt), size: 0), result: .failure(failure))
    }

    /// 読むと失敗するファイルを，更新時刻もサイズも変えずに読めるようにする(権限を直したとき)
    public func makeReadable(_ path: String, _ entries: [UserDictionaryEntry]) {
        files[path]?.result = .success(LinkedDictionaryContent(entries: entries))
    }

    /// ファイルを削除する
    public func remove(_ path: String) {
        files[path] = nil
    }

    /// このパスの確認を，release するまで返さない
    public func hold(_ path: String) {
        held.insert(path)
    }

    /// 止めていた確認を返す．返すのは release したときのファイルの値
    public func release(_ path: String) {
        held.remove(path)
        for gate in gates.removeValue(forKey: path) ?? [] { gate.resume() }
    }

    /// hold したパスの確認が始まり，返らずに止まるまで待つ．始まったかを繰り返し聞くと，スレッドの少ない機械でほかの仕事を遅らせる
    public func waitUntilHolding(_ path: String) async {
        guard gates[path]?.isEmpty != false else { return }
        await withCheckedContinuation { holdWaiters[path, default: []].append($0) }
    }

    /// このパスの確認を始めた回数
    public func stampCount(of path: String) -> Int {
        stampCounts[path, default: 0]
    }

    public func stamp(ofPath path: String) async -> LinkedDictionaryFileStamp? {
        stampCounts[path, default: 0] += 1
        if held.contains(path) {
            await withCheckedContinuation {
                gates[path, default: []].append($0)
                for waiter in holdWaiters.removeValue(forKey: path) ?? [] { waiter.resume() }
            }
        }
        return files[path]?.stamp
    }

    public func read(path: String) throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        readCount += 1
        guard path.hasPrefix("/") else { throw .invalidPath }
        guard let file = files[path] else { throw .missing }
        return try file.result.get()
    }
}
