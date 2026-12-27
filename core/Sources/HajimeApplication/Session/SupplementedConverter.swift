import Foundation
import HajimeDomain

/// 変換エンジンの候補に，エンジンが出さない候補を足す．
///
/// - ユーザー辞書の語: 読みが一致すれば先頭に置く．登録した語は選びたい語なので．
///   リンクした辞書(LinkedDictionary)の単語も同じに扱い，ユーザー辞書の語のあとに並べる．
///   エンジンにもユーザー辞書を渡している(文の中の語として使うため)が，エンジンは辞書の語の続きになる読みしか
///   たどらないので，辞書に無い読みの語は出ない．読み全体が一致する語はここで確実に出す(同じ語は重ねない)
/// - 記号(SymbolDictionary): 「やじるし」→「→」など
/// - 日付と時刻(DateExpressions): 「きょう」→「2026/10/26」など
/// - 数字の書き方(NumberForms): 「21」→「㉑」，「2026」→「二〇二六」など．読みが数字だけのとき
/// - 計算(Calculator): 「1+2*3=」→「7」「1+2*3=7」．結果を先頭に置く(式を打って「=」を打つのは計算したいときなので)
/// - よくある読み違い(Misreadings): 「ふいんき」→「雰囲気」を 2 番目に置く
/// - 送り仮名(Okurigana): 本則か許容の選んだ方を先に並べる
/// - LaTeX のコマンド(LatexCommands): 「らむだ」→「\lambda」．設定でオンにしたときだけ．記号と同じ位置に差し込む
/// - 郵便番号(PostalCode): 「100-0001」→「東京都千代田区千代田」．区切りがあれば先頭に，無ければ 2 番目に置く(7 桁の数字のこともあるので)
/// - ユーザー辞書のローマ字の読み(「gh」→ GitHub)と，入れるときに中身を決める語(TextTemplate．「にちじ」→ `{datetime:...}`)
///
/// 変換の一覧と分岐図の文節(listCandidates・segmentCandidates)にだけ足すもの．打っているあいだ(ライブ変換)には出さず，第 1 候補にもしない
/// - 絵文字(EmojiLooking．設定の「文節を絵文字に変換」「語を絵文字に変換」): 文節の読みと同じ読みの絵文字(「びーる」→ 🍺)と，
///   文節の先頭の語を絵文字にして付属語を付けたもの(「ねこが」→ 🐈が)．設定の位置(EmojiPlacement)にまとめて置く．
///   エンジンの辞書から来る絵文字を含む候補は，どこでも除く(位置が定まらず，学習で第 1 候補になり，OS が描けない絵文字も混じるため)．
///   確定した絵文字は，その読みで選んだことを覚える(EmojiLooking.didCommit)
/// - コマンド(LauncherCommand): 読みが一致すれば 2 番目に「▶ 名前」を置く．候補のウィンドウでは印の代わりにアイコンとタグで見せる．選んで確定したときだけ動く(R-22)
/// - うろ覚えの語(LooseReadings): 「しゅみれーしょん」→「シミュレーション」
/// - 発音どおりに綴った英単語(PhoneticSpelling): 「ふぉと」→「photo」
///
/// - 英語の語の辞書の語(R-24．EnglishTerms): 「api」と打った読み「あぴ」→「API」，英字のまま確定させた「githubを使う」→「GitHubを使う」．
///   ローマ字として読めてしまった英語の語を英語で入れられるよう，読み全体がふつうの日本語の語(「そら」→ 空)でなければ第 1 候補にする．
///   ユーザー辞書と取り込んだ辞書の語(他の IME から取り込んだものを含む)よりは前に出さない
///
/// - 取り込んだ辞書の語(R-16): 読みの中の部分ごとに，効いている辞書から語を引いてエンジンに渡す(setAuxiliaryWords)．
///   どの辞書を効かせるかは DictionaryActivation が決める(アプリの条件，文脈の条件)
/// - 専門用語の辞書の語(R-29): 取り込んだ辞書と同じく，読みの中の部分ごとに，設定で使う分野の語を引いてエンジンに渡す．
///   点数は取り込んだ辞書の語より低く(DefaultSettings.termWordCost)，読みが通常の辞書の語と重なる語はさらに低くする(termOverlappingWordCost)．
///   同じ語が取り込んだ辞書にもあれば取り込んだ辞書の方を使う
///
/// - 直した変換の記録(文脈学習．R-33．CorrectionIndex): 読み全体の第 1 候補に，前に直した語があれば選んだ表記に替えて先頭に置く．
///   元の第 1 候補は 2 番目に残す．変換エンジンの変換(AI の補正を含む)のあとに当てるので，どちらが誤っていても利用者の直しが勝つ
///
/// 記号・日付・数字の書き方は上から DefaultSettings.symbolCandidateOffset 番目に差し込む．
/// 第 1 候補(ライブ変換で見える文字)は変えず，よく使う語より前に並ばないようにする
@MainActor
public final class SupplementedConverter: KanaKanjiConverting {
    private let base: any KanaKanjiConverting
    private let settings: any SettingsReading
    private let calendar: any CalendarReading
    private let postalCodes: (any PostalCodeLooking)?
    private let emoji: (any EmojiLooking)?
    /// 発音どおりに綴った英単語を確かめる英単語の辞書．無ければ探さない
    private let lexicon: (any EnglishLexicon)?
    /// 英語の語の辞書(R-24)．無ければ英語の語を足さない
    private let englishTerms: EnglishTerms?
    /// 読みごとに見つけたうろ覚えの語と英単語．入力を終えたときに捨てる
    private var listExtrasCache: [String: (loose: [String], phonetic: [String])] = [:]
    /// 候補に足した絵文字の候補の文字ごとに，絵文字と引いた読み．確定したときにどの読みで選んだかを知るため．入力を終えたときに捨てる
    private var emojiSources: [String: [EmojiSource]] = [:]
    /// 読みの絵文字を引いたときの第 1 候補(読みごと)．文の中で第 1 候補が変わったときだけ照らし合わせ直す(keepingRelevantEmoji)
    private var emojiFirstCandidates: [String: String] = [:]
    /// 今の入力を終えるまで学ばない(suspendLearningUntilEnd)．選んだ絵文字も覚えない
    private var learningSuspended = false
    /// 入力位置の前に文字があるか(左の文脈)．無ければ 1 語の名詞の第 1 候補を漢字にする(ContextlessNoun)
    private var hasLeftContext = false
    /// 入力位置の前の文字の末尾．直した変換の記録の場面を比べるのに使う
    private var leadingText = ""
    /// ユーザー辞書とリンクした辞書を読みで引くための索引．どちらかの単語が変わったときだけ作り直す
    private var dictionaryIndex: (source: [UserDictionaryEntry], linked: [UserDictionaryEntry], words: [String: [(word: String, comment: String)]]) = ([], [], [:])
    /// リンクした辞書の単語を返すもの．無ければリンクした辞書は使わない
    private let linkedDictionaries: (any LinkedDictionaryReading)?
    /// 直した変換の記録(文脈学習．R-33)．無ければ使わない
    private let corrections: (any CorrectionLedgerStoring)?
    /// 記録を文に当てるための索引．記録が変わったときだけ作り直す
    private var correctionIndex: (ledger: CorrectionLedger, index: CorrectionIndex)?
    /// 取り込んだ辞書を引くもの．無ければ取り込んだ辞書は使わない
    private let lookup: (any DictionaryLookup)?
    /// 専門用語の辞書を引くもの．無ければ専門用語の辞書は使わない
    private let terms: (any TermDictionaryLookup)?
    private var applicationID: String?
    /// 最近確定した，取り込んだ辞書の語の辞書の id(新しいものが後ろ)．文脈の条件に使う
    private var recentDictionaryCommits: [String] = []
    /// 今エンジンに渡している語と，その語の辞書の名前
    private var auxiliary: [AuxiliaryWord] = []
    /// 下調べの中か(prepares)
    private var isPreparing = false
    private var auxiliarySources: [DictionaryWord: Source] = [:]
    /// 読みごとに引いた語と，その語の辞書．効いている辞書か専門用語の分野が変わったときと，入力を終えたときに捨てる
    private var auxiliaryCache: (active: [DictionaryActivation.Active], fields: Set<TermField>, lookups: [String: Lookup]) = ([], [], [:])
    /// 最後に引いた読み．次の読みがその続きなら，打ち足した分だけを引く(長い読みで，打鍵ごとに読み全体を引き直さない)
    private var lastAuxiliaryReading: String?

