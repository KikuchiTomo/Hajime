import HajimeDomain

/// 読みの末尾に打った英単語を見つけて直す(R-02)．「pyてょn」→「python」，「pthon」→「python」．
/// 英語の語の辞書(R-24)にある語は，辞書の書き方にする(「chatgpt」→「ChatGPT」．EnglishLexicon.spelling)．
///
/// 文の途中の英単語(「このばーじょんの」+「python」)も対象にする．
/// 直した英単語のあとに日本語を続けて打つと，英単語を読みの中に確定させる(「python」+「ha」→「pythonは」)．
/// どの部分を英単語とみなすかの規則は TypoCorrectionRule にある．この型は，その規則を使って補正の状態を進める
@MainActor
final class EnglishWordCorrector {
    /// 打ったキーの rawStart 番目から始まる keys(読みでは kanaStart 文字目から)を word に直している
    struct Correction: Equatable {
        var rawStart: Int
        var kanaStart: Int
        var keys: String
        var word: String
        /// 辞書に無い綴りを似た英単語に直したもの(「pthon」→「python」)．ローマ字として読めない並びはこれになりやすいので，
        /// 日本語の打ち間違い(「tkitou」→ 適当)と取り合ったら日本語に譲る
        var isMisspelling = false
    }

    /// 綴りを直した英単語を，日本語の打ち間違いの見直しにかけるか．ローマ字として読めない並びは綴りの誤りにも
    /// 日本語の打ち間違い(tkitou → 適当)にも見えるので，日本語として直せるなら日本語に譲る
    func yieldsToJapanese(in composition: Composition) -> Bool {
        guard let active, active.isMisspelling else { return false }
        let following = KanaWidth.hiragana(from: followingReading(in: composition).conversionReading)
        return following.isEmpty || !TypoCorrectionRule.startsLikeFollowingEnglish(following)
    }

    /// 英単語のあとにローマ字を打ったときの扱い
    enum FollowingInput: Equatable {
        /// まだかなになり切っていないので，補正を保って次のキーを待つ(「python」+「h」)
        case waiting
        /// 補正を求め直す．英単語を確定させたあとか，英字のまま残ったとき
        case reevaluate
    }

    /// 補正を求めるときの入力先の文脈(R-06)
    struct Context {
        /// 日本語の文の中にある英単語だけを直すか(プログラミング用のアプリ)
        var correctsOnlyInJapanese = false
        /// 組み立てを始める前の，入力位置の直前の文字
        var precedingCharacter: Character?
        /// 読みの記号で分けた部分を調べるとき，その部分より前に日本語があるか(「設定は、」+「python」)
        var followsJapanese = false
    }

    private let lexicon: any EnglishLexicon
    private let settings: any SettingsReading
    private let converter: any KanaKanjiConverting
    private let classifier: WordLanguageClassifier
    private let loanwords = LoanwordMemo()

    private(set) var active: Correction?
    /// 最後に補正を求めたときの入力先の文脈．英単語を延ばすとき(handleFollowingRomaji)にも同じ文脈で探す
    private var context = Context()
    /// 利用者が Space で取り消した補正の位置．同じ位置では補正し直さない(Q-01)
    private var dismissedKanaStart: Int?
    /// 打鍵が止まったときに読みの中から英単語にした語．続きを打ったあとの読みで 1 回だけ見分け直す(freezeWordReadAsRomaji)
    private var tentative: TentativeWord?
    /// 打ちかけの子音まで含めて延ばす前の補正(handleFollowingRomaji)
    private var extendedFrom: Correction?
    /// 記号で終わった部分のうち，英単語を見分け終えたところ(打ったキーの数)．同じ部分を何度も調べない(freezeFinishedRegions)
    private var examinedRawCount = 0
    /// 綴りの誤りを探すか．Backspace で消した直後だけ false
    private var allowsMisspelling = true

    /// 打鍵が止まったときに英単語にした語と，その前後の読み．止まったところが語の終わりとは限らず，
    /// 語の途中まで(「めちゃくちゃ」の「metyaku」)を英単語と後ろの日本語(met + 役)に取り違えることがあるため，前の読みを覚えておく
    private struct TentativeWord {
        /// 英単語にする前の読み
        var typed: Composition
        /// 英単語にしたあとの読み
        var frozen: Composition
        var rawStart: Int
        var keys: String
    }

    /// 読みの中の英単語を見分けた結果(freezeWordReadAsRomaji)
    enum RomajiWordOutcome: Equatable {
        /// 読みを変えていない
        case unchanged
        /// 英単語として確定させた
        case frozen
        /// 打鍵が止まったときに英単語にした語を，続きを打ったあとの読みで日本語に戻した
        case restored
    }

    init(lexicon: any EnglishLexicon, settings: any SettingsReading, converter: any KanaKanjiConverting, classifier: WordLanguageClassifier) {
        self.lexicon = lexicon
        self.settings = settings
        self.converter = converter
        self.classifier = classifier
    }

    /// 読みの末尾から英単語を探して，補正を求め直す．
    /// - Parameter context: 入力先の文脈．プログラミング用のアプリでは日本語の文の中の英単語だけを直す(R-06)
    /// 見つけた補正をいったん取り下げる．手がかり(読みのもっともらしさ)を待たずに探したときに，そろうまで補正を見せないために使う．
    /// そろったら update を呼び直す
    func withhold() {
        active = nil
    }

    /// 英単語にするのをやめているか．Esc で打ったままに戻したあと，その読みを確定させるか消すまで(suspend)
    private(set) var isSuspended = false

    /// この読みのあいだ，英単語にするのをやめる．Esc で英単語を打ったままに戻したときに呼ぶ．
    /// 戻したあとに打ち足しても，変換・確定しても，英単語にし直さない(reset で戻る)
    func suspend() {
        active = nil
        extendedFrom = nil
        tentative = nil
        isSuspended = true
    }

    /// 英単語を探せる読みか．英単語の見分けは，打ったキーを標準の綴りのローマ字として読み直して決める
    /// (WordLanguageClassifier.reading・TypoCorrectionRule)．カスタムのローマ字の表では同じキーが別のかなになり，
    /// 読み直した結果が打った読みと合わないので，探さない(英単語は Shift や英字入力で打つ)
    static func isAvailable(for composition: Composition) -> Bool {
        !composition.usesCustomRomajiTable
    }

    /// - Parameter afterDeletion: Backspace で消した直後か．消したばかりの綴り(「python」から n を消した「pytho」)を，綴りの誤りとして直し戻さない
    func update(for composition: Composition, context: Context = Context(), afterDeletion: Bool = false) {
        self.context = context
        if afterDeletion { examinedRawCount = min(examinedRawCount, composition.rawKeys?.count ?? 0) }
        allowsMisspelling = !afterDeletion
        defer { allowsMisspelling = true }
        // カスタムのローマ字の表では英単語を探さない(isAvailable)
        guard settings.current.correction.english, !isSuspended, Self.isAvailable(for: composition) else {
            active = nil
            return
        }
        active = search(in: composition, includingPending: false)
    }

