import HajimeDomain

/// 英字で打った 1 語を英語にするか日本語にするかを見分ける(R-05 の英字入力(自動)，R-02 のローマ字入力の英単語)．
/// 英語の辞書・ローマ字として読めるか・読みを変換したときのもっともらしさ・不適切な語かを調べ，WordLanguageJudge で決める
@MainActor
final class WordLanguageClassifier {
    private let lexicon: any EnglishLexicon
    private let converter: any KanaKanjiConverting
    private let settings: any SettingsReading
    /// 調べた結果．同じ語を打鍵ごとに何度も調べない．多くなったら捨てる
    private var cache: [String: WordLanguageJudge.Evidence] = [:]
    /// 英語の辞書にあるかを調べた結果．英語と日本語に分けるとき(MixedWordSplit)に，同じ並びを打鍵ごとに何度も調べない
    private var wordCache: [String: Bool] = [:]
    /// 英単語と日本語の点の差を求めた結果(englishAdvantage)
    private var advantageCache: [String: Double] = [:]

    init(lexicon: any EnglishLexicon, converter: any KanaKanjiConverting, settings: any SettingsReading) {
        self.lexicon = lexicon
        self.converter = converter
        self.settings = settings
    }

    /// - Parameter isWholeInput: 打ったもの全体がこの語か(WordLanguageJudge.isWholeInput)
    func language(of keys: String, context: WordLanguageContext, mode: WordLanguageJudge.Mode, isWholeInput: Bool = false) -> WordLanguage {
        var judge = WordLanguageJudge(settings: settings.current.wordLanguage, mode: mode, japaneseReadingLength: settings.current.englishSkipLength)
        judge.isWholeInput = isWholeInput
        if let light = evidenceWithoutConversion(for: keys, mode: mode) { return judge.decide(light, context: context) }
        var evidence = evidence(for: keys)
        // 英単語と日本語の点の差を見るのは，ローマ字入力で前が英語の，英語の文であまり使わない語だけ(WordLanguageJudge.decide の 5)．
        // 変換が増えるので，そのときだけ求める
        if mode == .japaneseFirst, context == .afterEnglish, !WordLanguageJudge.isCommonEnglish(evidence) {
            evidence.englishAdvantage = englishAdvantage(of: evidence)
        }
        return judge.decide(evidence, context: context)
    }

    /// 英語の辞書の語を，英単語とみなしたときのもっともらしさが，ローマ字として読んだ日本語を上回る差(WordLanguageJudge.Evidence.englishAdvantage)．
    /// 前の英字の語のあとの日本語は，そこから新しく始まる語(「hello」+「漢字」)とも，前の語に付く語(「Mac」+「かな」)とも読めるので，両方の読み方で比べて，
    /// 英単語に近いほうの差にする．前の英字の語は，英単語を含む文の点と同じく名詞(DefaultSettings.englishWordPlaceholder)に置き換える．
    /// 1 つの読み方だけでは，日本語に倒れる英単語がある(「make」→ まけ は語だけでは -4.5，名詞に続けると -0.6．「you」→ よう は語だけで -1.6，
    /// 名詞に続けると データ用 で -8.4)．言語モデルで確かめないので外来語の記録は使わない
    private func englishAdvantage(of evidence: WordLanguageJudge.Evidence) -> Double? {
        guard evidence.isEnglishWord, let reading = evidence.reading else { return nil }
        if let cached = advantageCache[evidence.keys] { return cached }
        let noun = DefaultSettings.englishWordPlaceholder
        let alone = EnglishSentence(converter: converter, lexicon: lexicon, japanese: reading, usesLanguageModel: false, loanwords: LoanwordMemo())
            .advantage(before: "", word: evidence.keys, after: "", above: -.infinity)
        let attached = EnglishSentence(converter: converter, lexicon: lexicon, japanese: noun + reading, usesLanguageModel: false, loanwords: LoanwordMemo())
            .advantage(before: noun, word: evidence.keys, after: "", above: -.infinity)
        // どちらかが比べられなければ(もっともらしさがまだ分からないときも)，比べられないものとして覚えない(今までどおり英語にする)
        guard let alone, let attached else { return nil }
        let value = max(alone, attached)
        if advantageCache.count >= DefaultSettings.maximumWordLanguageCache { advantageCache = [:] }
        advantageCache[evidence.keys] = value
        return value
    }