    private struct Source {
        /// 取り込んだ辞書の id．専門用語の辞書なら nil(文脈の条件に数えない)
        var id: String?
        var name: String
        /// 読み全体と一致するときに，候補の前の方に差し込む位置．専門用語の辞書の，通常の辞書に同じ読みの語がある語は nil(差し込まない)
        var wholeReadingOffset: Int?
    }

    /// 絵文字の候補(「🐈が」)の元の絵文字(🐈)と，その絵文字を引いた読み(ねこ)
    private struct EmojiSource: Equatable {
        var emoji: String
        var reading: String
        /// 候補の読みの長さ(「ねこが」なら 3)
        var readingCount: Int
    }

    private struct Lookup {
        var words: [AuxiliaryWord]
        var sources: [DictionaryWord: Source]
        /// 語ごとの，いちばん優先度の高い辞書の値．読みを打ち足したときに，足した分だけを引いて重ねるのに使う
        var best: [DictionaryWord: Float] = [:]
    }

    public init(_ base: any KanaKanjiConverting, settings: any SettingsReading, calendar: any CalendarReading,
                postalCodes: (any PostalCodeLooking)? = nil, dictionaries: (any DictionaryLookup)? = nil, terms: (any TermDictionaryLookup)? = nil,
                emoji: (any EmojiLooking)? = nil, lexicon: (any EnglishLexicon)? = nil, englishTerms: EnglishTerms? = nil,
                linkedDictionaries: (any LinkedDictionaryReading)? = nil, corrections: (any CorrectionLedgerStoring)? = nil) {
        self.base = base
        self.corrections = corrections
        self.linkedDictionaries = linkedDictionaries
        self.terms = terms
        self.lexicon = lexicon
        self.englishTerms = englishTerms
        self.settings = settings
        self.calendar = calendar
        self.postalCodes = postalCodes
        self.emoji = emoji
        self.lookup = dictionaries
        // 合議が候補を並べるとき，利用者が前に直した語を含む候補に小さな点を足す(R-33)．足す点は記録のデータだけで決まる
        if corrections != nil {
            base.setPreference { [weak self] candidate, reading in self?.correctionPreference(of: candidate, reading: reading) ?? 0 }
        }
    }

    /// 文の候補が，利用者が前に直した表記を含むときに足す点数．記録を使わない設定のとき，学習を使わない入力のときは 0
    private func correctionPreference(of candidate: Candidate, reading: String) -> Double {
        guard let corrections, settings.current.contextLearning, !learningSuspended, candidate.readingCount == reading.count else { return 0 }
        let ledger = corrections.ledger
        guard !ledger.isEmpty else { return 0 }
        if correctionIndex?.ledger != ledger { correctionIndex = (ledger, CorrectionIndex(ledger)) }
        guard let sentence = AlignedConversion(candidate, reading: reading), correctionIndex?.index.supports(sentence) == true else { return 0 }
        return DefaultSettings.correctionPreference
    }

    public func candidates(for reading: String) -> [Candidate] {
        // 下調べ(prepares)では，エンジンに渡す語を入れ替えない．入れ替わる読みは裏で求めず，本番の中で求める(prefetchCandidates と同じ)
        if isPreparing {
            if let found = auxiliaryLookup(for: reading), found.words != auxiliary { return [] }
            return base.candidates(for: reading)
        }
        prepareAuxiliaryWords(for: reading)
        return applyingCorrections(supplement(base.candidates(for: reading), reading: reading), reading: reading)
    }

    public func clauseCandidates(for reading: String) -> [Candidate] {
        prepareAuxiliaryWords(for: reading)
        // 文節の候補は読みの先頭の一部なので，足す候補は読み全体と一致するときだけ足す
        return supplement(base.clauseCandidates(for: reading), reading: reading)
    }

    /// 文節の読みは文全体の読みの一部で，取り込んだ辞書の語は文全体の読みの部分ごとに引いてあるので，引き直さない．
    /// 引き直すとエンジンに渡す語が入れ替わり，ライブ変換の変換の状態が捨てられて遅くなる
    public func segmentCandidates(for reading: String) -> [Candidate] {
        supplement(base.segmentCandidates(for: reading), reading: reading, forList: true)
    }

    public func listCandidates(for reading: String) -> [Candidate] {
        prepareAuxiliaryWords(for: reading)
        return applyingCorrections(supplement(base.candidates(for: reading), reading: reading, forList: true), reading: reading)
    }

    /// 第 1 候補に直した変換の記録を当てたものを先頭に置く．ユーザー辞書の語など，エンジンの変換でない第 1 候補には当てない
    private func applyingCorrections(_ candidates: [Candidate], reading: String) -> [Candidate] {
        guard let corrections, settings.current.contextLearning, !learningSuspended, let first = candidates.first,
              first.isFromEngine || first.origin == .combined else { return candidates }
        let ledger = corrections.ledger
        guard !ledger.isEmpty else { return candidates }
        if correctionIndex?.ledger != ledger { correctionIndex = (ledger, CorrectionIndex(ledger)) }
        guard let corrected = correctionIndex?.index.corrected(first, reading: reading, leading: leadingText) else { return candidates }
        return [corrected] + candidates.filter { $0.text != corrected.text || $0.readingCount != corrected.readingCount }
    }

    /// 計算・郵便番号・日付・数の書き方・単位と進数のどれかの候補を，読み全体から求められるか．設定でオフにしたものは数えない
    public func readsAsWhole(_ reading: String) -> Bool {
        let current = settings.current
        if current.calculation, Calculator.evaluate(reading: reading) != nil { return true }
        if current.dateConversion, !DateExpressions.candidates(for: reading, now: calendar.now(), day: calendar.day(offsetFromToday:)).isEmpty { return true }
        if current.valueConversion, !UnitConversion.candidates(for: reading).isEmpty || !CodeValue.candidates(for: reading).isEmpty { return true }
        if !NumberForms.candidates(for: reading, kinds: current.numberFormKinds).isEmpty { return true }
        guard current.postalCodeConversion, let query = PostalCode.query(for: reading) else { return false }
        return query.hasSeparator && postalCodes?.addresses(for: query.code).isEmpty == false
    }

    public func setApplication(_ identifier: String?) {
        applicationID = identifier
        base.setApplication(identifier)
    }

    /// 「🐈が」のように語を絵文字にした候補は，元の絵文字(🐈)の名前
    public func emojiName(of text: String) -> String? { emoji?.name(of: emojiSources[text]?.first?.emoji ?? text) }

