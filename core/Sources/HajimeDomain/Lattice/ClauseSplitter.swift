/// 候補の語の並びから，文節(自立語とそのあとに続く助詞・助動詞)の区切りを決める(ADR 0007)．
///
/// エンジンの「最初の文節」は粗く，「非常な人だ」を 1 つの文節にすることがある．それでは「非情」を選べないので，
/// 語の並びから次の決まりで細かく分ける．
/// - 漢字・カタカナ・英字で始まる語と，ひらがなの名詞(「ところ」「こと」)から，新しい文節を始める
/// - 語の中で，先頭のひらがなのあとに漢字などが続けば，そこで分ける(「な人だ」→「な」「人だ」，「を立てる」→「を」「立てる」)
/// - 助詞で始まり，2 文字以上のひらがなが続く語は，助詞のあとで分ける(「はいい」→「は」「いい」，「とすれば」→「と」「すれば」，「でもし」→「でも」「し」)．
///   「する」「いる」の頭が続く 2 字の語(「をし」「にい」)も同じ
/// - ひらがなで始まるそのほかの語(助詞・助動詞・「する」など)は，前の文節に付ける
/// - 英数字だけの語が続くときは 1 つの文節にまとめる．エンジンは英字を 1 文字ずつの語にするので，
///   そのままでは「python」が p・y・t・h・o・n の 6 つの文節になる
/// - カタカナだけの語が続くときも 1 つの文節にまとめる．辞書に無いカタカナ語は短い語の並びになる(「ウブ」「ン」「ツ」)
/// - 語の頭に来ない字(「ん」「っ」，小さいかな，長音)で始まる語は，前の文節に付ける(「ウブ｜ンツ」と切らない)
/// - 用言のあとの「の」(「話すのを」「難しいのは」の準体助詞)は，辞書では名詞だが，前の文節に付ける(「話す｜のをやめた」と切らない)
/// - 動詞の連用形に続く補助動詞(「降り始める」「読み終わる」)と接尾辞「方」(「笑い方」)は，前の文節に付ける(「降り｜始めた」と切らない)
/// - 助詞やひらがなの副詞のあとの，ひらがなだけの用言(「常識が｜かけている」「嘘を｜ついた」「さっぱり｜わからない」)と，
///   ひらがなの接続詞(「および」)からは，新しい文節を始める．
///   「て」「で」のあとの補助動詞(「見ている」)と，助詞と組になる語(「について」「という」「である」)は前の文節に付けたままにする
/// - 句読点のあとは，どの語からも新しい文節を始める(「、｜という」)
/// - 文の頭と助詞のあとの，ひらがなで始まる用言は，前の文節に付けない．連用形に漢字が続く語(「やり直す」)は語の全体で 1 つの文節にし，
///   副詞などに漢字の語が続く語(「とても美しく」「もう一度」)は，そのあいだでも分ける
/// - ひらがなの名詞と助詞に漢字の語が続く語(「ことを思い出し」「うちの犬」)は，助詞のあとでも分ける
/// - 接頭辞の「お」「ご」は，前の文節に付けず，続く語と同じ文節にする(「世界を｜ご覧ください」「もう｜お体は」)
/// - 敬称(「さん」「さま」)，名詞のあとの 1 字の接尾辞(「向け」「内」「等」「用」)，「ような」「みたいな」，「て」のあとの補助動詞は，前の文節に付ける
/// - 読みを渡されたときは，句がそのまま 1 語になっている語(「私は自分」「今日の午後」)を，語の中の助詞のあとでも分ける(PhraseWordSplitter)
public enum ClauseSplitter {
    /// 助詞・接尾辞・助数詞のまわりの決まりを足した区切りを使うか．評価で足す前と同じ区切りに戻して比べるときだけ false にする
    public nonisolated(unsafe) static var usesExtendedRules = true

    public struct Clause: Sendable, Equatable {
        public var text: String
        public var readingCount: Int

        public init(text: String, readingCount: Int) {
            self.text = text
            self.readingCount = readingCount
        }
    }

    /// 語の並びを文節に分ける．語が無ければ空．
    /// reading に語の並びの読みの全体を渡すと，句がそのまま 1 語になっている語を，語の中の助詞のあとでも分ける
    /// - Parameter modern: false のときは，複合名詞の内側・接尾辞・助詞の並びの追加分の規則を使わない(これらの規則を足す前の区切り．
    ///   一覧に出す言い換えの文は，文節をまとめる前の区切りで作り，言い換えの順位を保つ)
    public static func clauses(of words: [Candidate.Word], reading: String? = nil, modern: Bool = true) -> [Clause] {
        var clauses: [Clause] = []
        for part in parts(of: words, reading: reading, modern: modern) {
            if part.startsClause || clauses.isEmpty {
                clauses.append(part.clause)
            } else {
                clauses[clauses.count - 1].text += part.clause.text
                clauses[clauses.count - 1].readingCount += part.clause.readingCount
            }
        }
        return clauses
    }

    /// 語の並びを，語の中の文節の切れ目(「は良い」→「は」「良い」，「な人だ」→「な」「人だ」)でも分けた並び．
    /// 文節にまとめる前の細かい単位．どの語句を直したかを示すのに使う(CorrectedSpan)
    public static func pieces(of words: [Candidate.Word], reading: String? = nil, modern: Bool = true) -> [Clause] {
        parts(of: words, reading: reading, modern: modern).map(\.clause)
    }