    /// 語を見分ける(language)ときに変換して調べる読み．変換を求めずに決まる語，前に調べた語，ローマ字として読めない語では nil．
    /// 打鍵が止まったときに見分ける語の変換を，前もって裏で求めておくのに使う(InputSession.prepareSettle)
    func readingToConvert(for keys: String, mode: WordLanguageJudge.Mode) -> String? {
        guard cache[keys] == nil, evidenceWithoutConversion(for: keys, mode: mode) == nil else { return nil }
        return Self.reading(of: keys)
    }

    /// 変換を求めなくても決まる語の手がかり．変換が要る語は nil．
    ///
    /// ローマ字入力で英語の辞書にない長い語(文をまるごと打った並びなど)は，読みのもっともらしさも不適切な語かも見ずに日本語と決まる
    /// (WordLanguageJudge.decide)．その語のために読みを 2 回変換すると，確定のたびに文の長さだけ待たせるので，求めずに決める．
    /// 変換の結果(不適切な語か)を見る語は，短い語，英字の語のあとによく続く語，読みが短い語，英語の辞書にある語
    private func evidenceWithoutConversion(for keys: String, mode: WordLanguageJudge.Mode) -> WordLanguageJudge.Evidence? {
        guard mode == .japaneseFirst, cache[keys] == nil, let reading = Self.reading(of: keys) else { return nil }
        let isWord = keys.allSatisfy({ $0.isASCII && $0.isLetter }) && isEnglishWord(keys)
        guard !isWord, keys.count > DefaultSettings.maximumJapaneseFirstShortWordLength, !TypoCorrectionRule.isWordAfterEnglish(reading),
              reading.count > settings.current.englishSkipLength else { return nil }
        return WordLanguageJudge.Evidence(keys: keys, isEnglishWord: false, reading: reading, plausibilityPerCharacter: nil, isOffensive: false)
    }

    /// 英語の辞書にある語か
    func isEnglishWord(_ keys: String) -> Bool {
        if let cached = wordCache[keys] { return cached }
        let value = lexicon.isWord(keys)
        if wordCache.count >= DefaultSettings.maximumEnglishWordCache { wordCache = [:] }
        wordCache[keys] = value
        return value
    }

    /// ローマ字として読めれば，その読み
    static func reading(of keys: String) -> String? {
        // 大文字を含む語は英語として打ったもの(「Documents」)
        guard !keys.isEmpty, keys.allSatisfy({ ($0.isASCII && $0.isLetter && $0.isLowercase) || $0 == "-" }) else { return nil }
        var composition = Composition()
        for key in keys { composition.insertRomaji(key) }
        guard !composition.containsInvalidRomaji, composition.isSettled else { return nil }
        return composition.conversionReading
    }

    func evidence(for keys: String) -> WordLanguageJudge.Evidence {
        if let cached = cache[keys] { return cached }
        let reading = Self.reading(of: keys)
        let plausibility = reading.map { converter.plausibility(of: $0) / Double(max($0.count, 1)) }
        let offensive = reading.map { reading in
            OffensiveWords.isOffensive(reading: reading)
                || converter.candidates(for: reading).first.map { OffensiveWords.isOffensive(text: $0.text) } == true
        } ?? false
        let letters = keys.allSatisfy { $0.isASCII && $0.isLetter }
        var evidence = WordLanguageJudge.Evidence(keys: keys, isEnglishWord: letters && lexicon.isWord(keys), reading: reading,
                                                  plausibilityPerCharacter: plausibility, isOffensive: offensive)
        evidence.hasImpossibleReading = lexicon.hasImpossibleReading(keys)
        if evidence.isEnglishWord { evidence.vocabularySize = lexicon.vocabularySize(of: keys) }
        if cache.count >= DefaultSettings.maximumWordLanguageCache { cache = [:] }
        cache[keys] = evidence
        return evidence
    }
}