    public func sourceName(of text: String, reading: String) -> String? {
        auxiliary.first { text.contains($0.word.word) && reading.contains($0.word.reading) }
            .flatMap { auxiliarySources[$0.word]?.name }
    }

    // MARK: - 取り込んだ辞書(R-16)

    /// 読みの中の部分ごとに効いている辞書と専門用語の辞書から語を引き，変わっていればエンジンに渡す
    private func prepareAuxiliaryWords(for reading: String) {
        guard let found = auxiliaryLookup(for: reading) else { return }
        auxiliarySources = found.sources
        guard found.words != auxiliary else { return }
        auxiliary = found.words
        base.setAuxiliaryWords(found.words)
    }

    /// 読みの中の部分ごとに効いている辞書と専門用語の辞書から引いた語．引く辞書が無ければ nil．エンジンには渡さない
    private func auxiliaryLookup(for reading: String) -> Lookup? {
        guard lookup != nil || terms != nil else { return nil }
        let current = settings.current
        let hits = Dictionary(recentDictionaryCommits.map { ($0, 1) }, uniquingKeysWith: +)
        let active = lookup == nil ? [] : DictionaryActivation.active(current.importedDictionaries, applicationID: applicationID, recentHits: hits)
        let fields = terms != nil && current.termDictionary ? current.termFields.enabledFields : []
        if active != auxiliaryCache.active || fields != auxiliaryCache.fields {
            auxiliaryCache = (active, fields, [:])
            lastAuxiliaryReading = nil
        }
        let found: Lookup
        if let cached = auxiliaryCache.lookups[reading] {
            found = cached
        } else {
            // 前に引いた読みの続きなら，その結果に打ち足した分を重ねる
            let previous = lastAuxiliaryReading.flatMap { last in
                reading.hasPrefix(last) ? auxiliaryCache.lookups[last].map { (count: last.count, lookup: $0) } : nil
            }
            found = Self.lookUp(reading, extending: previous, in: active, lookup: lookup, fields: fields, terms: terms)
            auxiliaryCache.lookups[reading] = found
        }
        lastAuxiliaryReading = reading
        return found
    }

    /// reading の中の部分(長さ DefaultSettings.maximumImportedReadingLength まで)を，効いている辞書と専門用語の辞書の使う分野で引く．
    /// 同じ語が複数の辞書にあれば，優先度の高い方を使う(専門用語の辞書は取り込んだ辞書より低い)．
    ///
    /// previous は，reading の先頭 count 文字を引いた結果．渡すと，その先に打ち足した文字で終わる部分だけを引いて重ねる．
    /// 語は読み(部分の文字列)から決まり，同じ部分を何度引いても結果は変わらないので，読み全体を引いたときと同じ結果になる
    private static func lookUp(_ reading: String, extending previous: (count: Int, lookup: Lookup)? = nil, in active: [DictionaryActivation.Active],
                               lookup: (any DictionaryLookup)?, fields: Set<TermField>, terms: (any TermDictionaryLookup)?) -> Lookup {
        let terms = fields.isEmpty ? nil : terms
        guard (!active.isEmpty && lookup != nil) || terms != nil else { return Lookup(words: [], sources: [:]) }
        let characters = Array(reading)
        var best = previous?.lookup.best ?? [:]
        var sources = previous?.lookup.sources ?? [:]
        var changed = previous == nil
        let maximum = DefaultSettings.maximumImportedReadingLength
        // 前の読みの中だけで終わる部分は引いてあるので，その先で終わる部分だけを引く
        for end in ((previous?.count ?? 0) + 1)...max(characters.count, (previous?.count ?? 0) + 1) where end <= characters.count {
            for start in max(0, end - maximum)..<end {
                let part = String(characters[start..<end])
                if let lookup {
                    for entry in active {
                        for word in lookup.words(reading: part, in: entry.dictionary) where best[word].map({ entry.costOffset > $0 }) ?? true {
                            best[word] = entry.costOffset
                            sources[word] = Source(id: entry.dictionary.id, name: entry.dictionary.displayName,
                                                   wholeReadingOffset: DefaultSettings.importedWordCandidateOffset)
                            changed = true
                        }
                    }
                }
                for term in terms?.words(reading: part) ?? [] where fields.contains(term.field) && best[term.word] == nil {
                    let cost = term.overlap == .none ? DefaultSettings.termWordCost : DefaultSettings.termOverlappingWordCost
                    best[term.word] = cost - DefaultSettings.importedWordCost
                    sources[term.word] = Source(id: nil, name: term.field.name,
                                                wholeReadingOffset: term.overlap == .sameReading ? nil : DefaultSettings.termWordCandidateOffset)
                    changed = true
                }
            }
        }
        // 語が増えも変わりもしなければ，並べ直さずに前の並びを使う
        guard changed else { return Lookup(words: previous?.lookup.words ?? [], sources: sources, best: best) }
        let words = best.map { AuxiliaryWord(word: $0.key, costOffset: $0.value) }
            .sorted { ($0.word.reading, $0.word.word) < ($1.word.reading, $1.word.word) }
        return Lookup(words: words, sources: sources, best: best)
    }

    /// 確定した候補に取り込んだ辞書の語があれば，その辞書を最近使ったものとして数える
    private func recordDictionaryCommit(_ candidate: Candidate) {
        let ids = Set(auxiliary.filter { candidate.text.contains($0.word.word) }.compactMap { auxiliarySources[$0.word]?.id })
        guard !ids.isEmpty else { return }
        recentDictionaryCommits.append(contentsOf: ids.sorted())
        recentDictionaryCommits = Array(recentDictionaryCommits.suffix(DefaultSettings.importedDictionaryContextWindow))
    }

    public func hasRegisteredWord(for reading: String) -> Bool {
        !userDictionaryWords(for: reading, in: settings.current.userDictionary, linked: linkedDictionaries?.entries ?? []).isEmpty
    }

    /// 利用者が登録した語(ユーザー辞書・リンクした辞書・取り込んだ辞書)の読みは，エンジンが知らなくても，その語の点数を持つ語として見る．
    /// エンジンには渡さない語(入れるときに中身を決める「日報 {date}」，短縮よみ，ローマ字の読み)と，渡しても文の中でたどれない読みの語があり，
    /// そのままでは，登録したとおりに打った読み(にっぽう)が知らない読みに見えて，打ち間違いとして直される
    public func plausibility(of reading: String) -> Double {
        let known = base.plausibility(of: reading)
        let characters = Array(reading)
        // 登録した語と，その前と後ろの読みに分けたときの点の和．後ろの読みにある登録した語も，同じように見る
        return registeredWords(in: characters).reduce(known) { best, word in
            let before = String(characters[..<word.range.lowerBound]), after = String(characters[word.range.upperBound...])
            return max(best, word.cost + (before.isEmpty ? 0 : base.plausibility(of: before)) + (after.isEmpty ? 0 : plausibility(of: after)))
        }
    }

    /// 打ち間違いの判定で比べるもっともらしさ．読みに登録した語が無ければエンジンの点(base.typoPlausibility)，あれば plausibility と同じ見方
    public func typoPlausibility(of reading: String) -> Double {
        registeredWords(in: Array(reading)).isEmpty ? base.typoPlausibility(of: reading) : plausibility(of: reading)
    }

