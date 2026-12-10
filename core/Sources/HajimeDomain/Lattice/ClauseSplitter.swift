/// 候補の語の並びから，文節(自立語とそのあとに続く助詞・助動詞)の区切りを決める(ADR 0007)．
///
/// エンジンの「最初の文節」は粗く，「非常な人だ」を 1 つの文節にすることがある．それでは「非情」を選べないので，
/// 語の並びから次の決まりで細かく分ける．
/// - 漢字・カタカナ・英字で始まる語と，ひらがなの名詞(「ところ」「こと」)から，新しい文節を始める
/// - 語の中で，先頭のひらがなのあとに漢字などが続けば，そこで分ける(「な人だ」→「な」「人だ」，「を立てる」→「を」「立てる」)
/// - 1 文字の助詞で始まり，2 文字以上のひらがなが続く語は，助詞のあとで分ける(「はいい」→「は」「いい」，「とすれば」→「と」「すれば」)
/// - ひらがなで始まるそのほかの語(助詞・助動詞・「する」など)は，前の文節に付ける
/// - 英数字だけの語が続くときは 1 つの文節にまとめる．エンジンは英字を 1 文字ずつの語にするので，
///   そのままでは「python」が p・y・t・h・o・n の 6 つの文節になる
/// - カタカナだけの語が続くときも 1 つの文節にまとめる．辞書に無いカタカナ語は短い語の並びになる(「ウブ」「ン」「ツ」)
/// - 語の頭に来ない字(「ん」「っ」，小さいかな，長音)で始まる語は，前の文節に付ける(「ウブ｜ンツ」と切らない)
/// - 用言のあとの「の」(「話すのを」「難しいのは」の準体助詞)は，辞書では名詞だが，前の文節に付ける(「話す｜のをやめた」と切らない)
/// - 動詞の連用形に続く補助動詞(「降り始める」「読み終わる」)と接尾辞「方」(「笑い方」)は，前の文節に付ける(「降り｜始めた」と切らない)
public enum ClauseSplitter {
    public struct Clause: Sendable, Equatable {
        public var text: String
        public var readingCount: Int

        public init(text: String, readingCount: Int) {
            self.text = text
            self.readingCount = readingCount
        }
    }

    /// 語の並びを文節に分ける．語が無ければ空
    public static func clauses(of words: [Candidate.Word]) -> [Clause] {
        var clauses: [Clause] = []
        for part in parts(of: words) {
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
    public static func pieces(of words: [Candidate.Word]) -> [Clause] {
        parts(of: words).map(\.clause)
    }

    /// 語を文節の切れ目で分けたものと，それが新しい文節を始めるか
    private static func parts(of words: [Candidate.Word]) -> [(clause: Clause, startsClause: Bool)] {
        var parts: [(clause: Clause, startsClause: Bool)] = []
        func append(_ text: String, _ readingCount: Int, startsClause: Bool) {
            guard !text.isEmpty || readingCount > 0 else { return }
            parts.append((Clause(text: text, readingCount: readingCount), startsClause))
        }
        var previousIsLatin = false, previousIsKatakana = false
        // 前の語の終わりが連用形らしいか(い段・え段のかなで終わる)，そのうち用言(動詞・形容詞など)で始まる語か
        var previousEndsLikeContinuative = false, previousIsContinuativePredicate = false
        for word in words {
            let characters = Array(word.text)
            guard let first = characters.first else { continue }
            let isLatin = characters.allSatisfy(Composition.isAlphanumeric)
            let isKatakana = characters.allSatisfy(isKatakanaCharacter)
            defer {
                previousIsLatin = isLatin
                previousIsKatakana = isKatakana
                // 助詞で終わる語(「彼女に」)は連用形ではない
                previousEndsLikeContinuative = characters.count >= 2 && !word.endsWithParticle && !word.isFunctionWord
                    && characters.last.map(continuativeEndings.contains) == true
                previousIsContinuativePredicate = previousEndsLikeContinuative && word.startsWithPredicate
            }
            // 用言のあとの「の」(準体助詞)と，連用形に続く補助動詞・接尾辞「方」は，前の文節に付ける
            // 補助動詞は動詞の連用形のあとだけ．接尾辞「方」は，連用形が名詞として辞書にある語(「笑い」)のあとでも付ける
            if (previousIsContinuativePredicate && continuesCompound(characters)) || (previousEndsLikeContinuative && isMannerSuffix(characters)) {
                append(word.text, word.readingCount, startsClause: false)
                continue
            }
            // 名詞のあとの「の」は助詞として前の語に付いているので，名詞として辞書にある「の」で始まる語は準体助詞
            if !parts.isEmpty, word.startsWithNoun, let attached = nominalizerLength(characters) {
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
            // 「お茶」「ご飯」の接頭辞は分けず，語全体を新しい文節にする
            let leading = characters.prefix(while: isHiragana).count
            let isPrefixed = leading == 1 && characters.count > 1 && !word.startsWithParticle && honorificPrefixes.contains(first)
            if !isHiragana(first) || word.startsWithNoun || isPrefixed {
                append(word.text, word.readingCount, startsClause: true)
                continue
            }
            // 先頭のひらがなは読みと 1 文字ずつ対応するので，読みの長さもそのまま分けられる
            if leading < characters.count {
                append(String(characters.prefix(leading)), leading, startsClause: false)
                append(String(characters.dropFirst(leading)), word.readingCount - leading, startsClause: true)
            } else if word.startsWithParticle, characters.count > 2, singleParticles.contains(first) {
                append(String(first), 1, startsClause: false)
                append(String(characters.dropFirst()), word.readingCount - 1, startsClause: true)
            } else {
                append(word.text, word.readingCount, startsClause: false)
            }
        }
        return parts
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
    private static func nominalizerLength(_ characters: [Character]) -> Int? {
        guard characters.first == "の" else { return nil }
        guard characters.count > 1 else { return 1 }
        if nominalizerParticles.contains(characters[1]) { return 2 }
        // 「のだ」「ので」「のか」「のです」「のでしょうか」: 断定や疑問の付属語が続く
        if nominalizerCopulas.contains(characters[1]), characters.allSatisfy(isHiragana) { return characters.count }
        return nil
    }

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
    private static let compoundContinuations: [[Character]] = ["始め", "始ま", "終わ", "終え", "続け", "続い", "出し", "出す", "直し", "直す", "過ぎ", "切れ", "切っ", "切る", "合っ", "合う", "合わ", "込ん", "込む", "込み"]
        .map(Array.init)
    /// 接尾辞「方」だけか，あとにひらがなが続く語か(「方」「方が」)．「方法」「方向」は別の語
    private static func isMannerSuffix(_ characters: [Character]) -> Bool {
        characters.first == mannerSuffix && characters.dropFirst().allSatisfy(isHiragana)
    }

    /// 連用形に付いてやり方を表す接尾辞(「笑い方」「使い方」)
    private static let mannerSuffix: Character = "方"

    /// 語の頭に付く接頭辞．「お茶」「ご飯」は 1 つの語として扱う
    private static let honorificPrefixes: Set<Character> = ["お", "ご"]

    /// 1 文字の助詞．語の先頭にあれば，そのあとで文節を分けてよい
    private static let singleParticles: Set<Character> = ["は", "が", "を", "に", "の", "へ", "と", "で", "も", "や"]

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) || $0 == "ー" }
    }
}