    /// 語を文節の切れ目で分けたものと，それが新しい文節を始めるか
    private static func parts(of words: [Candidate.Word], reading: String?, modern: Bool = true) -> [(clause: Clause, startsClause: Bool)] {
        let words = reading.map { PhraseWordSplitter.split(TypedDigits.restored(words, reading: $0), reading: $0) } ?? words
        var parts: [(clause: Clause, startsClause: Bool)] = []
        func append(_ text: String, _ readingCount: Int, startsClause: Bool) {
            guard !text.isEmpty || readingCount > 0 else { return }
            parts.append((Clause(text: text, readingCount: readingCount), startsClause))
        }
        var previousIsLatin = false, previousIsKatakana = false
        // 前の語の終わりが連用形らしいか(い段・え段のかなで終わる)，そのうち用言(動詞・形容詞など)で始まる語か
        var previousEndsLikeContinuative = false, previousIsContinuativePredicate = false
        // 前の語．接頭辞「お」「ご」を新しい文節にしたあとは，続く語を同じ文節に付ける
        var previous: Candidate.Word?
        var attachesNext = false
        let readings = reading.map { Array(KanaWidth.hiragana(from: $0)) }
        var position = 0
        for (index, word) in words.enumerated() {
            let added = parts.count, start = position
            position += word.readingCount
            // 語の中の切れ目は，切れ目の前のひらがなが読みと 1 文字ずつ対応するとみて決めている．読みを短くして登録した語(「よろ」→
            // よろしくお願いします)では対応せず，読みの長さが 0 以下になったり，合計が語の読みと合わなくなったりするので，その語は切らずに 1 つのまとまりにする
            defer {
                if parts.count > added, !alignsWithReading(parts[added...].map(\.clause), of: word, reading: readings, from: start) {
                    let whole = Clause(text: word.text, readingCount: word.readingCount)
                    parts.replaceSubrange(added..., with: [(clause: whole, startsClause: parts[added].startsClause)])
                }
            }
            let characters = Array(word.text)
            guard let first = characters.first else { continue }
            let isLatin = characters.allSatisfy(Composition.isAlphanumeric)
            let isKatakana = characters.allSatisfy(isKatakanaCharacter)
            let before = previous
            // 次の語が，接頭辞「お」「ご」を付けられる語(ひらがなのほかで始まる)か
            let prefixesNext = words.indices.contains(index + 1)
                && words[index + 1].text.first.map { !isHiragana($0) && !isPunctuation($0) && canStartClause(with: $0) } == true
            defer {
                previous = word
                previousIsLatin = isLatin
                previousIsKatakana = isKatakana
                // 助詞で終わる語(「彼女に」)と副詞の「少し」は連用形ではない
                previousEndsLikeContinuative = characters.count >= 2 && !word.endsWithParticle && !word.isFunctionWord && !word.text.hasSuffix("少し")
                    && characters.last.map(continuativeEndings.contains) == true
                // 助詞のあとに動詞が続く語(「を押し」「が変わり」)の連用形も数える
                previousIsContinuativePredicate = previousEndsLikeContinuative && (word.startsWithPredicate || endsWithVerbStem(word, characters))
            }
            if attachesNext {
                attachesNext = false
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 数の並びと単位は 1 つのまとまり(「3.14」「2026/12/23」「090-1234-5678」「50%」「10インチ」と切らない)
            if usesExtendedRules, modern, let before, !parts.isEmpty,
               continuesNumber(word, after: before, earlier: index >= 2 ? words[index - 2] : nil, following: words.indices.contains(index + 1) ? words[index + 1] : nil) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 数のあとの助数詞(「二｜時半」「数｜回」「何｜本か」と切らない)
            if usesExtendedRules, let before, !parts.isEmpty, let lastOfBefore = before.text.last, isNumeral(String(lastOfBefore)), let counter = characters.first, counterKanji.contains(counter) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 用言のあとの「の」(準体助詞)と，連用形に続く補助動詞・接尾辞「方」は，前の文節に付ける
            // 補助動詞は動詞の連用形のあとだけ．接尾辞「方」は，連用形が名詞として辞書にある語(「笑い」)のあとでも付ける
            if (previousIsContinuativePredicate && continuesCompound(characters)) || (previousEndsLikeContinuative && isMannerSuffix(characters)) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 名詞のあとの「の」は助詞として前の語に付いているので，名詞として辞書にある「の」で始まる語は準体助詞
            if !parts.isEmpty, word.startsWithNoun, let attached = nominalizerLength(characters, after: before) {
                // 「の」と続く助詞までを前の文節に付け，残り(「のをやめ」の「やめ」，「のは難しい」の「難しい」)から新しい文節を始める．
                // 先頭のひらがなは読みと 1 文字ずつ対応する
                append(String(characters.prefix(attached)), attached, startsClause: false)
                append(String(characters.dropFirst(attached)), word.readingCount - attached, startsClause: true)
                continue
            }
            if (isLatin && previousIsLatin) || (isKatakana && previousIsKatakana) || !canStartClause(with: first) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 助詞や副詞で終わる語の終わりの接頭辞「お」「ご」(「お気軽にお」「ぜひご」)は，続く語と同じ文節にする
            if usesExtendedRules, characters.count >= 3, prefixesNext, let last = characters.last, honorificPrefixes.contains(last), prefixTails.contains(characters[characters.count - 2]) {
                append(String(characters.dropLast()), characters.count - 1, startsClause: !word.startsWithParticle)
                append(String(last), word.readingCount - (characters.count - 1), startsClause: true)
                attachesNext = true
                continue
            }
            // 句読点のあとは，どの語からも新しい文節を始める(「、｜という」．句読点に続けて「、という」としない)．
            // 閉じ括弧のあとの助詞(「」と」)は，これまでどおり括弧に付ける
            if let before, before.text.allSatisfy(separators.contains), !characters.allSatisfy(isPunctuation) {
                append(word.text, word.readingCount, startsClause: true)
                attachesNext = characters.count == 1 && honorificPrefixes.contains(first) && prefixesNext
                continue
            }
            // 複合名詞の内側で，1 字の語が絡む境(「ドイツ語｜訳」「北｜警察署」「駅｜前」)は切らない
            if usesExtendedRules, modern, let before, !parts.isEmpty, continuesCompoundNoun(word, characters, after: before) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 敬称，名詞のあとの 1 字の接尾辞，「ような」「みたいな」，「て」のあとの補助動詞は，前の文節に付ける
            if let before, !parts.isEmpty, let attached = attachedLength(word, characters, after: before, modern: modern) {
                if attached == characters.count {
                    append(word.text, word.readingCount, startsClause: false)
                } else {
                    // 敬称と助詞のあとに漢字の語が続く語(「さんの動画」)は，その語から新しい文節を始める．先頭のひらがなは読みと 1 文字ずつ対応する
                    append(String(characters.prefix(attached)), attached, startsClause: false)
                    append(String(characters.dropFirst(attached)), word.readingCount - attached, startsClause: true)
                }
                continue
            }
            // 漢字 1 字の接頭辞(「各｜都道府県」「新｜メインスタンド」と切らない)は，前の文節に付けず，続く語と同じ文節にする
            if usesExtendedRules, characters.count == 1, kanjiPrefixes.contains(first), prefixesNext, !word.startsWithParticle {
                append(word.text, word.readingCount, startsClause: true)
                attachesNext = true
                continue
            }
            // 接頭辞「お」「ご」だけの語は，前の文節に付けず，続く語と同じ文節にする(「もう｜お体は」)
            if characters.count == 1, honorificPrefixes.contains(first), !word.startsWithParticle, prefixesNext {
                append(word.text, word.readingCount, startsClause: true)
                attachesNext = true
                continue
            }
            // 「お茶」「ご飯」の接頭辞は分けず，語全体を新しい文節にする
            let leading = characters.prefix(while: isHiragana).count
            let isPrefixed = leading == 1 && characters.count > 1 && !word.startsWithParticle && honorificPrefixes.contains(first)
            // ひらがなの名詞と助詞に漢字の語が続く語(「ことを思い出し」「うちの犬」)は，助詞のあとでも分ける
            if word.startsWithNoun, leading < characters.count, endsWithKanaNounAndParticle(characters.prefix(leading)) {
                append(String(characters.prefix(leading)), leading, startsClause: true)
                append(String(characters.dropFirst(leading)), word.readingCount - leading, startsClause: true)
                continue
            }
            if !isHiragana(first) || word.startsWithNoun || isPrefixed {
                append(word.text, word.readingCount, startsClause: true)
                continue
            }
            // 文の頭と助詞のあとの，ひらがなで始まる用言は，先頭のひらがなから新しい文節を始める(前の文節に付けない)
            if leading < characters.count, startsPredicateClause(word, characters, after: before) {
                if continuativeEndings.contains(characters[leading - 1]) {
                    // 連用形に漢字が続く語(「やり直す」「やり遂げる」)は，語の全体で 1 つの文節
                    append(word.text, word.readingCount, startsClause: true)
                } else {
                    // 副詞などに漢字の語が続く語(「とても美しく」「もう一度」「した時」)は，そのあいだでも分ける
                    append(String(characters.prefix(leading)), leading, startsClause: true)
                    append(String(characters.dropFirst(leading)), word.readingCount - leading, startsClause: true)
                }
                continue
            }
            // 先頭のひらがなは読みと 1 文字ずつ対応するので，読みの長さもそのまま分けられる
            if leading < characters.count {
                // 助詞のあとの接頭辞「お」「ご」は，後ろの語に付ける(「をお待ちし」→「を」「お待ちし」)
                let prefixed = leading >= 2 && honorificPrefixes.contains(characters[leading - 1])
                    && ((word.startsWithParticle && particlesBeforePrefix.contains(String(characters[..<(leading - 1)])))
                        || (usesExtendedRules && first == "な" && leading == 2))
                // 助詞に複合動詞が続く語(「にやり直す」)は，助詞のあとで分ける
                let compound = word.startsWithParticle && leading >= 3 && singleParticles.contains(first)
                    && continuativeEndings.contains(characters[leading - 1]) && continuesCompound(Array(characters.dropFirst(leading)))
                let cut = prefixed ? leading - 1 : compound ? 1 : leading
                append(String(characters.prefix(cut)), cut, startsClause: false)
                append(String(characters.dropFirst(cut)), word.readingCount - cut, startsClause: true)
            } else if word.startsWithParticle, characters.count >= 2, prefixesNext, let last = characters.last, honorificPrefixes.contains(last),
                particlesBeforePrefix.contains(String(characters.dropLast())) {
                // 助詞と接頭辞「お」「ご」だけの語(「てお」「のご」)は，接頭辞を続く語と同じ文節にする(「取って｜お食べください」)
                append(String(characters.dropLast()), characters.count - 1, startsClause: false)
                append(String(last), word.readingCount - (characters.count - 1), startsClause: true)
                attachesNext = true
            } else if !(parts.count == 1 && before?.startsWithParticle == true), startsPredicateClause(word, characters, after: before) {
                // 助詞のあとの，ひらがなだけの用言(「常識が｜かけている」)．
                // 助詞から始まる並び(区切りを変えて「問題｜がある」としたあとの「がある」)では，助詞だけの文節を作らない
                append(word.text, word.readingCount, startsClause: true)
            } else if word.startsWithParticle, !word.startsWithConjunctiveParticle, !word.isFunctionWord, characters.count == 2,
                lightVerbParticles.contains(first), lightVerbStems.contains(characters[1]) {
                // 助詞に「する」「いる」の頭が続く 2 字の語(「をし」「にい」)も，助詞のあとで分ける(「散髪を｜してもらった」)
                append(String(first), 1, startsClause: false)
                append(String(characters[1]), word.readingCount - 1, startsClause: true)
            } else if usesExtendedRules, word.startsWithConjunctiveParticle, first == "で", characters.count > 2, characters.dropFirst().allSatisfy(isHiragana),
                characters[1] == "る" || auxiliaryVerbStems.contains(where: { characters.dropFirst().starts(with: $0) }) {
                // 接続助詞「で」に補助動詞が続く語(「寝込んでいる」「頼んでください」「詰め込んでしまう」)は分けない
                append(word.text, word.readingCount, startsClause: false)
            } else if usesExtendedRules, word.startsWithParticle, first == "の", characters.count >= 3, characters.allSatisfy(isHiragana),
                characters.dropFirst().starts(with: Array("よう")) || characters.dropFirst().starts(with: Array("みたい")) {
                // 「のよう」「のみたい」(「悪夢のような」「雨のみたいな」)は，前の語に付けたまま分けない
                append(word.text, word.readingCount, startsClause: false)
            } else if word.startsWithParticle, characters.count > 2, let cut = leadingParticleLength(characters, modern: modern) {
                append(String(characters.prefix(cut)), cut, startsClause: false)
                append(String(characters.dropFirst(cut)), word.readingCount - cut, startsClause: true)
            } else {
                append(word.text, word.readingCount, startsClause: false)
            }
        }
        return parts
    }

    /// 語(word)を切った部分(clauses)の読みの長さが，どれも 1 以上で合計が語の読みと同じになり，最後の部分より前のひらがなが，読み(reading の start から)と同じ字か
    private static func alignsWithReading(_ clauses: [Clause], of word: Candidate.Word, reading: [Character]?, from start: Int) -> Bool {
        guard clauses.reduce(0, { $0 + $1.readingCount }) == word.readingCount else { return false }
        guard clauses.count > 1 else { return true }
        guard clauses.allSatisfy({ $0.readingCount > 0 }) else { return false }
        guard let reading else { return true }
        var position = start
        for clause in clauses.dropLast() {
            let end = position + clause.readingCount
            guard end <= reading.count, Array(clause.text) == Array(reading[position..<end]) else { return false }
            position = end
        }
        return true
    }

    /// この字で文節を始められるか．「ん」「っ」，小さいかな，長音は語の頭に来ないので，その前では区切らない
    public static func canStartClause(with character: Character) -> Bool {
        !nonInitialCharacters.contains(character)
    }

    /// 語の頭に来ない字(ひらがな・カタカナ・半角カタカナ)
    private static let nonInitialCharacters: Set<Character> = Set("んっぁぃぅぇぉゃゅょゎゕゖンッァィゥェォャュョヮヵヶーﾝｯｧｨｩｪｫｬｭｮｰ")

    private static func isKatakanaCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) || $0 == "ー" }
    }

    /// 準体助詞の「の」で始まる語で，前の文節に付ける長さ(字)．「の」のあとの助詞 1 字まで(「のを」「のは」)．
    /// 「のだ」「のでしょうか」のように付属語だけが続く語は，語の全体．「のり」「のど」のような名詞は nil
    private static func nominalizerLength(_ characters: [Character], after previous: Candidate.Word?) -> Int? {
        guard characters.first == "の" else { return nil }
        guard characters.count > 1 else { return 1 }
        if nominalizerParticles.contains(characters[1]) { return 2 }
        // 「のと同じ」「のかと思い」: 「の」に続く「と」「か」も付ける
        if usesExtendedRules {
            if characters[1] == "と", characters.count == 2 || characters[2] != "き" { return 2 }
            if characters[1] == "か", characters.count > 2, characters[2] == "と" { return 3 }
            if characters[1] == "か" { return 2 }
        }
        // 「のだ」「ので」「のか」「のです」「のでしょうか」: 断定や疑問の付属語が続く
        if nominalizerCopulas.contains(characters[1]), characters.allSatisfy(isHiragana) { return characters.count }
        // 用言(連体形)のあとで，助詞でない語が続くとき(「出かけるのやめときなよ」「セットするの忘れた」)は，「の」だけ前に付ける
        if usesExtendedRules, characters.count > 2, let previous, !previous.endsWithParticle, let last = previous.text.last, nominalizerHosts.contains(last) { return 1 }
        return nil
    }

    /// 準体助詞「の」の前に来る用言(連体形)の終わりの字
    private static let nominalizerHosts: Set<Character> = Set("るいたうくすつぬむぶぐ")
    /// 「の」のあとに続く助詞
    private static let nominalizerParticles: Set<Character> = ["は", "が", "を", "に", "も"]
    /// 「の」のあとに続く断定・疑問の付属語の頭
    private static let nominalizerCopulas: Set<Character> = ["だ", "で", "か", "さ", "よ", "ね"]

    /// 動詞の連用形の終わりに来るかな(い段とえ段．「降り」「読み」「食べ」「見せ」)
    private static let continuativeEndings: Set<Character> = Set("いきぎしちにびみりえけげせてねべめれ")

    /// 連用形に続いて 1 つの語を作る補助動詞・接尾辞で始まる語か(「始めた」「終わって」「続ける」「方が」)
    private static func continuesCompound(_ characters: [Character]) -> Bool {
        compoundContinuations.contains { stem in characters.starts(with: stem) }
    }

    /// 連用形に続く補助動詞の語幹と，接尾辞「方」
    private static let compoundContinuations: [[Character]] = [
        "始め", "始ま", "終わ", "終え", "続け", "続い", "出し", "出す", "直し", "直す", "過ぎ", "切れ", "切っ", "切る", "合っ", "合う", "合わ", "込ん", "込む", "込み",
        "間違え", "間違っ", "忘れ", "損ね", "慣れ", "飽き", "遅れ", "兼ね", "尽く", "上げ", "上が", "抜く", "抜い", "抜け", "抜き", "通し", "通す", "返し", "返す",
        "返っ", "回っ", "回る", "回り", "回し", "回す", "掛け", "掛か", "付け", "付い", "取っ", "取る", "取り", "取ら", "取れ", "入れ", "入っ", "替え", "換え",
        "残し", "残す", "残っ", "得る", "得な", "得ま", "易い", "易く", "難い", "難く", "辛い", "辛く", "歩く", "歩い", "立て", "比べ", "逃し", "逃す", "捨て",
    ].map(Array.init)

    /// 語の頭の助詞の長さ(字)．「はいい」は「は」「いい」，「でもし」は「でも」「し」．
    /// 2 字の助詞とみるのは，あとに「する」「ある」「ない」「なる」「いる」「こと」の頭が続くときだけ(「にもらう」は「に」「もらう」)
    private static func leadingParticleLength(_ characters: [Character], modern: Bool = true) -> Int? {
        if characters.count > 2, compoundParticles.contains(String(characters.prefix(2))), wordStartsAfterCompoundParticle.contains(characters[2]) { return 2 }
        if usesExtendedRules, modern, characters.count > 2, let first = characters.first, caseParticles.contains(first) {
            // 格助詞に係助詞・副助詞が続く並び(「にまで」「にのみ」「でもできる」「にはその」「にもかかわらず」)は，1 つの助詞として前に付ける．
            // 「もらう」「もの」のように「も」で始まる語は別の語
            if let length = followingParticles.first(where: { characters.dropFirst().starts(with: $0) })?.count {
                if length == 1, characters.count > 2, characters[1] == "も", notAfterMo.contains(characters[2]) { return 1 }
                return 1 + length
            }
        }
        return characters.first.map(singleParticles.contains) == true ? 1 : nil
    }

    /// 格助詞
    private static let caseParticles: Set<Character> = ["に", "で", "と", "へ"]
    /// 格助詞に続く係助詞・副助詞(長いものを先に)
    private static let followingParticles: [[Character]] = ["まで", "のみ", "だけ", "しか", "ばかり", "は", "も"].map(Array.init)
    /// 「も」のあとに続くと，「も」が助詞でなく語の頭になる字(「もらう」「もたれる」「もち」「もつ」「もと」「もの」「もどる」「もめる」)
    private static let notAfterMo: Set<Character> = Set("らたちっつとのどめ")

    /// 2 字の助詞
    private static let compoundParticles: Set<String> = ["には", "では", "とは", "にも", "でも", "へは", "へも", "とも", "との", "での", "への"]
    /// 2 字の助詞のあとに続く語(「する」「ある」「ない」「なる」「いる」「いい」「こと」)の頭の字
    private static let wordStartsAfterCompoundParticle: Set<Character> = ["し", "す", "せ", "さ", "な", "あ", "い", "こ"]

    /// 助詞で始まる語が，動詞の連用形で終わるか(「を押し」「が変わり」．漢字のあとに送り仮名が 1〜2 字)
    private static func endsWithVerbStem(_ word: Candidate.Word, _ characters: [Character]) -> Bool {
        guard word.startsWithParticle else { return false }
        let tail = characters.drop(while: isHiragana)
        let ending = tail.reversed().prefix(while: isHiragana).count
        return !tail.isEmpty && (1...2).contains(ending) && ending < tail.count && tail.dropLast(ending).allSatisfy { !isHiragana($0) && !isKatakanaCharacter($0) }
    }

    /// 前の文節に付ける語なら，付ける長さ(字)．語の全体を付けるときは語の長さ．付けなければ nil．
    /// - 敬称(「田中｜さんは」と切らない)．助詞のあとでは別の語(「に｜さんま」)．あとに漢字の語が続けば(「さんの動画」)，助詞までを付ける
    /// - 名詞のあとの 1 字の接尾辞(「利用者｜向けの」「市｜内の」「配備｜等」と切らない)
    /// - 「ような」「ように」「ようだ」と，助詞のあとでない「みたいな」(「山の｜ように」「夏の空｜みたいな」と切らない)
    /// - 「て」「で」のあとの補助動詞(「頼んで｜しまう」「見学させて｜頂きました」と切らない)
    private static func attachedLength(_ word: Candidate.Word, _ characters: [Character], after previous: Candidate.Word, modern: Bool = true) -> Int? {
        let text = word.text
        // 敬称と接尾辞は名詞のあとだけ．「ちゃんと」は副詞
        let followsText = previous.text.last.map { ($0 == "ー" && usesExtendedRules ? !previous.text.allSatisfy(isHiragana) : !isHiragana($0)) && !isPunctuation($0) } == true
        if followsText || previous.startsWithNoun, !previous.endsWithParticle, let suffix = nameSuffixes.first(where: text.hasPrefix), text != "ちゃんと" {
            let leading = characters.prefix(while: isHiragana).count
            let rest = String(characters[suffix.count..<max(leading, suffix.count)])
            if leading >= suffix.count, rest.isEmpty || particlesAfterNoun.contains(rest) { return leading }
        }
        if followsText || (usesExtendedRules && modern && previous.startsWithNoun && previous.text.last == "ん" && !previous.text.allSatisfy(isHiragana)), !previous.endsWithParticle, !(usesExtendedRules && timeNouns.contains(previous.text)), let suffix = (usesExtendedRules ? (modern ? extendedNounSuffixes : baselineNounSuffixes) : nounSuffixes).first(where: text.hasPrefix) {
            let rest = String(text.dropFirst(suffix.count))
            // 「用が」「用は」は名詞の「用」(「今日｜用がある」)
            if rest.isEmpty || (suffixTails.contains(rest) && !(suffix == "用" && subjectParticles.contains(rest))) { return characters.count }
        }
        if usesExtendedRules, text.hasPrefix("よう"), characters.count > 3, auxiliaryEndings.contains(characters[2]), !characters.allSatisfy(isHiragana) { return 3 }
        // 形容詞の語幹・名詞のあとの「さ」(「嬉し｜さが」「上手｜さに」)
        if usesExtendedRules, text.hasPrefix("さ"), !previous.endsWithParticle, let last = previous.text.last, last == "し" || (usesExtendedRules && modern && last == "す") || !isHiragana(last),
           ["", "に", "が", "は", "を", "と", "も", "の", "で"].contains(String(text.dropFirst())) { return characters.count }
        if characters.allSatisfy(isHiragana) {
            if text == "よう" || (text.hasPrefix("よう") && characters.count >= 3 && auxiliaryEndings.contains(characters[2])) { return characters.count }
            if text.hasPrefix("みたい"), !previous.endsWithParticle { return characters.count }
            // 名詞としても辞書にある補助動詞(「しまう」「いただける」「いた」)
            if endsWithConjunction(previous), word.startsWithPredicate, auxiliaryVerbStems.contains(where: { characters.starts(with: $0) }) { return characters.count }
            // 「ている」の縮約(「遊んでるよ」「住んでるんだ」)
            if usesExtendedRules, endsWithConjunction(previous), characters.first == "る", !word.startsWithParticle { return characters.count }
            // 助詞と組になる語(「について」「として」「という」)は，名詞としても辞書にあっても前に付ける
            if word.startsWithPredicate, isParticleCompanion(characters, after: previous) { return characters.count }
        }
        return endsWithConjunction(previous) && benefactiveStems.contains { characters.starts(with: $0) } ? characters.count : nil
    }

    /// 複合名詞の内側の境で，前の語に付ける語か．前の語は助詞で終わらず漢字で終わり，この語は漢字の名詞(あとに続くのは助詞や断定の語だけ)で，
    /// - 前の語が接尾辞らしい字で終わる(「ドイツ語｜訳」「熊本県｜商工会」)
    /// - 前の語が漢字 1 字(「北｜警察署」「母｜譲り」)
    /// - この語の漢字が 1 字(「駅｜前」「二日｜前に」「保有｜国です」)
    /// のどれかのとき
    private static func continuesCompoundNoun(_ word: Candidate.Word, _ characters: [Character], after previous: Candidate.Word) -> Bool {
        guard word.startsWithNoun, !word.startsWithParticle, !word.isFunctionWord, !previous.endsWithParticle,
              let last = previous.text.last, isIdeograph(last), let first = characters.first, isIdeograph(first) else { return false }
        let core = characters.prefix(while: isIdeograph).count
        let rest = String(characters.dropFirst(core))
        guard rest.isEmpty || suffixTails.contains(rest) || copulaTails.contains(rest) else { return false }
        // 1 字の語は，助詞が付かないとき(「駅｜前」「保有｜国です」)だけ接尾辞とみる(「今日｜家に」は別の語)
        let standsAlone = rest.isEmpty || copulaTails.contains(rest)
        if core == 1, standsAlone, !timeNouns.contains(previous.text) { return true }
        if previous.text.count == 1 { return previous.isCommonNoun }
        return previous.text.count >= 3 && compoundTailKanji.contains(last)
    }

    private static func isIdeograph(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { $0.properties.isIdeographic } ?? false
    }

    /// 複合名詞の終わりに来る接尾辞らしい字(「ドイツ語」「熊本県」「商工会」)
    private static let compoundTailKanji: Set<Character> = Set(extendedNounSuffixes.filter { $0.count == 1 }.compactMap(\.first)).subtracting(["的"]).union("役物料費国病")
    /// 名詞に続く断定・疑問の語(「国ですか」)
    private static let copulaTails: Set<String> = ["ですか", "ですが", "でしょう", "でしたか", "だった", "だろう"]

    /// 文の頭か助詞のあとの，ひらがなで始まる用言か．接続助詞のあとの補助の語と，助詞と組になる語は除く
    private static func startsPredicateClause(_ word: Candidate.Word, _ characters: [Character], after previous: Candidate.Word?) -> Bool {
        guard word.startsWithPredicate, !word.startsWithParticle, !word.isFunctionWord, !word.startsWithConjunctiveParticle else { return false }
        guard let previous else { return true }
        // 接続詞(「および」「または」)は，名詞のすぐあとでも新しい文節を始める
        if kanaConjunctions.contains(word.text) { return true }
        // ひらがなの副詞のあと(「さっぱり｜わからない」「とても｜できる」)．「する」が続くとき(「はっきりする」)は付けたままにする
        if !suruStarts.contains(characters[0]), kanaAdverbs.contains(where: previous.text.hasSuffix) || shortKanaAdverbs.contains(previous.text) { return true }
        // 接続助詞のあと(「見てもいい」「見ている」)は補助の語のことが多いので，前の文節に付けたままにする
        guard previous.endsWithParticle, !previous.startsWithConjunctiveParticle, !endsWithConjunction(previous) else { return false }
        return !isParticleCompanion(characters, after: previous)
    }

    /// 前の語の終わりの助詞と組になって，1 つの付属語のように働く語か(「に」のあとの「ついて」，「と」のあとの「して」，「で」のあとの「ある」)
    private static func isParticleCompanion(_ characters: [Character], after previous: Candidate.Word) -> Bool {
        guard previous.endsWithParticle, let particle = previous.text.last else { return false }
        // 「学生ではない」は「学生でない」と同じ
        let key: Character = previous.text.hasSuffix("では") ? "で" : particle
        return (particleCompanions[key] ?? []).contains { characters.starts(with: $0) }
    }

    /// ひらがなの名詞に助詞が付いた並びか(「ことを」「うちの」「これは」)
    private static func endsWithKanaNounAndParticle(_ characters: ArraySlice<Character>) -> Bool {
        let text = String(characters)
        return kanaNouns.contains { noun in text.hasPrefix(noun) && particlesAfterNoun.contains(String(text.dropFirst(noun.count))) }
    }

    /// 接続助詞の「て」「で」で終わる語か(「見て」「読んで」「てくれて」「に乗って」)．名詞のあとの「で」(「バスで」)は含まない．
    /// 「で」は，接続助詞で始まる語か，用言で始まる語か，音便のあと(「読んで」「泳いで」)だけ
    private static func endsWithConjunction(_ word: Candidate.Word) -> Bool {
        let characters = Array(word.text)
        guard let last = characters.last else { return false }
        if last == "て" { return true }
        guard last == "で" else { return false }
        return word.startsWithConjunctiveParticle || word.startsWithPredicate
            || (characters.count >= 2 && euphonicEndings.contains(characters[characters.count - 2]))
    }

    /// 「で」の前に来る音便の字(「読んで」「泳いで」)
    private static let euphonicEndings: Set<Character> = ["ん", "い"]

    private static func isPunctuation(_ character: Character) -> Bool {
        punctuation.contains(character)
    }

    /// ひらがなで書く接続詞
    private static let kanaConjunctions: Set<String> = ["および", "または", "ならびに", "あるいは", "もしくは", "そして", "しかし", "それとも", "ただし", "つまり", "すなわち",
                                                        "しかも", "ところが", "けれども"]
    /// ひらがなで書く副詞と連体詞(3 字以上．前の語がこれで終わっていれば，続く用言から新しい文節を始める)
    private static let kanaAdverbs = ["さっぱり", "たくさん", "こんな", "そんな", "あんな", "どんな", "ばったり", "いつも", "とても", "もっと", "ずっと", "やっと", "きっと",
                                      "ちょっと", "あまり", "かなり", "ほとんど", "ぜんぜん", "なかなか", "やはり", "やっぱり", "たぶん", "すでに", "そろそろ", "だんだん",
                                      "どんどん", "ますます", "すっかり", "うっかり", "ちゃんと", "きちんと", "なんとなく", "まったく", "けっこう", "ずいぶん"]
    /// 「する」の活用した形の頭の字
    private static let suruStarts: Set<Character> = ["し", "す", "せ", "さ"]
    /// 2 字の副詞(前の語がこれだけのとき)
    private static let shortKanaAdverbs: Set<String> = ["もう", "まだ", "すぐ", "よく", "なぜ", "いつ", "ぜひ", "まず", "ふと", "ほぼ"]
    /// 文や句を区切る記号(括弧は含まない)
    private static let separators: Set<Character> = ["、", "。", "，", "．", "！", "？", "!", "?", "…"]
    /// 文や句の切れ目の記号
    private static let punctuation: Set<Character> = ["、", "。", "，", "．", "！", "？", "!", "?", "「", "」", "『", "』", "（", "）", "(", ")", "…", "・"]
    /// 接尾辞(1 字)の追加分(「優勝者」「仙骨部」「具志川市」の「者」「部」「市」)
    private static let extendedNounSuffixes: [String] = nounSuffixes + [
        "ごと", "おき", "寄り", "持ち", "ら", "病", "国", "網", "馬", "心", "者", "部", "路", "器", "場", "令", "流", "屋", "人", "後", "様", "員", "家", "所", "館", "院", "局", "会", "長", "氏", "戦", "線", "点", "地", "区", "市", "県", "郡", "順", "賞", "艦", "法", "駅", "隊", "軍", "族", "症", "券", "状", "表", "案", "団", "組", "社", "庁", "省", "港", "島", "橋", "寺", "城", "業", "学", "論", "力", "度", "期", "品", "室", "店", "車", "船", "機"]
    /// 追加分のうち，まとめる前の区切り(modern: false)では使わないもの
    private static let laterSuffixes: Set<String> = ["ごと", "おき", "寄り", "持ち", "ら", "病", "国", "網", "馬", "心"]
    private static let baselineNounSuffixes: [String] = extendedNounSuffixes.filter { !laterSuffixes.contains($0) }
    /// 助詞なしで名詞が続きやすい時の語(「今日｜家に」の「家」は接尾辞ではない)
    private static let timeNouns: Set<String> = ["今日", "明日", "昨日", "今", "毎日", "毎朝", "毎晩", "今朝", "今夜", "今晩", "先日", "最近", "普段", "いつも", "一昨日", "明後日"]
    /// 名前のあとに付く敬称と複数の接尾辞
    private static let nameSuffixes = ["さん", "さま", "ちゃん", "くん", "たち"]
    /// 名詞のあとに付く接尾辞(「利用者向け」「市内」「配備等」「農耕用」「文治派」「受話器型」)
    private static let nounSuffixes = ["向け", "等", "内", "用", "派", "型", "質", "中", "的", "性", "化", "別", "式", "製", "産", "系", "級", "版", "感", "率", "費", "料", "側",
                                       "達", "毎", "上", "下"]

    /// 接尾辞のあとに続く助詞と断定の語
    private static let suffixTails: Set<String> = particlesAfterNoun.union(["だ", "です", "だが", "だった", "でした", "な", "として", "としての", "など"])
    /// 「用」が名詞のときに続く助詞(「用がある」「用は無い」)
    private static let subjectParticles: Set<String> = ["が", "は", "も", "を"]
    /// 「て」「で」のあとに続く補助動詞の頭(「しまう」「いる」「いただく」「くれる」「もらう」「おく」「みる」「ほしい」「いく」「くる」「ある」「やる」)
    private static let auxiliaryVerbStems: [[Character]] = [
        "しま", "いる", "いた", "いて", "いな", "いま", "いら", "いただ", "くださ", "くれ", "もら", "あげ", "おく", "おい", "おき", "おか", "おり", "みる", "みた", "みて", "みま",
        "ほし", "いく", "いっ", "いき", "いか", "いけ", "くる", "きた", "きて", "きま", "こな", "ある", "あっ", "あり", "やる", "やっ", "やり",
    ].map(Array.init)
    /// 「よう」のあとに続く字(「ような」「ように」「ようだ」「ようで」)
    private static let auxiliaryEndings: Set<Character> = ["な", "に", "だ", "で"]
    /// 「て」「で」のあとに続いて 1 つの述語を作る語の頭(「頂く」「戴く」「下さる」「貰う」「欲しい」)
    private static let benefactiveStems: [[Character]] = ["頂", "戴", "下さ", "貰", "欲し"].map(Array.init)
    /// 助詞と組になって 1 つの付属語のように働く語の頭(「について」「によって」「にとって」「において」「をもって」「という」「として」「である」)．
    /// 助詞のあとでも新しい文節を始めない
    private static let particleCompanions: [Character: [[Character]]] = [
        "に": ["つい", "つき", "よっ", "より", "よる", "よれ", "とっ", "おい", "おけ", "かけ", "わたっ", "わたり", "わたる", "あたっ", "あたり", "かんし", "たいし", "したが",
               "つれ", "かぎ", "すぎ", "ちがい"].map(Array.init),
        "を": ["もっ", "めぐ", "つうじ", "はじめ"].map(Array.init),
        "と": ["いう", "いっ", "いえ", "いわ", "いい", "し", "とも"].map(Array.init),
        "て": ["いう", "いっ", "いえ", "いわ"].map(Array.init),
        "で": ["ある", "あっ", "あり", "あれ", "あろ", "ない", "なかっ", "なく", "なけれ"].map(Array.init),
    ]
    /// ひらがなで書く名詞と代名詞のうち，語の頭によく出るもの
    private static let kanaNouns = ["こと", "もの", "ところ", "とき", "ため", "うち", "ほう", "これ", "それ", "あれ", "どれ", "ここ", "そこ", "あそこ", "どこ", "だれ", "なに",
                                    "みんな", "わたし", "あなた", "ぼく"]
    /// 名詞のあとに付く助詞
    private static let particlesAfterNoun: Set<String> = [
        "は", "が", "を", "に", "で", "と", "へ", "も", "や", "の", "から", "まで", "より", "には", "では", "とは", "にも", "でも", "への", "との", "での",
    ]
    /// 接頭辞「お」「ご」の前に来る助詞(「をお待ち」「からのお知らせ」「取ってお食べ」)
    private static let particlesBeforePrefix: Set<String> = [
        "は", "が", "を", "に", "で", "と", "へ", "も", "や", "の", "て", "から", "まで", "より", "には", "では", "とは", "にも", "でも", "へは", "への", "との", "での",
        "からの", "までの", "とも",
    ]
    /// 数の途中か，数に付く単位・通貨の記号か．「.」「/」「-」などは文を区切る記号でもあるので，前後の語が英数字のときだけ数の中の記号とみる
    /// - Parameters:
    ///   - earlier: previous の前の語
    ///   - following: word の次の語
    private static func continuesNumber(_ word: Candidate.Word, after previous: Candidate.Word, earlier: Candidate.Word?, following: Candidate.Word?) -> Bool {
        guard let first = word.text.first, let last = previous.text.last else { return false }
        // 記号だけの語なら，続く語の頭とつながるかを見る(「3」「.」「14」)．記号に続きがある語(「-1」)は，その字を見る
        if isAlphanumeric(last), numberJoiners.contains(first) {
            guard let next = word.text.dropFirst().first ?? following?.text.first else { return false }
            return joinsNumber(last, first, next)
        }
        // 前の語が数の中の記号(「.」)なら，続く英数字も同じまとまり
        if numberJoiners.contains(last), previous.text.count == 1, let start = earlier?.text.last { return joinsNumber(start, last, first) }
        if currencySigns.contains(last), isDigit(first) { return true }
        // 「#」は，続く語に付いてタグや色の値になる(「#ff8800」「＃今日の」)
        if previous.text == "#" || previous.text == "＃" { return !word.startsWithParticle }
        // 空白は名詞として扱われるが，助数詞ではない(「1 つの」)
        guard isDigit(last), !first.isWhitespace else { return false }
        // 数だけの語に続く名詞は，助数詞か単位
        return unitSigns.contains(first)
            || (previous.text.allSatisfy(isDigit) && word.startsWithNoun && !word.startsWithParticle && !word.isFunctionWord)
    }

    /// 記号 joiner が，前後の字(before と after)を 1 つの数か識別子につなぐか．「_」は英数字どうし，ほかはどちらかが数字のとき
    private static func joinsNumber(_ before: Character, _ joiner: Character, _ after: Character) -> Bool {
        guard isAlphanumeric(before), isAlphanumeric(after) else { return false }
        return joiner == "_" || joiner == "＿" || isDigit(before) || isDigit(after)
    }

    private static func isAlphanumeric(_ character: Character) -> Bool { Composition.isAlphanumeric(character) }
    private static func isDigit(_ character: Character) -> Bool { isAlphanumeric(character) && character.isNumber }

    /// 数の中に入る記号(小数点・桁区切り・日付・時刻・番号・式)と，識別子の「_」
    private static let numberJoiners: Set<Character> = Set(".,/:-+*_．，／：－＋＊＿")
    private static let currencySigns: Set<Character> = Set("$¥€£＄￥")
    private static let unitSigns: Set<Character> = Set("%‰℃°％")

    /// 数だけの語か(「二」「数」「何」「十」「3」)
    private static func isNumeral(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { numeralCharacters.contains($0) || ($0.isASCII && $0.isNumber) || ($0.isNumber && $0.unicodeScalars.allSatisfy { (0xFF10...0xFF19).contains($0.value) }) }
    }

    private static let numeralCharacters: Set<Character> = Set("〇一二三四五六七八九十百千万億数何幾")
    /// 数のあとに付く助数詞の頭(「二時半」「数回」「何本か」)
    private static let counterKanji: Set<Character> = Set("時年回本度人日月個円台枚分秒歳才階冊匹頭杯件位番号倍週軒社点割秒回目")
    /// 漢字 1 字の接頭辞(続く語と 1 つの文節にする)
    private static let kanjiPrefixes: Set<Character> = Set("各新両全最旧元大次本同総諸準現故")
    /// 接頭辞「お」「ご」の前に来る字(助詞・「な」・副詞の終わり)
    private static let prefixTails: Set<Character> = Set("はがをにでとへもやのてなひ")
    /// 接尾辞「方」だけか，あとにひらがなが続く語か(「方」「方が」)．「方法」「方向」は別の語
    private static func isMannerSuffix(_ characters: [Character]) -> Bool {
        characters.first == mannerSuffix && characters.dropFirst().allSatisfy(isHiragana)
    }

    /// 連用形に付いてやり方を表す接尾辞(「笑い方」「使い方」)
    private static let mannerSuffix: Character = "方"

    /// 語の頭に付く接頭辞．「お茶」「ご飯」は 1 つの語として扱う
    private static let honorificPrefixes: Set<Character> = ["お", "ご"]

    /// あとに「する」「いる」の頭が続く助詞と，その頭の字(「をし」「もせ」「にさ」「にい」)
    private static let lightVerbParticles: Set<Character> = ["を", "は", "が", "も", "に"]
    private static let lightVerbStems: Set<Character> = ["し", "せ", "さ", "い"]

    /// 1 文字の助詞．語の先頭にあれば，そのあとで文節を分けてよい
    private static let singleParticles: Set<Character> = ["は", "が", "を", "に", "の", "へ", "と", "で", "も", "や"]

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) || $0 == "ー" }
    }
}