    /// 読みの中にある，利用者が登録した語の読みの範囲と点数．長い語から DefaultSettings.maximumRegisteredWordsInReading 個まで
    private func registeredWords(in reading: [Character]) -> [(range: Range<Int>, cost: Double)] {
        var found: [Range<Int>: Double] = [:]
        updateDictionaryIndex(entries: settings.current.userDictionary, linked: linkedDictionaries?.entries ?? [])
        if !dictionaryIndex.words.isEmpty {
            for start in reading.indices {
                for end in (start + 1)...reading.count where dictionaryIndex.words[String(reading[start..<end])] != nil {
                    found[start..<end] = DefaultSettings.registeredReadingPlausibility
                }
            }
        }
        for entry in auxiliary where auxiliarySources[entry.word]?.id != nil {
            let word = Array(entry.word.reading), cost = Double(DefaultSettings.importedWordCost + entry.costOffset)
            guard !word.isEmpty, word.count <= reading.count else { continue }
            for start in 0...(reading.count - word.count) where Array(reading[start..<(start + word.count)]) == word {
                found[start..<(start + word.count)] = max(found[start..<(start + word.count)] ?? -.infinity, cost)
            }
        }
        return found.map { (range: $0.key, cost: $0.value) }
            .sorted { ($0.range.count, $1.range.lowerBound) > ($1.range.count, $0.range.lowerBound) }
            .prefix(DefaultSettings.maximumRegisteredWordsInReading).map { $0 }
    }

    public func languageModelScores(forKeys keys: [String]) -> [Double?] { base.languageModelScores(forKeys: keys) }
    /// 打っているあいだの予測にも，エンジンの辞書から来る絵文字は出さない
    public func predictions(for reading: String) -> [Candidate] { base.predictions(for: reading).filter { !EmojiPlacement.containsEmoji($0.text) } }
    public func dictionaryCandidates(for reading: String) -> [Candidate] { base.dictionaryCandidates(for: reading) }
    public func segmentationWords(for reading: String) -> [Candidate.Word] { base.segmentationWords(for: reading) }
    public func alignedWords(of text: String, reading: String) -> [Candidate.Word]? { base.alignedWords(of: text, reading: reading) }
    public func prepareSegmentationWords(for reading: String) -> Bool { base.prepareSegmentationWords(for: reading) }
    public func sentenceScores(of texts: [String]) -> [Double]? { base.sentenceScores(of: texts) }
    public func typoCorrections(forKeys keys: String) -> [ReadingCorrection] { base.typoCorrections(forKeys: keys) }
    public func setLeftContext(_ text: String?) {
        hasLeftContext = text.map { !$0.allSatisfy(\.isWhitespace) } ?? false
        leadingText = String((text ?? "").suffix(DefaultSettings.correctionLeadingLength))
        base.setLeftContext(text)
    }
    public func warmUp(leftContext: String?) { base.warmUp(leftContext: leftContext) }
    public func settleWarmUp() { base.settleWarmUp() }
    public func setTyping(_ typing: Bool) { base.setTyping(typing) }
    public func setUrgent(_ urgent: Bool) { base.setUrgent(urgent) }
    public func setDeferring(_ deferring: Bool) { base.setDeferring(deferring) }
    public func consumeDeferredMiss() -> Bool { base.consumeDeferredMiss() }
    public func setArrivalObserver(_ observer: (@MainActor () -> Void)?) { base.setArrivalObserver(observer) }
    /// 取り込んだ辞書と専門用語の辞書から引いた語が，今エンジンに渡している語と同じ読みだけを裏で求める．
    /// 語が違う読みは，語を渡し直すと前に求めた変換を捨てる(setAuxiliaryWords)．裏で求めているあいだに表示が別の読みを求めると，
    /// 語を渡し直し合って互いの変換を捨て続けるので，その読みは裏で求めず，今までどおり candidates(for:) の中で求める
    public func prefetchCandidates(for reading: String) -> Bool {
        if let found = auxiliaryLookup(for: reading), found.words != auxiliary { return true }
        return base.prefetchCandidates(for: reading)
    }
    public func prepares(_ body: () -> Void) -> Bool {
        isPreparing = true
        defer { isPreparing = false }
        return base.prepares(body)
    }
    public var hasDeferredConversion: Bool { base.hasDeferredConversion }
    public func performDeferredConversion() { base.performDeferredConversion() }
    public func didCommit(_ candidate: Candidate) {
        if candidate.origin == .emoji {
            // 読みは候補を足したときに覚えたもの．同じ絵文字を長さの違う読みで足したときは，候補の読みの長さで選ぶ
            if !learningSuspended, let source = emojiSources[candidate.text]?.first(where: { $0.readingCount == candidate.readingCount }) {
                emoji?.didCommit(source.emoji, reading: source.reading)
            }
            return
        }
        recordDictionaryCommit(candidate)
        base.didCommit(candidate)
    }
    public func didCommitWithoutLearning(_ candidate: Candidate) {
        recordDictionaryCommit(candidate)
        base.didCommitWithoutLearning(candidate)
    }
    public func learnPhrase(_ candidates: [Candidate], chosen: Bool) { base.learnPhrase(candidates, chosen: chosen) }
    public func settleLastPhrase(erased: Bool) { base.settleLastPhrase(erased: erased) }
    public func setAuxiliaryWords(_ words: [AuxiliaryWord]) { base.setAuxiliaryWords(words) }
    public func endComposition() {
        auxiliaryCache.lookups = [:]
        lastAuxiliaryReading = nil
        listExtrasCache = [:]
        emojiSources = [:]
        emojiFirstCandidates = [:]
        learningSuspended = false
        base.endComposition()
    }
    public func forget(_ candidate: Candidate) { base.forget(candidate) }
    public func forget(_ candidate: Candidate, readingRange range: Range<Int>) { base.forget(candidate, readingRange: range) }
    public func forgetLastCommit() -> Bool { base.forgetLastCommit() }
    public func reopenLastCommit() { base.reopenLastCommit() }
    public func suspendLearningUntilEnd() {
        learningSuspended = true
        base.suspendLearningUntilEnd()
    }