    /// 補正の対象を探す．includingPending なら，打ちかけのローマ字も英単語に含めて探す(英単語を延ばすとき)
    private func search(in composition: Composition, includingPending: Bool) -> Correction? {
        let rule = TypoCorrectionRule(level: settings.current.typoCorrection)
        let customization = settings.current.correction
        let kana = Array(composition.kana)
        // 直さない語を含む部分と，識別子の一部(「user_」「a.」「userN」のあと)は除く
        let tails = rule.tails(in: composition, includingPending: includingPending)
            .filter { $0.kanaStart != dismissedKanaStart && !customization.isException(keys: $0.keys, reading: "") && !readsAsShortJapanese($0.keys) }
            .filter { tail in
                let before = tail.kanaStart > 0 ? kana[tail.kanaStart - 1] : context.precedingCharacter
                return !(before.map(TypoCorrectionRule.continuesIdentifier) ?? false)
                    && correctsWord(at: tail.kanaStart, in: kana)
            }
        if let capitalized = capitalizedWord(in: composition, includingPending: includingPending, atRest: false) { return capitalized }
        if let extended = extendedFrozenWord(in: composition, includingPending: includingPending) { return extended }
        // 0. 利用者が足した置き換えの決まり(「teh」→「the」)を，長い部分から探す
        if let tail = tails.first(where: { customization.rule(for: $0.keys) != nil }), let custom = customization.rule(for: tail.keys) {
            return Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: tail.keys, word: custom.word)
        }
        // 綴りの誤り．どの部分を調べるかは TypoCorrectionRule.misspellingTails にある
        func misspelling(startingBefore bound: Int?) -> Correction? {
            guard allowsMisspelling else { return nil }
            for tail in rule.misspellingTails(from: tails) where (bound.map({ tail.rawStart < $0 }) ?? true)
                && !TypoCorrectionRule.endsWithJapaneseAfterLetters(tail.keys) {
                // 先頭を大文字にした語(人名など)は，打ったとおりにする．綴りは直さない
                if tail.keys.first?.isUppercase == true { continue }
                // 英単語に続けて打った「n」は，助詞などの打ちかけ(「windows」+「no」)のことが多い．綴りの誤り(「windowsn」→ windows)にしない
                if composition.pending == "n", tail.keys.hasSuffix("n"), lexicon.isWord(String(tail.keys.dropLast())) { continue }
                if let word = rule.correction(for: tail.keys, isWord: false, suggestions: lexicon.suggestions(for: tail.keys)) {
                    return Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: tail.keys, word: word, isMisspelling: true)
                }
            }
            return nil
        }
        // 1. 英単語そのものを，長い部分から探す．ただし，それより長い部分が英字の打ち始めからの綴りの誤りなら，そちらを直す．
        //    「jvascript」の「script」は英単語だが，打ったのは javascript のつもりなので，英単語全体で直す
        for tail in tails {
            guard let word = englishWord(tail.keys) else { continue }
            return misspelling(startingBefore: tail.rawStart)
                ?? Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: tail.keys, word: word)
        }
        // 2. 英単語の終わりが次の日本語の綴りにかかったもの(「react」+「wo」)．綴りの誤りより先に調べる
        //    (「reactwo」の「ctwo」に two を返す綴りの候補で，react を two にしないため)
        // 3. 長い英単語かその綴りの誤りのあとに日本語を続けたもの(「javascript」+「wo」，「jvascript」+「de」)
        let long = allowsMisspelling ? longWordBeforeJapanese(tails: tails, rule: rule) : nil
        if let found = wordReadAsRomaji(in: composition, onlyUnreadable: true) {
            // 見つけた語が長い方の後ろの部分(「jvascript」の「script」)なら，長い方を直す
            if let long, long.rawStart < found.rawStart, long.rawStart + long.keys.count >= found.rawStart + found.keys.count { return long }
            return found
        }
        if let long { return long }
        // 4. 綴りの誤り
        return misspelling(startingBefore: nil)
    }

    /// 長い英単語かその綴りの誤りのあとに，助詞などで始まる日本語を続けたもの．後ろの日本語まで含めた並び(「jvascriptde」)には
    /// 近い語が無いので，日本語として読める後ろを除いた並びで探す．短い語は，日本語の打ち間違いの一部と取り違えやすいので探さない
    private func longWordBeforeJapanese(tails: [Composition.Tail], rule: TypoCorrectionRule) -> Correction? {
        let misspellingTails = rule.misspellingTails(from: tails)
        for tail in tails where tail.keys.first?.isLowercase == true {
            let keys = Array(tail.keys)
            let stems = stride(from: keys.count - 1, through: DefaultSettings.minimumLongWordLength, by: -1).filter { end in
                WordLanguageClassifier.reading(of: String(keys[end...])).map(TypoCorrectionRule.startsLikeFollowingEnglish) ?? false
            }.map { String(keys[..<$0]) }
            func correction(_ stem: String, _ word: String, isMisspelling: Bool) -> Correction {
                Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: stem, word: word, isMisspelling: isMisspelling)
            }
            for stem in stems { if let word = englishWord(stem) { return correction(stem, word, isMisspelling: false) } }
            for stem in stems where misspellingTails.contains(tail) && WordLanguageClassifier.reading(of: stem) == nil {
                if let word = rule.correction(for: stem, isWord: false, suggestions: lexicon.suggestions(for: stem)) {
                    return correction(stem, word, isMisspelling: true)
                }
            }
        }
        return nil
    }

    /// 読みの start 文字目から始まる英単語を直してよいか．プログラミング用のアプリでは，日本語の文の中にある語だけを直す(R-06)
    private func correctsWord(at start: Int, in kana: [Character]) -> Bool {
        !context.correctsOnlyInJapanese || context.followsJapanese
            || TypoCorrectionRule(level: settings.current.typoCorrection)
                .isInJapaneseSentence(before: kana.prefix(start), precedingCharacter: context.precedingCharacter)
    }

    /// 英単語として確定させた部分(freezeWords)
    enum FrozenEnglish {
        /// 読み(最後の記号より後ろ)の全体(「Let's 」+「make」)
        case wholeReading
        /// 読みの中の英単語(「gitwotukau」の git)
        case wordInReading
    }

    /// 読み(最後の記号より後ろ)の中の英単語を見分けて，英単語として確定させる．打鍵が止まったときと変換・確定の前に呼ぶ．
    /// 1 文に英単語がいくつもあるとき(「filewosaveshita」)は，前から順に DefaultSettings.maximumWordsReadAsRomaji 個まで確定させる
    /// - Parameters:
    ///   - leftContext: 読みの前の文字列から決めた，見分けの手がかり
    ///   - tentatively: 打鍵が止まっただけで，語が続くかもしれないか(freezeWordReadAsRomaji)
    ///   - restored: 打鍵が止まったときに英単語にした語を，日本語に戻したら true にする
    func freezeWords(in composition: inout Composition, leftContext: WordLanguageContext, tentatively: Bool, restored: inout Bool) -> FrozenEnglish? {
        let start = composition.lastRegionStart
        // 記号のあとの語は，記号までの読みを手がかりにする
        let wordContext = start.kanaCount == 0 ? leftContext : WordLanguageContext.of(precedingText: String(composition.kana.prefix(start.kanaCount)))
        if freezeWholeTypedWord(in: &composition) { return .wholeReading }
        // 末尾の「n」で手を止めたときは，日本語の途中(「もろなが」の moron)かもしれないので，前の語か利用者の設定で英語と決まる語だけを英語にする
        let mayContinue = tentatively && !composition.pending.isEmpty && wordContext != .afterEnglish
            && !settings.current.wordLanguage.englishWords.contains(lastRegionKeys(of: composition) ?? "")
        if !mayContinue, freezeEnglishWord(in: &composition, context: wordContext, tentatively: tentatively) { return .wholeReading }
        // 子音で終わる英単語の綴りの誤り(「jvascript」)は，最後のキーが打ちかけで残り，打っているあいだは探せない．
        // 語の一部だけ(「script」)を英単語にする前に，英字の打ち始めからの綴りの誤りかを調べる
        if active == nil, !composition.isSettled, !isSuspended, Self.isAvailable(for: composition), settings.current.correction.english,
           let found = search(in: composition, includingPending: true), found.isMisspelling, found.keys.count >= DefaultSettings.minimumLongWordLength {
            active = found
            return .wordInReading
        }
        var count = 0
        while count < DefaultSettings.maximumWordsReadAsRomaji {
            let outcome = freezeWordReadAsRomaji(in: &composition, tentatively: tentatively)
            if count == 0, outcome == .restored { restored = true }
            guard outcome == .frozen else { break }
            count += 1
        }
        if resplit(in: &composition, isFinal: !tentatively) { return .wordInReading }
        return count > 0 ? .wordInReading : nil
    }

    /// 最後の記号より後ろの打ったキーを，英字のまま入れる部分と日本語に分け直す(EnglishSpanSearch)．
    /// 辞書に無い名前(「chezmoi」)，辞書の語をつないだ語(「deepseek」)，助詞などで始まらない日本語の続く略語(「usbmemori」)は，
    /// 語を 1 つずつ探す決まりでは見つからないので，ローマ字として読めない英字が残っているときに，並びの全体を見て範囲を選ぶ．
    /// - Returns: 読みを変えたか
    private func resplit(in composition: inout Composition, isFinal: Bool) -> Bool {
        let customization = settings.current.correction
        let start = composition.lastRegionStart
        guard customization.english, settings.current.typoCorrection != .off, !isSuspended, Self.isAvailable(for: composition),
              // 利用者が取り消した補正のある読みは，そのままにする
              dismissedKanaStart == nil,
              let raw = composition.rawKeys, let keys = lastRegionKeys(of: composition), !keys.isEmpty,
              keys.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
        func moved(_ range: Range<Int>) -> Range<Int> { range.lowerBound - start.rawCount..<range.upperBound - start.rawCount }
        var known = composition.frozenWordKeyRanges.filter { $0.lowerBound >= start.rawCount }
        // 綴りの誤りとして直した語．英字のまま入れるほうがよければ，打ったとおりに戻す(「usbtun」の sbtun → stun)
        var corrected = composition.correctedEnglishWords.filter { $0.keys.lowerBound >= start.rawCount }
        if let active {
            let range = active.rawStart..<(active.rawStart + active.keys.count)
            if active.word.lowercased() == active.keys.lowercased() { known.append(range) } else { corrected.append((range, active.word)) }
        }
        let search = EnglishSpanSearch(keys: keys, known: known.map(moved), corrected: corrected.map { moved($0.keys) }, isFinal: isFinal,
                                       isTerm: { [lexicon] word in lexicon.spelling(of: word.lowercased()).map { $0 == word || word == word.lowercased() } ?? false }, isWord: { [self] in englishWord($0) != nil },
                                       plausibility: { [converter] in converter.plausibility(of: $0) })
        let all = Array(raw)
        let words = search.spans().compactMap { span -> Composition.EnglishRange? in
            let range = span.keys.lowerBound + start.rawCount..<span.keys.upperBound + start.rawCount
            let typed = String(all[range])
            guard !customization.isException(keys: typed, reading: "") else { return nil }
            switch span.kind {
            case .term: return .init(keys: range, word: englishWord(typed) ?? typed)
            case .word:
                let word = englishWord(typed) ?? typed
                return .init(keys: range, word: word, evidence: evidence(for: typed, as: word))
            case .compound: return .init(keys: range, word: typed)
            case .corrected: return .init(keys: range, word: corrected.first { $0.keys == range }?.word ?? typed)
            // 辞書に無い並びは，日本語の打ち間違いを取り違えたことがあるので，見直しで読み直せるようにしておく
            case .unlisted: return .init(keys: range, word: typed, evidence: .unlisted)
            }
        }
        let current = (known + corrected.map(\.keys)).sorted { $0.lowerBound < $1.lowerBound }
        guard words.map(\.keys) != current, let rebuilt = composition.rebuilding(from: start, words: words),
              // プログラミング用のアプリでは，日本語の文の中にある語だけを英字にする(R-06)
              words.allSatisfy({ word in
                  correctsWord(at: rebuilt.boundaries.first { $0.rawCount == word.keys.lowerBound }?.kanaCount ?? 0, in: Array(rebuilt.kana))
              }), rebuilt.displayReading != composition.displayReading || active != nil else { return false }
        composition = rebuilt
        active = nil
        extendedFrom = nil
        tentative = nil
        return true
    }

    // MARK: - 英字の名前の中の記号

    /// 英字にはさまれた「/」で打った記号(「Mac・Windows」)を「/」にする．日本語にはさまれたもの(「山・川」)と，片側だけが英字のもの(「PC・スマホ」)は変えない．
    /// 読みの先頭の「/」は，英字が続けば(「/repro」)「/」にする．文は中黒で始まらないため
    /// - Parameters:
    ///   - atRest: 打鍵が止まったか，変換・確定の前か
    ///   - isFinal: 変換・確定の前か．末尾の打ちかけの子音も英字とみなす(「km/h」)
    func joinSlashes(in composition: inout Composition, atRest: Bool = false, isFinal: Bool = false) {
        guard composition.containsSymbols, !isSuspended else { return }
        let shown = settings.current.slash.text
        guard shown != "/" else { return }
        // 「/」のすぐ後ろの語を英単語にして見せているなら，読みの中に確定させてから調べる(「client/」+「server」)
        if atRest, let active, !active.isMisspelling, active.rawStart == composition.lastRegionStart.rawCount { commit(into: &composition) }
        if atRest { freezeWordsBesideSlashes(in: &composition, shown: shown) }
        for symbol in composition.symbolPositions(includesPending: isFinal)
        where symbol.key == "/" && String(symbol.text) == shown && symbol.precedesEnglish && (symbol.followsEnglish || symbol.rawIndex == 0)
            // 数字のあいだの「/」は，数字の区切りの設定で決まる(SymbolTable.separatorBetweenDigits)
            && !symbol.isBetweenDigits {
            composition.joinSymbol(at: symbol.rawIndex, as: "/")
        }
    }

    /// 片側が英字の「/」の，もう片側の短い英単語(「on/off」の on，「and/or」の or)を英単語にする．かなに読めてしまう短い語は
    /// ふだんは日本語のままにするが，英字と「/」で並べたものは英単語とみなす．「/」で始まる並び(「/usr/bin/php」)は，打ったとおりの綴りにする
    private func freezeWordsBesideSlashes(in composition: inout Composition, shown: String) {
        guard Self.isAvailable(for: composition), settings.current.correction.english, settings.current.typoCorrection != .off,
              let raw = composition.rawKeys else { return }
        let keys = Array(raw)
        let isPath = keys.first == "/"
        // 1 つ英単語にすると，その隣の語も調べられるようになる(「/usr/bin/php」の usr → bin)
        for _ in 0..<DefaultSettings.maximumWordsReadAsRomaji {
            let sides = composition.symbolPositions().flatMap { symbol -> [Range<Int>] in
                // パス(「/home/tomo」)は，「/」の前後の語が英単語でなくても，英字だけなら全部英字の並びにする
                guard symbol.key == "/", [shown, "/"].contains(String(symbol.text)), symbol.followsEnglish || symbol.precedesEnglish || isPath else { return [] }
                return (symbol.followsEnglish ? [] : [symbol.before]) + (symbol.precedesEnglish ? [] : [symbol.after])
            }.filter { side in
                (isPath ? side.count >= 1 : (2...DefaultSettings.minimumWordReadAsRomajiLength).contains(side.count))
                    && keys[side].allSatisfy { $0.isASCII && $0.isLowercase && $0.isLetter }
                    // パスの中の名前は，英語の辞書に無くても(「/usr/bin」の usr)，かなに読めても(「/home/tomo」)英字とみなす
                    && (isPath || lexicon.isWord(String(keys[side])))
            }
            guard !sides.isEmpty else { break }
            let words = (englishRanges(in: composition, keys: keys, excluding: sides) + sides.map { .init(keys: $0, word: String(keys[$0])) })
                .sorted { $0.keys.lowerBound < $1.keys.lowerBound }
            guard let rebuilt = composition.rebuilding(from: .init(rawCount: 0, kanaCount: 0), words: words) else { break }
            composition = rebuilt
        }
        // 先頭の「/」は，打鍵が止まったときに「/」に替えて記号でなくなっていることがあるので，読みの 2 文字目で見る
        guard isPath, composition.kana.dropFirst().first.map(Composition.isAlphanumeric) ?? false else { return }
        let typed = englishRanges(in: composition, keys: keys, excluding: []).map { Composition.EnglishRange(keys: $0.keys, word: String(keys[$0.keys])) }
        if let rebuilt = composition.rebuilding(from: .init(rawCount: 0, kanaCount: 0), words: typed) { composition = rebuilt }
    }

    /// 読みの中に確定させた英単語(綴りを直したものも含む)のうち，excluding に重ならないもの．読みを組み立て直すとき(Composition.rebuilding)に使う
    private func englishRanges(in composition: Composition, keys: [Character], excluding: [Range<Int>]) -> [Composition.EnglishRange] {
        (composition.frozenWordKeyRanges.map {
            let typed = String(keys[$0]), word = englishWord(typed) ?? typed
            return Composition.EnglishRange(keys: $0, word: word, evidence: evidence(for: typed, as: word))
        }
            + composition.correctedEnglishWords.map { Composition.EnglishRange(keys: $0.keys, word: $0.word) })
            .filter { word in !excluding.contains { $0.overlaps(word.keys) } }
    }

    /// 句点として入れた「.」のうち，ファイル名やドメインの中のもの(「settei.json」「example.com」「.env」)を「.」にし，前後の語を打ったままの英字にする．
    /// 句点のあとに文が続くもの(「行った。ごはん」)は変えない(TypedFileName)．打鍵が止まったときと変換・確定の前に，freezeWords のあとに呼ぶ．
    /// - Returns: 読みを変えたか
    func joinFileNames(in composition: inout Composition) -> Bool {
        let period = settings.current.punctuation.period
        guard composition.containsSymbols, settings.current.correction.english, settings.current.typoCorrection != .off, !isSuspended,
              Self.isAvailable(for: composition), period != ".",
              let raw = composition.rawKeys else { return false }
        let keys = Array(raw)
        let symbols = composition.symbolPositions()
        guard symbols.contains(where: { $0.key == "." }) else { return false }
        var names: [Range<Int>] = []
        var dots: Set<Int> = []
        // 後ろの「.」から決める(「example.co.jp」「app.config.js」の前の「.」は，後ろの「.」がドメインや拡張子の前だと分かってから決まる)
        for (index, symbol) in symbols.enumerated().reversed() where symbol.key == "." && (String(symbol.text) == period || symbol.text == ".") {
            let after = String(keys[symbol.after])
            let continues = symbols.indices.contains(index + 1) && symbols[index + 1].rawIndex == symbol.after.upperBound
                && dots.contains(symbols[index + 1].rawIndex) && !symbol.after.isEmpty
            var ending: (keys: String, kind: TypedFileName.Ending)?
            if continues, after.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) {
                ending = (after, .code)
            } else if symbol.before.isEmpty {
                // 「.」で始まる名前．文は句点で始まらないので，読みの先頭か，ほかの記号のすぐ後ろのもの
                ending = TypedFileName.dotName(atHeadOf: after, isFollowing: { self.follows($0, name: after, isParticleOnly: false) }).map { ($0, .code) }
            } else {
                ending = TypedFileName.ending(atHeadOf: after, isFollowing: { self.follows($0, name: after, isParticleOnly: !symbol.followsEnglish) })
            }
            guard let ending else { continue }
            var stem: Range<Int>?
            if !symbol.before.isEmpty {
                guard let found = stemRange(before: symbol, ending: ending.kind, in: composition, keys: keys) else { continue }
                stem = found.isEmpty ? nil : found
            }
            dots.insert(symbol.rawIndex)
            names.append(symbol.after.lowerBound..<symbol.after.lowerBound + ending.keys.count)
            if let stem { names.append(stem) }
        }
        guard !dots.isEmpty else { return false }
        commit(into: &composition)
        // もう確定させた英単語のうち，名前に重ならないものは残す
        let words = (englishRanges(in: composition, keys: keys, excluding: names)
            + Set(names).map { Composition.EnglishRange(keys: $0, word: String(keys[$0])) }).sorted { $0.keys.lowerBound < $1.keys.lowerBound }
        guard var joined = composition.rebuilding(from: .init(rawCount: 0, kanaCount: 0), words: words) else { return false }
        for dot in dots { joined.joinSymbol(at: dot, as: ".") }
        guard joined.displayReading != composition.displayReading else { return false }
        composition = joined
        extendedFrom = nil
        tentative = nil
        return true
    }

    /// 拡張子の後ろに残ったキー(rest)が，名前のあとに続く日本語か．name は「.」のあと全体．
    /// 全体を日本語の文として読んだほうがもっともらしいとき(「.nettowa-ku」の net + とわーく)は違う
    private func follows(_ rest: Substring, name: String, isParticleOnly: Bool) -> Bool {
        var following = Composition()
        for key in rest {
            guard key.isASCII, key.isLowercase || key == "-" else { return false }
            following.insertRomaji(key)
        }
        guard !following.containsInvalidRomaji, following.isSettled else { return false }
        let reading = following.conversionReading
        let startsWithParticle = TypoCorrectionRule.startsLikeFollowingEnglish(reading)
        guard startsWithParticle || (!isParticleOnly && reading.first.map { !"んっーゃゅょぁぃぅぇぉ".contains($0) } ?? false) else { return false }
        guard let whole = WordLanguageClassifier.reading(of: name) else { return true }
        return converter.plausibility(of: reading) - DefaultSettings.fileNameEndingCost > converter.plausibility(of: whole)
    }

    /// 「.」の前の語のうち，打ったままの英字にする範囲．日本語のまま残す名前(「議事録.pdf」)なら空，名前でなければ(文の終わりなら) nil
    private func stemRange(before symbol: Composition.SymbolPosition, ending: TypedFileName.Ending, in composition: Composition, keys: [Character]) -> Range<Int>? {
        let end = symbol.before.upperBound
        if symbol.followsEnglish {
            // 英字として入れた語．確定させた英単語は，辞書の書き方(Docker)でなく打ったとおりにする
            return composition.frozenWordKeyRanges.first { $0.upperBound == end && $0.lowerBound >= symbol.before.lowerBound } ?? end..<end
        }
        // 英字のあとに日本語が続く部分(「READMEtosettei」)は，英字より後ろだけを調べる
        let start = keys[symbol.before].lastIndex { !($0.isASCII && ($0.isLowercase || $0 == "-")) }.map { $0 + 1 } ?? symbol.before.lowerBound
        let afterWord = composition.frozenWordKeyRanges.last { $0.upperBound <= end && $0.lowerBound >= symbol.before.lowerBound }?.upperBound ?? start
        let part = max(start, afterWord)..<end
        guard !part.isEmpty else { return nil }
        let typed = String(keys[part])
        guard typed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        // 部分の全体が英単語(「memo」「main」)．ローマ字として読める拡張子の前では，よく使う日本語(「それ。ご」)を英単語にしない
        if typed.allSatisfy(\.isLetter), englishWord(typed) != nil {
            let reading = WordLanguageClassifier.reading(of: typed)
            if ending != .readable || reading.map({ converter.plausibility(of: $0) < DefaultSettings.commonJapaneseWordPlausibility }) ?? true { return part }
        }
        guard ending != .readable else { return nil }
        // ローマ字として読めない英字を含む名前(「config」→ こんふぃg)は，日本語が前に付いていなさそうな短いものだけ，部分の全体を名前とみなす
        if WordLanguageClassifier.reading(of: typed) == nil {
            return ending == .code && typed.count <= DefaultSettings.maximumTypedFileStemLength ? part : nil
        }
        // かなになった語は，最後の文節が名詞だけのときに名前とみなす．「です」「行った」で終わる文のあとの「.」は句点
        let boundaries = composition.boundaries.filter { part.contains($0.rawCount) || $0.rawCount == end }
        guard let first = boundaries.first, let last = boundaries.last, last.rawCount == end else { return nil }
        let reading = String(Array(composition.kana)[first.kanaCount..<last.kanaCount])
        let words = converter.segmentationWords(for: reading)
        guard words.reduce(0, { $0 + $1.readingCount }) == reading.count, let clause = ClauseSplitter.clauses(of: words).last,
              clause.readingCount >= 2 else { return nil }
        var position = reading.count
        for word in words.reversed() where position > reading.count - clause.readingCount {
            guard word.startsWithNoun, !word.isFunctionWord, !word.endsWithParticle else { return nil }
            position -= word.readingCount
        }
        guard ending == .code else { return end..<end }
        let stemStart = first.kanaCount + reading.count - clause.readingCount
        return boundaries.first { $0.kanaCount == stemStart }.map { $0.rawCount..<end }
    }

    /// 記号を打つ前に，打ち終えた語を英単語として確定させる(「window」+「,」→「window、」)．
    /// ここで調べるのは，打鍵が止まったときに英単語にした語と，辞書を引くだけで分かる語(子音で終わる英単語など)だけ．
    /// 読みのもっともらしさの要る語(「gitwotukau」の git)は，あとで freezeFinishedRegions が調べる
    func finishWord(in composition: inout Composition) {
        guard !isSuspended, Self.isAvailable(for: composition) else { return }
        if freezeWholeTypedWord(in: &composition) { return }
        if active == nil, tentative != nil {
            _ = freezeWordReadAsRomaji(in: &composition)
        } else if active == nil {
            active = extendedFrozenWord(in: composition, includingPending: true) ?? wholeWordEndingWithPendingConsonant(in: composition)
        }
        commit(into: &composition)
        tentative = nil
    }

    /// 記号で終わった部分(「gitwotukau,」の「gitwotukau」)の英単語を見分けて，英単語として確定させる．部分ごとに 1 回だけ調べる．
    /// 打鍵が止まったときと変換・確定の前に，freezeWords より先に呼ぶ．読みを変えたら true
    func freezeFinishedRegions(in composition: inout Composition, leftContext: WordLanguageContext) -> Bool {
        guard !isSuspended, Self.isAvailable(for: composition) else { return false }
        var changed = false
        while let region = composition.finishedRegions.first(where: { $0.end.rawCount > examinedRawCount }) {
            examinedRawCount = region.end.rawCount
            let before = composition.kana.prefix(region.start.kanaCount)
            let part = EnglishWordCorrector(lexicon: lexicon, settings: settings, converter: converter, classifier: classifier)
            part.context = Context(correctsOnlyInJapanese: context.correctsOnlyInJapanese, precedingCharacter: before.last ?? context.precedingCharacter,
                                   followsJapanese: context.followsJapanese || before.contains(where: WordLanguageJudge.isJapanese))
            part.dismissedKanaStart = dismissedKanaStart.map { $0 - region.start.kanaCount }
            var reading = composition.extracting(region)
            var restored = false
            let partContext = before.isEmpty ? leftContext : WordLanguageContext.of(precedingText: String(before))
            guard part.freezeWords(in: &reading, leftContext: partContext, tentatively: false, restored: &restored) != nil else { continue }
            let shift = composition.replace(region, with: reading)
            // 後ろの部分の補正の位置を，読みの長さが変わった分だけずらす
            active?.kanaStart += shift
            extendedFrom?.kanaStart += shift
            if let start = dismissedKanaStart, start >= region.end.kanaCount { dismissedKanaStart = start + shift }
            changed = true
        }
        return changed
    }

    /// 今までに打った部分を，英単語を見分け終えたことにする．打ち間違いを直した読みに記号を続けたときに使う(直した読みから英単語を探さない)
    func skipRegions(upTo rawCount: Int) {
        examinedRawCount = max(examinedRawCount, rawCount)
    }

    /// 読み(記号があれば最後の記号より後ろ)の全体が，英語にも日本語にも読める語(「make」→ まけ)で，英語にすると見分けたら英単語として確定させる．
    /// ローマ字入力では日本語を打つのが主なので，前が英語のとき(「Let's」のあと)と，利用者が英語にすると決めた語だけを英語にする
    /// (WordLanguageJudge の japaneseFirst)．打鍵が止まったときと変換・確定の前に呼ぶ．確定させたら true
    ///
    /// 打ったもの全体がかなに読み切れる綴りは，打鍵が止まったとき(tentatively)は日本語の途中かもしれないので日本語のままにし，
    /// 変換・確定では，日本語として読んだ文と英単語の点を比べる(outweighsWholeReading．「data」「feature」)
    func freezeEnglishWord(in composition: inout Composition, context: WordLanguageContext, tentatively: Bool) -> Bool {
        let start = composition.lastRegionStart
        // 打ちかけの「n」で終わる語(「button」)の確定は，ほかの子音で終わる語(「window」)と同じに，全体でももっともらしさを見る
        let isWholeInput = start.rawCount == 0 && composition.pending.isEmpty
        guard let keys = wholeReadingKeys(of: composition),
            classifier.language(of: keys, context: context, mode: .japaneseFirst, isWholeInput: isWholeInput) == .english
                || (isWholeInput && !tentatively && outweighsWholeReading(keys)) else { return false }
        active = Correction(rawStart: start.rawCount, kanaStart: start.kanaCount, keys: keys, word: lexicon.spelling(of: keys) ?? keys)
        commit(into: &composition)
        return true
    }

    /// 打ったもの全体(keys)を，日本語として読むより英単語とみなすほうが，はっきりもっともらしいか(DefaultSettings.wholeEnglishWordMargin)．
    /// 利用者が日本語にすると決めた綴り(設定の語・決まり，ユーザー辞書の読み)では false
    private func outweighsWholeReading(_ keys: String) -> Bool {
        guard keys.count >= DefaultSettings.minimumWordReadAsRomajiLength, classifier.isEnglishWord(keys), lexicon.isListed(keys), !isWrittenInJapanese(keys),
              !settings.current.wordLanguage.rules.contains(where: { $0.word == keys && $0.language == .japanese }),
              let reading = WordLanguageClassifier.reading(of: keys) else { return false }
        let sentence = EnglishSentence(converter: converter, lexicon: lexicon, japanese: reading, usesLanguageModel: false, loanwords: loanwords)
        return sentence.advantage(before: "", word: keys, after: "", above: DefaultSettings.wholeEnglishWordMargin) != nil
    }

    /// 打ったキー(記号があれば最後の記号より後ろ)の全体が 1 つの英単語で，ローマ字として読めない(日本語ではない)のに，読みがその英単語になっていなければ，
    /// 全体をその英単語として確定させる．長い英単語は，途中まで打ったところが別の語の綴りの誤りに見えて直され
    /// (「astro」→ strew)，続きがかなになって確定してしまうことがある(「astronomy」→ あstrewのmy)．
    /// 打鍵が止まったときと変換・確定の前に呼ぶ．確定させたら true
    func freezeWholeTypedWord(in composition: inout Composition) -> Bool {
        let start = composition.lastRegionStart
        guard !isSuspended, Self.isAvailable(for: composition), settings.current.correction.english, settings.current.typoCorrection != .off,
            let keys = lastRegionKeys(of: composition), keys.count >= DefaultSettings.minimumCorrectionLength, keys.count <= DefaultSettings.maximumCorrectionLength,
            keys.allSatisfy({ $0.isASCII && $0.isLowercase && $0.isLetter }), WordLanguageClassifier.reading(of: keys) == nil,
            !settings.current.correction.isException(keys: keys, reading: ""), let word = englishWord(keys),
            // 途中を英単語として直したか確定させたときだけ．まだ何も直していない読み(「hand」)は，今までどおりの決まりで見分ける
            active != nil || (composition.frozenReadingEnd > start.kanaCount && composition.kana.dropFirst(start.kanaCount) != word) else { return false }
        if let current = active, current.rawStart == start.rawCount, current.keys == keys, current.word == word { return false }
        active = Correction(rawStart: start.rawCount, kanaStart: start.kanaCount, keys: keys, word: word)
        commit(into: &composition)
        return true
    }

    /// 打ったキーのうち，最後の記号より後ろ．記号が無ければ全体
    private func lastRegionKeys(of composition: Composition) -> String? {
        composition.rawKeys.map { String($0.dropFirst(composition.lastRegionStart.rawCount)) }
    }

    /// freezeEnglishWord が英語か日本語かを見分けるキーの並び(記号より後ろの全体が小文字の英字で，ローマ字として読める)．見分けないときは nil
    private func wholeReadingKeys(of composition: Composition) -> String? {
        guard active == nil, !isSuspended, Self.isAvailable(for: composition), settings.current.correction.english, settings.current.typoCorrection != .off,
            let keys = lastRegionKeys(of: composition), !keys.isEmpty, keys.allSatisfy({ $0.isASCII && $0.isLowercase && $0.isLetter }),
            composition.isSettled,
            WordLanguageClassifier.reading(of: keys) != nil else { return nil }
        return keys
    }

    /// freezeEnglishWord が語を見分けるために変換して調べる読み．見分けないとき，変換を求めずに決まるときは nil．
    /// 打鍵が止まったときに使う変換を，前もって裏で求めておくのに使う(InputSession.prepareSettle)
    func readingToClassify(in composition: Composition) -> String? {
        wholeReadingKeys(of: composition).flatMap { classifier.readingToConvert(for: $0, mode: .japaneseFirst) }
    }

    /// ローマ字として読んだかなが，英単語にしない長さ(設定)以下か(「make」→ まけ，「line」→ りね)．
    /// ローマ字として読めない並び(「pthon」)は日本語ではないので false．利用者が「いつも英語」にした語も false．
    /// 前の語で英語と見分ける語(「Let's make」)は freezeEnglishWord が見分け方の決まりで決める
    private func readsAsShortJapanese(_ keys: String) -> Bool {
        guard let reading = WordLanguageClassifier.reading(of: keys),
              !settings.current.wordLanguage.englishWords.contains(keys.lowercased()) else { return false }
        guard reading.count <= settings.current.englishSkipLength else { return false }
        // 短くても，日本語として読めない読み(「midi」→ みぢ，「line」→ ぃね)は日本語とみなさない．
        // 1 文字の読み(「chi」→ ち)は，もっともらしさでは見分けられないので日本語のままにする
        return reading.count < DefaultSettings.minimumUnlikeJapaneseReadingLength || !readsUnlikeJapanese(keys)
    }

    /// ローマ字として読めてしまう英単語を読みの中から探し，見つけたら英単語として確定させる(「gitwotukau」→「gitを使う」)．
    /// 変換を使うので，打鍵ごとには呼ばず，打鍵が止まったときと変換・確定の前に呼ぶ．
    ///
    /// 打鍵が止まったとき(tentatively)に英単語にした語は，続きを打ったあとに呼ばれたとき，英単語にする前の読みに続きを足して見分け直す．
    /// 同じ語を英単語と見分ければそのままにし，見分けなければ日本語に戻す(「metyaku」で止まり「tya」と続けた「めちゃくちゃ」)．
    /// 見分け直すのは 1 回だけ(続きを打って確かめた語は，それ以上は戻さない)
    func freezeWordReadAsRomaji(in composition: inout Composition, tentatively: Bool = false) -> RomajiWordOutcome {
        guard active == nil, !isSuspended, Self.isAvailable(for: composition) else { return .unchanged }
        var base = composition
        var found: Correction?
        var restored = false
        func word(in composition: Composition) -> Correction? {
            capitalizedWord(in: composition, includingPending: true, atRest: true)
                ?? wordReadAsRomaji(in: composition, onlyUnreadable: false, tentatively: tentatively) ?? wordEndingWithPendingConsonant(in: composition, tentatively: tentatively)
        }
        if let previous = tentative, let typed = typedBeforeTentativeWord(previous, in: composition) {
            tentative = nil
            found = word(in: typed)
            if found?.rawStart == previous.rawStart, found?.keys == previous.keys {
                // 同じ語だった．今の読みのまま，後ろに別の英単語が無いかを探す
                found = word(in: composition)
            } else {
                base = typed
                restored = true
            }
        } else {
            found = word(in: composition)
        }
        guard let found else {
            if restored { composition = base }
            return restored ? .restored : .unchanged
        }
        composition = base
        active = found
        commit(into: &composition)
        tentative = tentatively ? TentativeWord(typed: base, frozen: composition, rawStart: found.rawStart, keys: found.keys) : nil
        return .frozen
    }

    /// 打鍵が止まったときに英単語にした語(word)を英単語にしなかった読みに，そのあとに打ったキーを足したもの．
    /// 英単語にしたあとに打ったのがローマ字だけで，打ち終えていて(打ちかけのローマ字が無い)，
    /// ほかに読みが変わっていない(別の英単語の補正・打ち間違いの訂正・消した文字が無い)ときだけ返す
    private func typedBeforeTentativeWord(_ word: TentativeWord, in composition: Composition) -> Composition? {
        guard let keys = composition.rawKeys, let frozenKeys = word.frozen.rawKeys, keys.count > frozenKeys.count, keys.hasPrefix(frozenKeys),
            composition.isSettled else { return nil }
        let following = keys.dropFirst(frozenKeys.count)
        guard following.allSatisfy({ ($0.isASCII && $0.isLetter && $0.isLowercase) || $0 == "-" }),
            replaying(following, onto: word.frozen).conversionReading == composition.conversionReading else { return nil }
        return replaying(following, onto: word.typed)
    }

    /// 打ったときと同じ順にキーを足す
    private func replaying(_ keys: Substring, onto base: Composition) -> Composition {
        var composition = base
        for key in keys { composition.insertRomaji(key) }
        return composition
    }

    /// 読みの中から，英単語とみなしたほうが文としてもっともらしい語を探す(「gitwotukau」の git，「kyouhagoogle」の google)
    /// - Parameter onlyUnreadable: ローマ字として読めない並び(「react」の「c」)を含む部分だけを調べる．
    ///   打鍵ごとに調べるときに使い，変換を求める回数を抑える
    private func wordReadAsRomaji(in composition: Composition, onlyUnreadable: Bool, tentatively: Bool = false) -> Correction? {
        let wholeKeys = composition.rawKeys.map { $0.dropFirst(composition.lastRegionStart.rawCount) }
        // 利用者が「いつも英語」にした語は，候補に並べる差(englishWordCandidateMargin)までなら英単語にする
        let always = onlyUnreadable ? [] : settings.current.wordLanguage.englishWords
        let minimum = always.isEmpty ? DefaultSettings.englishWordMargin : -DefaultSettings.englishWordCandidateMargin
        let compared = comparedWords(in: composition, onlyUnreadable: onlyUnreadable, above: minimum) { [self] word, after in
            // 打っている途中の短い並びは，長い英単語の一部かもしれない(journalctl の urn)
            if onlyUnreadable, after.isEmpty, word.count < DefaultSettings.minimumCorrectionLength { return false }
            // 末尾の「n」で手を止めたときは，日本語の途中(「もろなが」の moron)かもしれないので，日本語のまま見せる(wordEndingWithPendingConsonant と同じ)
            if tentatively, after.isEmpty, !composition.pending.isEmpty, WordLanguageClassifier.reading(of: word) != nil { return false }
            // 全体が英語にも日本語にも読める語(「make」)は，前の語と利用者の設定で決める(freezeEnglishWord)
            if let wholeKeys, word == wholeKeys, WordLanguageClassifier.reading(of: word) != nil { return false }
            return !readsAsShortJapanese(word) && !isWrittenInJapanese(word)
        }
        let found = compared.filter { $0.advantage > DefaultSettings.englishWordMargin || always.contains($0.correction.keys) }
        guard var chosen = Self.best(of: found) else { return nil }
        // 英単語にすると，それより前は探せなくなる(Composition.tails は確定させた部分の後ろだけを返す)．
        // 前にも英単語があれば(「filewosaveshita」の file)，前のものから英単語にする．後ろは次に呼ばれたときに見つかる
        while let earlier = Self.best(of: found.filter { $0.correction.rawStart + $0.correction.keys.count <= chosen.correction.rawStart }) { chosen = earlier }
        return chosen.correction
    }

    /// 同じ綴りの日本語の語の書き方(川崎・侍・野手)のほうが，日本語の文で英字(Kawasaki・samurai・note)より多く使われるか．
    ///
    /// 英単語を含む文の点は，英単語のところに普通名詞(データ)を置いて求める．人名や地名は普通名詞より前後につながりにくいので，
    /// 同じ語を漢字で書いた文(私の川崎です)より，英字で書いた文のほうが高くなってしまう．同じ綴りの語どうしは，前後ではなく，
    /// どちらの書き方が多いかで決める．利用者が「いつも英語」にした語は除く．英単語にした文は候補に並べる
    private func isWrittenInJapanese(_ word: String) -> Bool {
        let keys = word.lowercased(), current = settings.current
        // 利用者が決めた語(選び直した語も入る．CorrectionRejectionRecording.recordSpelling)と，ユーザー辞書に登録した読みを先に見る
        if current.wordLanguage.englishWords.contains(keys) { return false }
        if current.wordLanguage.japaneseWords.contains(keys) { return true }
        if let reading = WordLanguageClassifier.reading(of: keys),
           current.userDictionary.contains(where: { ($0.reading == reading || $0.reading == keys) && $0.word.contains(where: WordLanguageJudge.isJapanese) }) { return true }
        return lexicon.isOftenerJapanese(word)
    }

    /// 読みの中の英単語と，英単語を含む文が日本語として読んだ文を上回る差
    private struct ComparedWord {
        var advantage: Double
        var correction: Correction
        /// 英単語の前と後ろの読み(調べた部分の中)
        var before: String
        var after: String
    }

    /// 差がいちばん大きいもの．同じなら先に見つけた方(長い部分)
    private static func best(of words: [ComparedWord]) -> ComparedWord? {
        words.enumerated().max { ($0.element.advantage, -$0.offset) < ($1.element.advantage, -$1.offset) }?.element
    }

    /// 読みの中の英語の辞書の語ごとに，打ったとおりに日本語として読んだ文と，英単語を含む文を，同じ物差し(対数尤度)で比べる(EnglishSentence)．
    /// 英単語のほうがもっともらしい語は，文字のつながりの言語モデルでも確かめる(打鍵ごとに調べるときを除く)．
    /// 英単語の後ろは，無いか，かなになり切る日本語で助詞などで始まるものだけ(TypoCorrectionRule.startsLikeFollowingEnglish)
    /// - Parameters:
    ///   - minimum: 英単語を含む文が，日本語として読んだ文をこれより上回るものだけを返す
    ///   - isIncluded: 語と後ろの読みから，調べるかを決める
    private func comparedWords(in composition: Composition, onlyUnreadable: Bool = false, above minimum: Double,
                               where isIncluded: (_ word: String, _ after: String) -> Bool) -> [ComparedWord] {
        let customization = settings.current.correction
        guard customization.english, settings.current.typoCorrection != .off,
            composition.isSettled, let raw = composition.rawKeys else { return [] }
        let keys = Array(raw)
        let kana = Array(composition.conversionReading)
        let searchStart = composition.englishSearchStart
        var comparison: EnglishSentence?
        var found: [ComparedWord] = []
        // 英単語の後ろの読み．英単語の終わりの位置で決まるので，同じ位置は 1 回だけ組み立てる．英単語の後ろに来ないものは nil
        var followings: [Int: String?] = [:]
        func following(from end: Int) -> String? {
            if let made = followings[end] { return made }
            var composition = Composition()
            for key in keys[end...] { composition.insertRomaji(key) }
            let reading = composition.conversionReading
            let isFollowing = !composition.containsInvalidRomaji && composition.isSettled
                && (reading.isEmpty || TypoCorrectionRule.startsLikeFollowingEnglish(reading))
            let made = isFollowing ? reading : nil
            followings[end] = .some(made)
            return made
        }
        // 英小文字だけの部分(と，読めない並びを含む部分)だけを調べる．長い読みでは区切りが多いので，要らない部分は作らない
        for tail in composition.tails(requiresInvalidRomaji: onlyUnreadable, requiresLowercaseLetters: true) where tail.kanaStart != dismissedKanaStart {
            // 英単語のすぐ後ろ(「python」+「no」)は日本語の助詞が来るところなので，続けて英単語を探さない
            if tail.kanaStart > 0, Composition.isAlphanumeric(kana[tail.kanaStart - 1]) { continue }
            let longest = min(tail.keys.count, DefaultSettings.maximumWordReadAsRomajiLength)
            guard longest >= DefaultSettings.minimumWordReadAsRomajiLength else { continue }
            for length in stride(from: longest, through: DefaultSettings.minimumWordReadAsRomajiLength, by: -1) {
                let word = String(keys[tail.rawStart..<tail.rawStart + length])
                guard let after = following(from: tail.rawStart + length), let spelling = englishWord(word),
                      lexicon.isListed(word) || WordLanguageClassifier.reading(of: word) == nil,
                      !customization.isException(keys: word, reading: ""), isIncluded(word, after) else { continue }
                // 日本語として読んだ文は，英語の辞書の語が見つかるまで変換しない
                let sentence = comparison ?? EnglishSentence(converter: converter, lexicon: lexicon, japanese: String(kana[searchStart...]),
                                                             usesLanguageModel: !onlyUnreadable, loanwords: loanwords)
                comparison = sentence
                let before = String(kana[searchStart..<tail.kanaStart])
                guard let advantage = sentence.advantage(before: before, word: word, after: after, above: minimum) else { continue }
                found.append(ComparedWord(advantage: advantage,
                                          correction: Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: word, word: spelling),
                                          before: before, after: after))
            }
        }
        return found
    }

    /// 日本語として変換する読みの中の語を，英単語にした候補(「home」→ home，「このgameで」)．
    /// 日本語か英語かを決めつけず，日本語を先に見せて，英単語にした文を候補の上位に並べるのに使う
    struct EnglishAlternative: Equatable {
        /// 英単語の前の読み(「この」)．読みの頭が英単語なら空
        var prefix = ""
        /// 英単語(辞書の書き方)
        var word: String
        /// 英単語として打ったキー
        var keys: String
        /// 英単語のあとの読み(「で」「をつかう」)．無ければ空
        var following: String
        /// 候補を並べる位置(0 が第 1 候補)
        var offset: Int

        /// 英単語のところを英単語に置き換えた読み(「timeで」「このgameで」)
        var reading: String { prefix + word + following }
    }

    /// 英単語にした候補．読みの全体が英語の辞書の語(「home」)なら，いつも並べる．
    /// ほかは，英単語を含む文のもっともらしさが日本語の文に近いもの(DefaultSettings.englishWordCandidateMargin まで)のうち，
    /// いちばん近いものを並べる(comparedWords)．差が小さい語(nearEnglishWordMargin まで)は設定「よく使う英単語の位置」に，
    /// ほかの語は設定「そのほかの英単語の位置」に，設定の文字数以上のものだけを並べる．
    /// 英単語を含む読み・打ちかけのある読みでは nil
    func englishAlternative(in composition: Composition) -> EnglishAlternative? {
        guard Self.isAvailable(for: composition) else { return nil }
        guard composition.containsSymbols else { return regionAlternative(in: composition) }
        // 記号のあと(「今日は、timeで」)は，最後の記号より後ろだけを調べ，前の読みはそのまま付ける
        guard let part = composition.extractingLastRegion(), var found = regionAlternative(in: part) else { return nil }
        found.prefix = String(composition.kana.prefix(composition.lastRegionStart.kanaCount)) + found.prefix
        return found
    }

    private func regionAlternative(in composition: Composition) -> EnglishAlternative? {
        guard settings.current.englishWordCandidates, settings.current.correction.english, settings.current.typoCorrection != .off,
              composition.tailFromLastFrozenWord == nil, composition.conversionReadingWithFrozenWordsAsKana == nil,
              composition.frozenReadingEnd == 0, composition.isSettled,
              let keys = composition.rawKeys, keys.allSatisfy({ $0.isASCII && $0.isLetter && $0.isLowercase }) else { return nil }
        let current = settings.current
        let found = composition.conversionReading.count <= DefaultSettings.maximumEnglishAlternativeReadingLength
            ? Self.best(of: comparedWords(in: composition, above: -DefaultSettings.englishWordCandidateMargin) { _, _ in true }) : nil
        let isNear = found.map { $0.advantage > -DefaultSettings.nearEnglishWordMargin } ?? false
        if keys.count >= DefaultSettings.minimumWordReadAsRomajiLength, keys.count <= DefaultSettings.maximumCorrectionLength,
           !current.correction.isException(keys: keys, reading: ""), classifier.isEnglishWord(keys), WordLanguageClassifier.reading(of: keys) != nil {
            return EnglishAlternative(word: lexicon.spelling(of: keys) ?? keys, keys: keys, following: "",
                                      offset: isNear && found?.correction.keys == keys ? current.commonEnglishWordOffset : DefaultSettings.typedEnglishWordOffset)
        }
        // ほかの語を「表示しない」設定(otherEnglishWordOffset が nil)なら，差が小さい語だけを並べる
        guard let found, let offset = isNear ? current.commonEnglishWordOffset : current.otherEnglishWordOffset,
              isNear || found.correction.keys.count >= current.otherEnglishWordMinimumLength else { return nil }
        return EnglishAlternative(prefix: found.before, word: found.correction.word, keys: found.correction.keys, following: found.after, offset: offset)
    }

    /// 英語の辞書にある語(word)をローマ字として読んだ読みが，日本語として読めないか(「file」→ ふぃぇ，「save」→ さヴぇ)．
    /// 読みを変換したもっともらしさ(1 文字あたり)が，日本語の語の下限(DefaultSettings.minimumJapanesePlausibilityPerCharacter)に届かないもの
    private func readsUnlikeJapanese(_ word: String) -> Bool {
        // ローマ字として読めない語(「google」)は日本語ではない
        guard let reading = WordLanguageClassifier.reading(of: word) else { return true }
        // 見分けた結果を覚える classifier は通さない．打鍵の経路では，もっともらしさがまだ届いていないことがある(届いたら求め直す)
        // まだ届いていないもっともらしさ(-∞)では決めない
        let plausibility = converter.plausibility(of: reading)
        return plausibility.isFinite
            && WordLanguageJudge.readsUnlikeJapanese(plausibilityPerCharacter: plausibility / Double(max(reading.count, 1)), readingCount: reading.count)
    }

    /// keys が英語の辞書の語なら，確定させる書き方(英語の語の辞書の書き方か，打ったとおり)．
    /// 小文字で打った固有名詞(「microsoft」)は，先頭を大文字にした形が辞書にあればその形にする．
    /// 固有名詞を調べるのは，ローマ字として読めない並びだけ(「osaka」→ おさか を Osaka にしない)
    private func englishWord(_ keys: String) -> String? {
        if lexicon.isWord(keys) { return lexicon.spelling(of: keys) ?? keys }
        guard keys.count >= DefaultSettings.minimumCorrectionLength, keys.allSatisfy({ $0.isASCII && $0.isLetter && $0.isLowercase }),
              WordLanguageClassifier.reading(of: keys) == nil else { return nil }
        let capitalized = keys.prefix(1).uppercased() + keys.dropFirst()
        return lexicon.isWord(capitalized) ? capitalized : nil
    }

    /// Shift で打った大文字を含む英語の辞書の語(「iPhone」「GitHub」「macOS」「Go」)．大文字は英字のまま読みに入り，
    /// 前後の小文字はローマ字として読まれるので(「いPほね」)，打ったキーの並びで辞書を引いて英単語にする．
    /// 語のあとには，かなになり切る日本語が続いてよい(「iPhone」+「de」)．綴りは直さない．
    ///
    /// 大文字 1 つで周りを英字にはしない(「A と B」「T シャツ」)．英単語にするのは次の 2 つだけ
    /// - 先頭のほかに大文字があり，小文字も含む語で，英語の語の辞書の書き方と打ったとおりに合うもの(「iphone」の書き方が iPhone)
    /// - 先頭だけが大文字の短い辞書の語(DefaultSettings.minimumCapitalizedWordLength 文字から．「Go」)で，
    ///   後ろが英単語に続く語(「を」「で」)で始まるもの．打鍵が止まったときと変換・確定の前(atRest)は，後ろに何も無くてもよい．
    ///   これより長い語(「Python」)は，ほかの英単語と同じ決まりで見つける．3 文字の語は，大文字 + かな(「A は」の Aha)と重なるので広げない
    private func capitalizedWord(in composition: Composition, includingPending: Bool, atRest: Bool) -> Correction? {
        let customization = settings.current.correction
        guard customization.english, settings.current.typoCorrection != .off, includingPending || composition.isSettled,
              let raw = composition.rawKeys else { return nil }
        let keys = Array(raw)
        guard let lastUppercase = keys.lastIndex(where: { $0.isASCII && $0.isUppercase }) else { return nil }
        let kana = Array(composition.kana)
        let rule = TypoCorrectionRule(level: settings.current.typoCorrection)
        // 語の始まり．確定させた英単語の後ろの区切りと，最後に確定させた英単語の始まり(「Type」+「Script」)
        var starts = composition.boundaries
            .filter { $0.rawCount <= lastUppercase && $0.kanaCount >= composition.englishSearchStart && $0.kanaCount <= kana.count }
            .map { (raw: $0.rawCount, kana: $0.kanaCount, frozenEnd: Int?.none) }
        // 確定させた英単語から始まる語は，その英単語より長いものだけ
        if let frozen = composition.tailFromLastFrozenWord, let length = composition.lastFrozenWordLength, frozen.rawStart <= lastUppercase {
            starts.insert((frozen.rawStart, frozen.kanaStart, frozen.rawStart + length), at: 0)
        }
        // 語の後ろは，小文字で打った日本語だけ
        var followingStart = keys.count
        while followingStart > lastUppercase + 1, keys[followingStart - 1].isASCII, keys[followingStart - 1].isLowercase || keys[followingStart - 1] == "-" {
            followingStart -= 1
        }
        guard followingStart == lastUppercase + 1 else { return nil }
        var followings: [Int: String?] = [:]
        // 語の後ろ(end から末尾まで)を日本語として読んだ読み．かなになり切らなければ nil．何も無ければ空
        func following(from end: Int) -> String? {
            if let made = followings[end] { return made }
            var made: String?
            if end == keys.count {
                made = ""
            } else if !settings.current.shiftStartsAlphabet {
                // 大文字のあとを英字のまま入れる設定では，後ろの小文字は日本語として打ったものではない
                var composition = Composition()
                for key in keys[end...] { composition.insertRomaji(key) }
                if !composition.containsInvalidRomaji, composition.isSettled, !composition.kana.isEmpty { made = composition.conversionReading }
            }
            followings[end] = made
            return made
        }
        for start in starts where start.kana != dismissedKanaStart && keys.count - start.raw >= DefaultSettings.minimumCapitalizedWordLength {
            let before = start.kana > 0 ? kana[start.kana - 1] : context.precedingCharacter
            guard keys[start.raw...lastUppercase].allSatisfy({ $0.isASCII && $0.isLetter }),
                  !(before.map(TypoCorrectionRule.continuesIdentifier) ?? false),
                  correctsWord(at: start.kana, in: kana)
            else { continue }
            let longest = min(keys.count, start.raw + DefaultSettings.maximumCorrectionLength)
            if start.raw < lastUppercase {
                // 先頭のほかに大文字がある語．長い方から，辞書の書き方と合うものを探す
                guard longest > lastUppercase else { continue }
                for end in stride(from: longest, to: max(lastUppercase, start.frozenEnd ?? 0), by: -1) {
                    let word = String(keys[start.raw..<end])
                    guard word.count >= DefaultSettings.minimumWordReadAsRomajiLength, word.contains(where: \.isLowercase),
                          word.allSatisfy({ $0.isASCII && $0.isLetter }),
                          lexicon.spelling(of: word.lowercased()) == word, !customization.isException(keys: word, reading: ""),
                          following(from: end) != nil else { continue }
                    // 語の頭の小文字が前の日本語の続きに読めるなら(「あたらしい」+ OS)，日本語のままにする
                    if start.frozenEnd == nil, continuesJapanese(headOf: start, in: composition, keys: keys, kana: kana) { break }
                    return Correction(rawStart: start.raw, kanaStart: start.kana, keys: word, word: word)
                }
            } else if start.frozenEnd == nil {
                // 先頭だけが大文字の短い語(「Go」)．もっと長い英単語の頭(「Memo」の Me)は，その語として見つける
                let end = start.raw + DefaultSettings.minimumCapitalizedWordLength
                let word = String(keys[start.raw..<end])
                // 語の終わりは，かなの区切りに合うところだけ(「T」+「しゃつ」の Ts を語にしない)
                guard end == keys.count || composition.boundaries.contains(where: { $0.rawCount == end }),
                      word.allSatisfy({ $0.isASCII && $0.isLetter }), let reading = following(from: end),
                      reading.isEmpty ? atRest : TypoCorrectionRule.startsLikeFollowingEnglish(KanaWidth.hiragana(from: reading)),
                      lexicon.isWord(word), !customization.isException(keys: word, reading: ""),
                      !(end + 1...max(end + 1, longest)).contains(where: { $0 <= longest && lexicon.isWord(String(keys[start.raw..<$0])) })
                else { continue }
                return Correction(rawStart: start.raw, kanaStart: start.kana, keys: word, word: lexicon.spelling(of: word) ?? word)
            }
        }
        return nil
    }

    /// 大文字の混ざる語の頭の小文字(「iOS」の i)がかなになっていて，前の日本語に付けて読んだ方がもっともらしいか
    /// (「あたらし」+ iOS より「あたらしい」+ OS)．前に日本語が無いとき，頭がかなになり切っていないとき(「まc」+ OS)は false．
    /// 助詞のあとの語(「きょうは」+ iPad)は，頭を付けた読み(きょうはい)がずっともっともらしくないので英単語にする
    private func continuesJapanese(headOf start: (raw: Int, kana: Int, frozenEnd: Int?), in composition: Composition, keys: [Character], kana: [Character]) -> Bool {
        let searchStart = composition.englishSearchStart
        guard start.kana > searchStart,
              let uppercase = keys[start.raw...].firstIndex(where: { $0.isASCII && $0.isUppercase }), uppercase > start.raw,
              let boundary = composition.boundaries.first(where: { $0.rawCount == uppercase + 1 }), boundary.kanaCount - 1 > start.kana,
              boundary.kanaCount - 1 <= kana.count else { return false }
        let head = kana[start.kana..<boundary.kanaCount - 1]
        guard !head.contains(where: { $0.isASCII }) else { return false }
        let before = String(kana[searchStart..<start.kana])
        let apart = converter.plausibility(of: before), joined = converter.plausibility(of: before + String(head))
        return apart.isFinite && joined.isFinite && joined > apart - DefaultSettings.capitalizedWordHeadCost
    }

    /// 確定させた英単語に続けて打った英字まで含めると，長い英単語になるもの(「down」+「load」，「intern」+「et」)．
    /// 英単語は，続きがかなになったところで確定させる(handleFollowingRomaji)ので，長い英単語の頭が先に確定していることがある
    private func extendedFrozenWord(in composition: Composition, includingPending: Bool) -> Correction? {
        guard settings.current.correction.english, settings.current.typoCorrection != .off,
              includingPending || composition.isSettled,
              let tail = composition.tailFromLastFrozenWord, tail.kanaStart != dismissedKanaStart,
              tail.keys.count <= DefaultSettings.maximumCorrectionLength, tail.keys.allSatisfy({ $0.isASCII && $0.isLetter && $0.isLowercase }),
              !settings.current.correction.isException(keys: tail.keys, reading: "") else { return nil }
        if let word = englishWord(tail.keys) {
            return Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: tail.keys, word: word)
        }
        // 長い英単語のあとに日本語が続いているとき(「down」+「loadwo」→ download + を)．後ろは英単語に続く語で始まる，かなになり切る並び
        guard let frozen = composition.lastFrozenWordLength, composition.isSettled else { return nil }
        let keys = Array(tail.keys)
        for length in stride(from: keys.count - 1, to: frozen, by: -1) {
            var following = Composition()
            for key in keys[length...] { following.insertRomaji(key) }
            guard !following.containsInvalidRomaji, following.isSettled,
                  TypoCorrectionRule.startsLikeFollowingEnglish(following.conversionReading),
                  let word = englishWord(String(keys[..<length])) else { continue }
            return Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: String(keys[..<length]), word: word)
        }
        return nil
    }

    /// 読みの末尾が打ちかけの子音で終わる英単語を探す(「window」→ うぃんど + w，「meeting」→ めえちん + g，「test」→ てs + t)．
    /// 子音で終わる英単語は最後のキーが打ちかけのローマ字として残るので，打っているあいだは英単語か日本語の途中かを決められない．
    /// 変換・確定の前に，打ちかけまで含めた並びが英語の辞書の語なら，日本語として読んだ文と比べる(EnglishSentence)．
    /// 打鍵が止まったとき(tentatively)は，もう英単語にした語の続き(「google」+「d」)と，かなに読めない並びだけを調べる
    /// 打ちかけの子音は，日本語でも次のかなの頭になるキーなので，日本語の側はそれを除いて読む(「okayama」の途中の「okay」→ おか)
    private func wordEndingWithPendingConsonant(in composition: Composition, tentatively: Bool) -> Correction? {
        let customization = settings.current.correction
        guard customization.english, settings.current.typoCorrection != .off, !composition.isSettled else { return nil }
        if let extended = extendedFrozenWord(in: composition, includingPending: true) { return extended }
        let kana = Array(composition.kana)
        // 手を止めたときは，日本語の途中(「質問に」の shits)で英単語を見せないよう，打ちかけの前までがかなに読めれば，日本語のまま見せる．
        // 読めない並び(tmux)は日本語の途中ではない．変換・確定では，どちらも英単語にする
        guard !tentatively || kana.dropFirst(composition.englishSearchStart).contains(where: { $0.isASCII && $0.isLetter }) else { return nil }
        if let whole = wholeWordEndingWithPendingConsonant(in: composition) { return whole }
        let searchStart = composition.englishSearchStart
        var comparison: EnglishSentence?
        var best: (advantage: Double, correction: Correction)?
        for tail in composition.tails(maximumKeyCount: DefaultSettings.maximumCorrectionLength, requiresLowercaseLetters: true) {
            guard let correction = wordEndingWithPendingConsonant(tail, in: composition, kana: kana) else { continue }
            let sentence = comparison ?? EnglishSentence(converter: converter, lexicon: lexicon, japanese: String(kana[min(searchStart, kana.count)...]),
                                                         usesLanguageModel: true, loanwords: loanwords)
            comparison = sentence
            guard let advantage = sentence.advantage(before: String(kana[searchStart..<max(searchStart, tail.kanaStart)]), word: tail.keys, after: "",
                                                     above: best?.advantage ?? DefaultSettings.englishWordMargin) else { continue }
            best = (advantage, correction)
        }
        return best?.correction
    }

    /// 探す部分の全体が，打ちかけの子音で終わる英単語(「window」「git」)なら，その英単語．打ちかけの子音を残したまま日本語を確定することは無いので，
    /// 日本語として読んだ文と比べずに英単語にする
    private func wholeWordEndingWithPendingConsonant(in composition: Composition) -> Correction? {
        guard settings.current.correction.english, settings.current.typoCorrection != .off, !composition.isSettled,
              let tail = composition.tails(maximumKeyCount: DefaultSettings.maximumCorrectionLength, requiresLowercaseLetters: true).first(where: \.startsFreeRegion)
        else { return nil }
        return wordEndingWithPendingConsonant(tail, in: composition, kana: Array(composition.kana))
    }

    /// 打ちかけの子音まで含めた部分(tail)が英語の辞書の語で，英単語にしてよいところにあれば，その英単語
    private func wordEndingWithPendingConsonant(_ tail: Composition.Tail, in composition: Composition, kana: [Character]) -> Correction? {
        let before = tail.kanaStart > 0 ? kana[tail.kanaStart - 1] : context.precedingCharacter
        guard tail.kanaStart != dismissedKanaStart, tail.keys.count >= DefaultSettings.minimumWordReadAsRomajiLength,
              !(before.map(TypoCorrectionRule.continuesIdentifier) ?? false), correctsWord(at: tail.kanaStart, in: kana),
              !settings.current.correction.isException(keys: tail.keys, reading: ""), let word = englishWord(tail.keys) else { return nil }
        return Correction(rawStart: tail.rawStart, kanaStart: tail.kanaStart, keys: tail.keys, word: word)
    }

    /// 英単語のあとにローマ字を打った直後に呼ぶ．あとのキーがかなになり切っていれば英単語を確定させる
    func handleFollowingRomaji(in composition: inout Composition) -> FollowingInput {
        // 打ちかけの子音まで含めて延ばした語(「google」+「d」→ googled)は，その子音が日本語の頭だったら(「de」→ で)延ばす前に戻す
        if let base = extendedFrom, let extended = active, extended.rawStart == base.rawStart {
            var following = Composition()
            for key in (composition.rawKeys ?? "").dropFirst(base.rawStart + base.keys.count) { following.insertRomaji(key) }
            // 続く語(「され」)の頭まで打ったところ(「さ」)でも戻す．待つと，延ばした語(reflects)のあとの「あ」として確定してしまう
            if !following.containsInvalidRomaji, following.pending.isEmpty, !following.kana.isEmpty,
               TypoCorrectionRule.startsFollowingEnglish(KanaWidth.hiragana(from: following.conversionReading)) {
                active = base
            }
        }
        extendedFrom = nil
        guard let current = active else { return .reevaluate }
        // 直している語を含む，大文字の混ざる辞書の語になった(「Phon」+「e」で iPhone)．短い方を確定させる前に替える
        if let longer = capitalizedWord(in: composition, includingPending: true, atRest: false), longer.rawStart <= current.rawStart,
           longer.rawStart + longer.keys.count > current.rawStart + current.keys.count {
            active = longer
            return .waiting
        }
        let following = followingReading(in: composition)
        if following.kana.contains(where: { $0.isASCII && $0.isLetter }) {
            // 英字のまま残った．「pythons」のように別の英単語になるかもしれない．
            // 英字を打ち続けているので，最後の打ちかけのローマ字(「jvascript」の t)も英単語に含めて探し直す．
            // 含めずに求め直すと補正が消え，英単語全体(javascript)を直す機会を失う
            if let found = search(in: composition, includingPending: true) {
                active = found
                return .waiting
            }
            return .reevaluate
        }
        if following.pending.isEmpty, !following.kana.isEmpty {
            // 綴りを直した英単語のあとが，英単語に続く語(「が」「を」「です」)で始まらなければ確定させない．
            // 日本語の打ち間違い(tkitou → 適当)かもしれないので，打鍵が止まったときの見直し(yieldsToJapanese)で決める
            if current.isMisspelling {
                // 綴りの誤りとして直したのが，長い英単語の途中だったことがある(「sche」→ ache のあとに「dule」，「clau」→ clay のあとに「de」)．
                // 続きまで含めた並びが英単語になったら，そちらに替える．続きが助詞のように読めても(「de」→ で)先に調べる
                if let exact = search(in: composition, includingPending: false), !exact.isMisspelling, exact.rawStart <= current.rawStart {
                    active = exact
                    return .waiting
                }
                if !TypoCorrectionRule.startsLikeFollowingEnglish(KanaWidth.hiragana(from: following.conversionReading)) { return .waiting }
            }
            commit(into: &composition)
            return .reevaluate
        }
        // 「s」のように英単語の続きかもしれないキーは，英単語として読めるならそちらを優先する
        let extended = current.keys + followingKeys(in: composition)
        if lexicon.isWord(extended), !readsAsShortJapanese(extended) {
            if !current.isMisspelling { extendedFrom = current }
            active = Correction(rawStart: current.rawStart, kanaStart: current.kanaStart, keys: extended, word: lexicon.spelling(of: extended) ?? extended)
        }
        // 続けて打ったキーまで含めると，いま直している部分より前から始まる英単語になることがある．
        // 「jvascri」の「scri」を直したあとに「pt」と打つと，「jvascript」全体を javascript に直せる．
        // 子音で終わる英単語は最後のキーが打ちかけのローマ字として残るので，打ちかけを含めて探す
        if let current = active, let longer = search(in: composition, includingPending: true), longer.rawStart < current.rawStart {
            active = longer
        }
        return .waiting
    }

    /// 直した英単語を読みの中に確定させる．記号や数字を打つ前にも呼ぶ(「python」+「,」→「python、」)
    func commit(into composition: inout Composition) {
        guard let current = active else { return }
        composition.freeze(
            rawStart: current.rawStart,
            kanaStart: current.kanaStart,
            keys: current.keys,
            as: current.word,
            replaying: followingKeys(in: composition),
            evidence: evidence(for: current.keys, as: current.word)
        )
        active = nil
        dismissedKanaStart = nil
    }

    /// 英単語とみなした根拠．OS のスペルチェッカーだけが知る語は，英単語にして見せても，日本語の打ち間違いの見直しでは打ったキーから読み直す
    private func evidence(for keys: String, as word: String) -> Composition.EnglishEvidence {
        keys.contains(where: \.isUppercase) || lexicon.isListed(keys) || lexicon.isListed(word) || settings.current.wordLanguage.englishWords.contains(keys)
            ? .listed : .spellCheckerOnly
    }

    /// 直した英単語ではなく，打ったとおりの英字で確定させる．英単語のあとに識別子の続き(大文字・数字・「_」)を打ったとき(R-06)．
    /// 「pthon」+「N」を「pythonN」にしないため
    func commitAsTyped(into composition: inout Composition) {
        guard var current = active else { return }
        current.word = current.keys
        active = current
        commit(into: &composition)
    }

    /// 補正の直後の Esc で，打ったままに戻す(Q-01)．戻したら true
    func dismiss() -> Bool {
        guard let current = active else { return false }
        dismissedKanaStart = current.kanaStart
        active = nil
        return true
    }

    func reset() {
        active = nil
        extendedFrom = nil
        dismissedKanaStart = nil
        tentative = nil
        examinedRawCount = 0
        isSuspended = false
        loanwords.forget()
        context = Context()
    }

    /// 直した英単語のあとに打ったキーを，日本語として読んだもの
    func followingReading(in composition: Composition) -> Composition {
        var following = Composition()
        for key in followingKeys(in: composition) { following.insertRomaji(key) }
        return following
    }

    private func followingKeys(in composition: Composition) -> String {
        guard let current = active else { return "" }
        return String((composition.rawKeys ?? "").dropFirst(current.rawStart + current.keys.count))
    }
}