    private func supplement(_ candidates: [Candidate], reading: String, forList: Bool = false) -> [Candidate] {
        let current = settings.current
        // エンジンの辞書から来る絵文字を含む候補を除く．ユーザー辞書の語より先に除き，登録した絵文字は消さない．
        // 字の並びが崩れた候補(はッ制・じゅっ分・出発スる)は除く(BrokenSpellings)．
        // 左の文脈が無いと Zenzai は 1 語の名詞をかなのまま写しがちなので，Zenzai を使わない変換の名詞を先にする(ContextlessNoun)
        let ordered = hasLeftContext ? candidates : ContextlessNoun.reordered(candidates, reading: reading) { base.segmentCandidates(for: reading).first }
        var result = BrokenSpellings.cleaned(Okurigana.reorder(ordered.filter { !Self.isEngineEmoji($0) }, style: current.okuriganaStyle))
        var userWords = userDictionaryWords(for: reading, in: current.userDictionary, linked: linkedDictionaries?.entries ?? [])
        if current.dynamicDictionary, userWords.contains(where: { TextTemplate.containsPlaceholder($0.word) }) {
            let values = templateValues()
            userWords = userWords.map { (TextTemplate.expand($0.word, values: values), $0.comment) }
        }
        // 登録した語を必ず 1 番目にするのは，変換したときの候補(一覧と分岐図の文節)と，ライブ変換しない読みの打っているあいだの候補(候補のウィンドウ)．
        // ライブ変換する読みの打っているあいだの表示はエンジンの順のままにする(文の打ち始めの「きょう」で，登録した語が一瞬見えるちらつきを増やさない)．
        // エンジンに渡す文の中の語の点数(userDictionaryWordCost)は辞書のふつうの語と同じくらいなので，読み全体の一致で先に出すのはここが受け持つ
        if forList || !current.liveConverts(readingLength: reading.count) { place(userWords.map(\.word), in: &result, at: 0, reading: reading) }
        insert(userWords.map(\.word), into: &result, at: 0, reading: reading, origin: .userDictionary)
        attachComments(userWords, to: &result, reading: reading)
        // 読み全体と一致する取り込んだ辞書の語は，エンジンの候補の順に関わらず前の方に出るようにここで足す．
        // 既定の 1 番目は変えず，その次に優先度の順で並べる
        // 専門用語の辞書の語は取り込んだ辞書の語より下に足し，同音の語は足さない
        let whole = auxiliary.filter { $0.word.reading == reading }.sorted { $0.costOffset > $1.costOffset }
        for offset in Set(whole.compactMap { auxiliarySources[$0.word]?.wholeReadingOffset }).sorted() {
            let words = whole.filter { auxiliarySources[$0.word]?.wholeReadingOffset == offset }
            // 短縮よみは，その読みで呼び出すために付けた語なので，決まった位置から動かさない．ほかの品詞の語は数が多く，ふだんの語を押しのけるので，
            // エンジンの候補にあればその順のままにする
            let abbreviations = !forList ? [] : words.filter { $0.word.wordClass == .abbreviation && auxiliarySources[$0.word]?.id != nil }.map(\.word.word)
            insert(words.map(\.word.word).filter { !abbreviations.contains($0) }, into: &result, at: offset, reading: reading, origin: .userDictionary)
            place(abbreviations, in: &result, at: min(offset + userWords.count, result.count), reading: reading)
        }
        var extra: [String] = []
        if current.symbolConversion { extra += SymbolDictionary.symbols(for: reading, rules: current.symbolRules) }
        if current.latexConversion { extra += LatexCommands.commands(for: reading) }
        if current.dateConversion {
            extra += DateExpressions.candidates(for: reading, now: calendar.now(), day: calendar.day(offsetFromToday:))
        }
        let numberForms = NumberForms.candidates(for: reading, kinds: current.numberFormKinds)
            + (current.valueConversion ? UnitConversion.candidates(for: reading) + CodeValue.candidates(for: reading) : [])
        if !numberForms.isEmpty, result.isEmpty {
            // 書き換えた数字を第 1 候補にしない．エンジンが候補を出さなかったときも，打った数字を先頭に置く
            result.append(Candidate(text: reading, readingCount: reading.count, origin: .variant(.hiragana)))
        }
        extra += numberForms
        insert(extra, into: &result, at: DefaultSettings.symbolCandidateOffset, reading: reading, origin: .symbol)
        if current.misreadings, let entry = Misreadings.entry(for: reading) {
            insert([entry.word], into: &result, at: 1, reading: reading, origin: .symbol)
        }
        if current.postalCodeConversion, let postalCodes, let query = PostalCode.query(for: reading) {
            insert(postalCodes.addresses(for: query.code), into: &result, at: query.hasSeparator ? 0 : 1, reading: reading, origin: .symbol)
        }
        if current.calculation, let calculation = Calculator.evaluate(reading: reading) {
            insert([calculation.result, calculation.expression + "=" + calculation.result], into: &result, at: 0, reading: reading, origin: .symbol)
        }
        if current.prefersKatakana {
            let terms = englishTerms?.spellings
            Self.preferJapanese(&result, reading: reading,
                                isEnglishTerm: { !(terms?.terms(forKeys: $0).isEmpty ?? true) || isDictionarySpelling($0, reading: reading) },
                                isRegistered: { isRegisteredSpelling($0, reading: reading) })
        }
        if current.wordLanguage.avoidsOffensive { Self.demoteOffensive(&result, reading: reading) }
        Self.keepTypedNumbers(&result, reading: reading)
        // カタカナを先に出す並べ替え(かなで打った外来語のため)のあとに足す．ローマ字で打った「api」の「アピ」を「API」より先にしない
        if let dictionary = englishTerms?.dictionary { addEnglishTerms(from: dictionary, to: &result, reading: reading, settings: current) }
        // カタカナを先にする並べ替えや読み違いの語で動いた分を戻し，登録した語を 1 番目からにする
        if forList, !userWords.isEmpty { place(userWords.map(\.word), in: &result, at: 0, reading: reading) }
        if forList { addListExtras(to: &result, reading: reading, settings: current) }
        // 絵文字は変換したときの候補(一覧と分岐図の文節)にだけ出す．打っているあいだの表示と入力中の候補のウィンドウには出さない
        if forList, let placement = current.emojiPlacement { addEmoji(to: &result, reading: reading, placement: placement, settings: current) }
        return result
    }

    /// 文節の読みと同じ読みの絵文字(「びーる」→ 🍺)と，文節の先頭の語を絵文字にして付属語を付けたもの(「ねこが」→ 🐈が)を足し，
    /// 置き場所(placement)にまとめる．2 つは別々の設定で切れ，数の上限は合わせて数える．ほかに候補が無ければ，読みのかなを第 1 候補にする
    private func addEmoji(to result: inout [Candidate], reading: String, placement: EmojiPlacement, settings current: Settings) {
        guard let emoji else { return }
        var found: [(text: String, source: EmojiSource)] = []
        if current.emojiConversion, reading.count >= DefaultSettings.minimumEmojiReadingLength {
            // 第 1 候補の語と名前が合う絵文字だけを出す(「かえる」の第 1 候補が「帰る」なら 🐸 を出さない)
            emojiFirstCandidates[reading] = result.first { $0.origin != .emoji }?.text
            found += emoji.emoji(for: reading, word: emojiWord(for: result, reading: reading), limit: placement.count)
                .map { ($0, EmojiSource(emoji: $0, reading: reading, readingCount: reading.count)) }
        }
        if current.emojiWordConversion, let split = wordEmojiSplit(reading, emoji: emoji) {
            found += emoji.emoji(for: split.head, word: split.word, limit: placement.count)
                .map { ($0 + split.tail, EmojiSource(emoji: $0, reading: split.head, readingCount: reading.count)) }
        }
        var seen = Set(result.map(\.text))
        let added = found.filter { seen.insert($0.text).inserted }.prefix(placement.count)
        guard !added.isEmpty else { return }
        if result.isEmpty { result.append(Candidate(text: reading, readingCount: reading.count, origin: .variant(.hiragana))) }
        for item in added where !(emojiSources[item.text] ?? []).contains(item.source) { emojiSources[item.text, default: []].append(item.source) }
        result = placement.placed(result + added.map { Candidate(text: $0.text, readingCount: reading.count, origin: .emoji) })
    }

    /// 絵文字を照らし合わせる文節の語．第 1 候補がかなのままなら(「もも」「ぶどう」)，語の意味を決める最初の漢字かカタカナの候補(桃・ブドウ)を使い，
    /// ひらがなの第 1 候補は名前がそのひらがなの絵文字(🍊 みかん)にだけ合わせる
    private func emojiWord(for candidates: [Candidate], reading: String) -> EmojiWord {
        let words = base.segmentationWords(for: reading)
        let others = candidates.filter { $0.origin != .emoji }
        let first = others.first { !EmojiRelevance.isHiragana($0.text) } ?? others.first
        let kana = others.first.flatMap { EmojiRelevance.isHiragana($0.text) ? $0.text : nil }
        return EmojiWord(text: first?.text ?? reading, isNoun: words.count == 1 && words[0].startsWithNoun, hiraganaText: kana)
    }

    public func keepingRelevantEmoji(_ candidates: [Candidate], reading: String) -> [Candidate] {
        guard let emoji, candidates.contains(where: { $0.origin == .emoji }) else { return candidates }
        // 第 1 候補が引いたときと同じなら，引いたときに照らし合わせてある(カタカナの字を上の枝に移した文節でも，引いたときの語で決める)
        // 新しい第 1 候補が漢字を含まない(とり・ゆき・ウマ)なら，字で語の意味は決まらないので，引いたときの照らし合わせのままにする．
        // 漢字で別の語に決まったとき(カエル → 帰る)だけ照らし合わせ直す
        let first = candidates.first { $0.origin != .emoji }?.text
        guard let first, first != emojiFirstCandidates[reading], EmojiRelevance.containsKanji(first) else { return candidates }
        // 文節全体の読みで引いた絵文字だけを確かめる．語を絵文字にした候補(🐈が)は，語(猫)を文脈に左右されない語の並びから決めている
        let allowed = Set(emoji.emoji(for: reading, word: emojiWord(for: candidates, reading: reading), limit: .max))
        return candidates.filter { candidate in
            guard candidate.origin == .emoji,
                  let source = emojiSources[candidate.text]?.first(where: { $0.reading == reading && $0.readingCount == reading.count }) else { return true }
            return allowed.contains(source.emoji)
        }
    }

    /// 文節の先頭の名詞を絵文字にできるときの，名詞の読み(ねこ)と後ろの付属語の字(が)．文節が名詞で始まり，絵文字の読みと同じ名詞 1 語の後ろに
    /// 付属語だけが続くときに限る．辞書には「猫が」のように名詞と助詞をつないだ語もあるので，語の並びの切れ目に頼らず，
    /// 長い方から読みを切って，前が絵文字の読みの名詞，後ろが付属語だけになる切れ目を探す
    private func wordEmojiSplit(_ reading: String, emoji: any EmojiLooking) -> (head: String, word: EmojiWord, tail: String)? {
        let words = base.segmentationWords(for: reading)
        guard let first = words.first, first.startsWithNoun, words.reduce(0, { $0 + $1.readingCount }) == reading.count else { return nil }
        let characters = Array(reading)
        for length in stride(from: characters.count - 1, through: DefaultSettings.minimumEmojiReadingLength, by: -1) {
            let head = String(characters[..<length])
            let tailReading = String(characters[length...])
            let tail = base.segmentationWords(for: tailReading)
            guard EmojiPlacement.isFunctionWords(tail, readingCount: tailReading.count) else { continue }
            let headWords = base.segmentationWords(for: head)
            guard headWords.count == 1, headWords[0].startsWithNoun, headWords[0].readingCount == length else { continue }
            // 名詞の表記(猫)と名前が合う絵文字があるときだけ
            let word = EmojiWord(text: headWords[0].text, isNoun: true)
            guard !emoji.emoji(for: head, word: word, limit: 1).isEmpty else { continue }
            return (head, word, tail.map(\.text).joined())
        }
        return nil
    }

    /// エンジンの辞書から来る絵文字を含む候補(エンジンの語と，それをつないだ・切り出したもの．「🐱」「🐱が」)
    private static func isEngineEmoji(_ candidate: Candidate) -> Bool {
        switch candidate.origin {
        case .engine, .combined, .sentencePart: EmojiPlacement.containsEmoji(candidate.text)
        default: false
        }
    }

    /// 一覧と文節の候補にだけ足す候補(うろ覚えの語・発音どおりの英単語・コマンド)．どれも第 1 候補は変えない
    private func addListExtras(to result: inout [Candidate], reading: String, settings current: Settings) {
        let names = englishTerms?.dictionary?.names(forReading: reading) ?? []
        if !names.isEmpty {
            // 会社やサービスの正式な英語の表記(「ちーむず」→ Teams)は，カタカナの候補の次に出す
            if result.isEmpty { result.append(Candidate(text: reading, readingCount: reading.count, origin: .variant(.hiragana))) }
            insert(names, into: &result, at: DefaultSettings.englishNameCandidateOffset, reading: reading, origin: .symbol)
        }
        guard current.looseReadings || current.phoneticSpelling || current.launcherCommands else { return }
        if result.isEmpty { result.append(Candidate(text: reading, readingCount: reading.count, origin: .variant(.hiragana))) }
        let extras = listExtras(for: reading, settings: current)
        insert(extras.loose, into: &result, at: DefaultSettings.looseReadingCandidateOffset, reading: reading, origin: .symbol)
        insert(extras.phonetic, into: &result, at: DefaultSettings.phoneticCandidateOffset, reading: reading, origin: .symbol)
        guard current.launcherCommands else { return }
        let commands = LauncherCommands.matching(reading, in: current.commands)
            .map { command in
                var candidate = Candidate(text: command.candidateText, readingCount: reading.count, origin: .command(id: command.id, kind: command.kind))
                candidate.keepsPlace = true
                return candidate
            }
        // 登録した語が並んでいれば，そのあとに置く
        let registered = result.prefix { $0.keepsPlace }.count
        result.insert(contentsOf: commands, at: min(max(DefaultSettings.commandCandidateOffset, registered, 1), result.count))
    }

    private func listExtras(for reading: String, settings current: Settings) -> (loose: [String], phonetic: [String]) {
        if let cached = listExtrasCache[reading] { return cached }
        let found = (loose: current.looseReadings ? looseReadingWords(for: reading) : [],
                     phonetic: current.phoneticSpelling ? phoneticWords(for: reading) : [])
        listExtrasCache[reading] = found
        return found
    }

    /// うろ覚えの読みを組み替えた読みのうち，辞書の 1 語になるものの語．元の読みが 1 語になるなら探さない(正しく打っている)
    private func looseReadingWords(for reading: String) -> [String] {
        // 長さを先に見る．外来語 1 語より長い読み(文)では辞書を引かない(長い文の変換を待たせない)
        guard (DefaultSettings.minimumLooseReadingLength...DefaultSettings.maximumLooseReadingLength).contains(reading.count),
              reading.unicodeScalars.allSatisfy({ (0x3041...0x3096).contains($0.value) || $0 == "ー" }), dictionaryWord(for: reading) == nil else { return [] }
        var words: [String] = []
        for variant in LooseReadings.variants(of: reading) {
            if let word = dictionaryWord(for: variant), !words.contains(word) { words.append(word) }
            if words.count >= DefaultSettings.maximumLooseReadingWords { break }
        }
        return words
    }

    /// 読み全体が辞書の 1 語(ひらがなだけの語は除く)になれば，その語．語の並びの分からない候補は使わない
    private func dictionaryWord(for reading: String) -> String? {
        base.dictionaryCandidates(for: reading).first { candidate in
            candidate.readingCount == reading.count && candidate.words.count == 1 && candidate.words[0].readingCount == reading.count
                && candidate.text != reading
        }?.text
    }

    /// 読みをローマ字に直した綴り(「ふぉと」→ foto)の音を変えない置き換えのうち，英単語の辞書にあるもの
    private func phoneticWords(for reading: String) -> [String] {
        // 英単語 1 語より長い読み(文)は調べない(かな 1 字はローマ字 1 字以上になる)
        guard reading.count <= DefaultSettings.maximumPhoneticWordLength, let lexicon, let keys = KanaRomanizer.keys(for: reading) else { return [] }
        if lexicon.isWord(keys) { return [] }
        return Array(PhoneticSpelling.variants(of: keys).lazy.filter { lexicon.isWord($0) }.prefix(DefaultSettings.maximumPhoneticWords))
    }

    /// 英語の語の辞書の語を足す(R-24)．
    /// 1. 読み全体が辞書の語になれば(「あぴ」→ API，「ぎてゅb」→ GitHub)，その語を足す．英字の残る読みは英語として打ったものなので第 1 候補に，
    ///    かなになり切った読みは，ふつうの日本語の語でなければ(「そら」→ 空 は日本語)第 1 候補にする．
    ///    設定の「いつも日本語にする語」「いつも英語にする語」に入れた語はそれに従う
    /// 2. 第 1 候補の中の，小文字の英字のまま確定させた語(「githubを使う」)を辞書の書き方にした候補を先に出す
    /// どちらも，先頭のユーザー辞書と取り込んだ辞書の語より後ろに置く．打ったままの候補(あぴ・アピ・github)は消さない
    private func addEnglishTerms(from dictionary: EnglishTermDictionary, to result: inout [Candidate], reading: String, settings current: Settings) {
        let head = result.prefix { $0.origin == .userDictionary || $0.keepsPlace }.count
        let terms = dictionary.terms(forReading: reading, includesRomajiReadings: !current.inputStyle.typesKana)
        if let keys = terms.first?.lowercased() {
            let words = current.wordLanguage
            let japaneseFirst = words.japaneseWords.contains(keys)
                || (!words.englishWords.contains(keys) && !reading.contains(where: Self.isLatinLetter) && readsAsJapaneseWord(reading))
            // エンジンがすでに出している語(「あい」→ AI)は，学習に使えるようエンジンの候補のまま前に移す
            var added: [Candidate] = []
            for term in terms where !result.prefix(head).contains(where: { $0.text == term }) {
                if let index = result.firstIndex(where: { $0.text == term && $0.readingCount == reading.count }) {
                    added.append(result.remove(at: index))
                } else {
                    added.append(Candidate(text: term, readingCount: reading.count, origin: .symbol))
                }
            }
            result.insert(contentsOf: added, at: min(head + (japaneseFirst ? DefaultSettings.englishTermCandidateOffset : 0), result.count))
        }
        guard result.indices.contains(head), let applied = dictionary.applyingTerms(to: result[head].text) else { return }
        var candidate = result[head]
        candidate.text = applied
        candidate.origin = .symbol
        candidate.words = Self.words(candidate.words, renamedTo: applied)
        candidate.learnedParts = []
        guard !result.contains(where: { $0.text == applied }) else { return }
        result.insert(candidate, at: head)
    }

    /// 読み全体が，漢字を含む辞書の 1 語になるか(「そら」→ 空，「あい」→ 愛)．英語の語を日本語の語より後ろに出すかを決める．
    /// カタカナだけの語(「アピ」)は英語の語を書き換えた外来語のことが多いので，日本語の語とはみなさない
    private func readsAsJapaneseWord(_ reading: String) -> Bool {
        base.dictionaryCandidates(for: reading).contains { candidate in
            candidate.readingCount == reading.count && candidate.words.count == 1 && candidate.words[0].readingCount == reading.count
                && candidate.text.unicodeScalars.contains(where: Self.isKanji)
        }
    }

    private static func isKanji(_ scalar: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) || scalar == "々"
    }

    /// 語の並びの文字を，文字数の同じ text の文字に置き換える(英字の大文字小文字だけを変えた候補の語の並び)．
    /// 語をつないだものが text と同じ長さでなければ空にする
    private static func words(_ words: [Candidate.Word], renamedTo text: String) -> [Candidate.Word] {
        guard words.reduce(0, { $0 + $1.text.count }) == text.count else { return [] }
        var rest = Substring(text)
        return words.map { word in
            var renamed = word
            renamed.text = String(rest.prefix(word.text.count))
            rest = rest.dropFirst(word.text.count)
            return renamed
        }
    }

    /// 入れるときに中身を決める語(TextTemplate)に渡す値
    private func templateValues() -> TextTemplate.Values {
        TemplateValueSource(calendar: calendar).values()
    }

    /// かなで打った読みの第 1 候補が英語のつづりを含むとき，その部分を日本語にした候補を先に出す．
    /// 辞書には英字の表記の語(Live，Mary，raga)もあり，日本語の文がその表記になることがある．英語のつづりは 2 番目に残り，選べば使える(設定で切れる)
    /// 1. ほかの字が同じで，英字のところだけが違う候補(「Live変換」→「ライブ変換」，「北斗raga発掘」→「北斗らが発掘」)があれば，それを先に出す
    /// 2. 無ければ，英字のところの読みをカタカナにした候補(「Maryより」→「メアリーより」)を作って先に出す
    ///
    /// 利用者がユーザー辞書・リンクした辞書・取り込んだ辞書に入れた英字の語を含むときは，何も替えない．
    /// 英語の語の辞書の語(iPhone，Windows)と，専門用語の辞書の語と，小文字を含まない略語(SQL)・短い語(km)は，英字で書くのがふつうなので，
    /// カタカナの候補があるとき(今までの決まり)だけ後ろにする
    static func preferJapanese(_ candidates: inout [Candidate], reading: String, isEnglishTerm: (String) -> Bool,
                               isRegistered: (String) -> Bool = { _ in false }) {
        guard let first = candidates.first, first.text.contains(where: Self.isLatinLetter),
              !reading.contains(where: { $0.isASCII }) else { return }
        let spellings = first.text.split(whereSeparator: { !Self.isLatinLetter($0) }).map(String.init)
        guard !spellings.contains(where: isRegistered) else { return }
        let pattern = Self.runs(of: first.text)
        func matched(where isReplacement: @escaping (Character) -> Bool) -> Int? {
            candidates.firstIndex {
                $0.readingCount == first.readingCount && !$0.text.contains(where: Self.isLatinLetter)
                    && Self.matches(Array($0.text), pattern, isReplacement: isReplacement)
            }
        }
        let keepsSpelling = spellings.contains { word in
            word.count < DefaultSettings.minimumReplacedLatinWordLength || !word.contains(where: \.isLowercase) || isEnglishTerm(word)
        }
        // 外来語はカタカナの候補(「コニャ」)を，ひらがなや漢字に替えた候補(「こにゃ」「部位アール」)より先にする
        if let index = matched(where: Self.isKatakana) ?? (keepsSpelling ? nil : matched(where: { _ in true })) {
            candidates.insert(candidates.remove(at: index), at: 0)
        } else if !keepsSpelling, let japanese = Self.replacingLatin(in: first, reading: reading) {
            candidates.insert(japanese, at: 0)
        }
    }

    /// 語が英字のつづりを含むか(「Cloudflare Workers」は「Workers」を含む)
    private static func spells(_ word: String, _ spelling: String) -> Bool {
        word.split(whereSeparator: { !isLatinLetter($0) }).contains { $0 == spelling }
    }

    /// 英字のつづりが，取り込んだ辞書か専門用語の辞書の語に含まれ，その語の読みを打っているか
    private func isDictionarySpelling(_ spelling: String, reading: String) -> Bool {
        auxiliary.contains { Self.spells($0.word.word, spelling) && reading.contains($0.word.reading) }
    }

    /// 英字のつづりが，ユーザー辞書・リンクした辞書・取り込んだ辞書の語(「Zscalerの設定」の「Zscaler」)に含まれ，その語の読みを打っているか．
    /// 利用者が自分で入れた英字の語を，日本語の読みに替えない
    private func isRegisteredSpelling(_ spelling: String, reading: String) -> Bool {
        // 専門用語の辞書の語(id が nil)は，利用者が入れたものではないので含めない
        if auxiliary.contains(where: { auxiliarySources[$0.word]?.id != nil && Self.spells($0.word.word, spelling) && reading.contains($0.word.reading) }) {
            return true
        }
        guard !dictionaryIndex.words.isEmpty else { return false }
        // リンクした辞書は大きいことがあるので，辞書の全部の語ではなく，読みの中の部分で引く
        let characters = Array(reading)
        return characters.indices.contains { start in
            (start + 1...characters.count).contains { end in
                dictionaryIndex.words[String(characters[start..<end])]?.contains { Self.spells($0.word, spelling) } == true
            }
        }
    }

    /// 候補の英字の語を，その読みのカタカナに替えた候補．語ごとの読みが分からなければ nil
    private static func replacingLatin(in candidate: Candidate, reading: String) -> Candidate? {
        guard candidate.readingCount == reading.count, candidate.words.map(\.text).joined() == candidate.text,
              candidate.words.reduce(0, { $0 + $1.readingCount }) == reading.count else { return nil }
        var rest = Substring(reading)
        var words = candidate.words
        for index in words.indices {
            let part = rest.prefix(words[index].readingCount)
            rest = rest.dropFirst(words[index].readingCount)
            if words[index].text.contains(where: isLatinLetter) { words[index].text = KanaWidth.katakana(from: String(part)) }
        }
        return Candidate(text: words.map(\.text).joined(), readingCount: candidate.readingCount, origin: .combined, score: candidate.score, words: words)
    }

    /// 「-」と数字の並び(「A-1」「2-3にち」)が「マイナス三」になった第 1 候補を，打ったとおりの並びにする．読み上げの形は 2 番目に残す
    private static func keepTypedNumbers(_ candidates: inout [Candidate], reading: String) {
        guard let first = candidates.first, first.readingCount == reading.count,
              let restored = HyphenatedNumbers.restored(first.text, reading: reading) else { return }
        if let index = candidates.firstIndex(where: { $0.text == restored && $0.readingCount == reading.count }) {
            candidates.insert(candidates.remove(at: index), at: 0)
        } else {
            candidates.insert(Candidate(text: restored, readingCount: reading.count, origin: .combined, score: first.score), at: 0)
        }
    }

    private static func isLatinLetter(_ character: Character) -> Bool { character.isASCII && character.isLetter }

    private static func isKatakana(_ character: Character) -> Bool {
        character == "ー" || character.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) }
    }

    /// 英字の並び(nil)と，それ以外の字の並び
    private static func runs(of text: String) -> [String?] {
        var runs: [String?] = []
        for character in text {
            if isLatinLetter(character) {
                if case .some(nil) = runs.last { continue }
                runs.append(nil)
            } else if case .some(.some(let last)) = runs.last {
                runs[runs.count - 1] = last + String(character)
            } else {
                runs.append(String(character))
            }
        }
        return runs
    }

    /// text が，英字の並びを，isReplacement に合う 1 字以上の字に置き換えた形か
    private static func matches(_ text: [Character], _ pattern: [String?], isReplacement: (Character) -> Bool) -> Bool {
        guard let head = pattern.first else { return text.isEmpty }
        let rest = Array(pattern.dropFirst())
        if let literal = head {
            let characters = Array(literal)
            return text.starts(with: characters) && matches(Array(text.dropFirst(characters.count)), rest, isReplacement: isReplacement)
        }
        var length = 0
        while length < text.count, isReplacement(text[length]) {
            length += 1
            if matches(Array(text.dropFirst(length)), rest, isReplacement: isReplacement) { return true }
        }
        return false
    }

    /// 第 1 候補が不適切な語(「しね」→「死ね」)なら，ほかの候補を先に出す．
    /// 英語の語がローマ字として読めてしまったとき(「shine」)に，意図しない語をライブ変換で見せないため
    static func demoteOffensive(_ candidates: inout [Candidate], reading: String) {
        guard let first = candidates.first, OffensiveWords.isOffensive(text: first.text) else { return }
        if let index = candidates.firstIndex(where: { $0.readingCount == first.readingCount && !OffensiveWords.isOffensive(text: $0.text) }) {
            candidates.insert(candidates.remove(at: index), at: 0)
        } else {
            let slice = String(reading.prefix(first.readingCount))
            candidates.insert(Candidate(text: slice, readingCount: first.readingCount, origin: .variant(.hiragana)), at: 0)
        }
    }

    /// linked はリンクした辞書の単語．ユーザー辞書の単語のあとに並べ，同じ読みと単語はユーザー辞書の方を使う(LinkedDictionaryMerging)
    private func userDictionaryWords(for reading: String, in entries: [UserDictionaryEntry],
                                     linked: [UserDictionaryEntry]) -> [(word: String, comment: String)] {
        updateDictionaryIndex(entries: entries, linked: linked)
        return dictionaryIndex.words[reading] ?? []
    }

    private func updateDictionaryIndex(entries: [UserDictionaryEntry], linked: [UserDictionaryEntry]) {
        // 設定を写しても配列の中身は共有されるので，変わっていなければ比べるのはすぐ済む
        if dictionaryIndex.source != entries || dictionaryIndex.linked != linked {
            // ローマ字の読み(「gh」「toyota」)は，打ったときと同じ読みにそろえて引く(ReadingNormalization)
            let valid = LinkedDictionaryMerging.merged(user: entries, linked: linked)
                .compactMap { entry in entry.isValid ? entry.lookupReading.map { ($0, entry) } : nil }
            dictionaryIndex = (entries, linked, Dictionary(grouping: valid, by: \.0).mapValues { $0.map { (word: $0.1.word, comment: $0.1.comment) } })
        }
    }

    /// 読み全体と一致したユーザー辞書の語のコメントを，同じ語の候補に付ける．
    /// 変換エンジンが同じ語を先に出していれば(文の中の語として渡しているため)，その候補に付ける
    private func attachComments(_ words: [(word: String, comment: String)], to candidates: inout [Candidate], reading: String) {
        for (word, comment) in words where !comment.isEmpty {
            for index in candidates.indices where candidates[index].text == word && candidates[index].readingCount == reading.count && candidates[index].comment == nil {
                candidates[index].comment = comment
            }
        }
    }

    /// 語を決まった位置に置き，あとの並べ替えでも動かさない(Candidate.keepsPlace)．エンジンの候補に同じ語があれば，それを移す
    /// (確定したときに学習に使えるように，エンジンの候補のまま)．前に選んで学習した語は，並べる語の中で先にする
    private func place(_ texts: [String], in candidates: inout [Candidate], at position: Int, reading: String) {
        var seen: Set<String> = []
        let words = texts.filter { seen.insert($0).inserted }.map { text in
            var candidate = candidates.first { $0.text == text && $0.readingCount == reading.count }
                ?? Candidate(text: text, readingCount: reading.count, origin: .userDictionary)
            candidate.keepsPlace = true
            return candidate
        }
        guard !words.isEmpty else { return }
        candidates.removeAll { seen.contains($0.text) && $0.readingCount == reading.count }
        candidates.insert(contentsOf: words.filter(\.isLearned) + words.filter { !$0.isLearned }, at: min(position, candidates.count))
    }

    private func insert(_ texts: [String], into candidates: inout [Candidate], at position: Int, reading: String, origin: CandidateOrigin) {
        var seen = Set(candidates.map(\.text))
        let added = texts.filter { seen.insert($0).inserted }.map { Candidate(text: $0, readingCount: reading.count, origin: origin) }
        guard !added.isEmpty else { return }
        candidates.insert(contentsOf: added, at: min(position, candidates.count))
    }
}
