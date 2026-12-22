import HajimeDomain

/// 英単語を含む文のもっともらしさ(R-02)．
///
/// 日本語として読んだ文のもっともらしさ(KanaKanjiConverting.plausibility)と同じ物差しにするために，英単語のところに名詞を 1 つ置いた文を
/// 丸ごと変換し，その名詞の代わりに英単語が出る割合を足す．前後の日本語とのつながりは変換が，英単語の珍しさは割合が受け持つので，
/// 珍しい語ほど，前後が不自然に切れるほど，英単語になりにくい
@MainActor
struct EnglishSentence {
    let converter: any KanaKanjiConverting
    let lexicon: any EnglishLexicon
    /// 打ったとおりに日本語として読んだ読み
    let japanese: String
    /// 英単語にする前に，文字のつながりの言語モデルでも確かめるか．読みを文に変換するので，打鍵ごとに調べるときは比べない
    let usesLanguageModel: Bool
    private let loanwords: LoanwordMemo
    private let japanesePlausibility: Double

    init(converter: any KanaKanjiConverting, lexicon: any EnglishLexicon, japanese: String, usesLanguageModel: Bool, loanwords: LoanwordMemo) {
        self.converter = converter
        self.lexicon = lexicon
        self.japanese = japanese
        self.usesLanguageModel = usesLanguageModel
        self.loanwords = loanwords
        japanesePlausibility = japanese.isEmpty ? 0 : converter.plausibility(of: japanese)
    }

    /// before + word + after を英単語を含む文として読んだもっともらしさが，日本語として読んだ文を上回る差．
    /// minimum を超えないときと，もっともらしさがまだ分からないとき(-∞)は nil．
    ///
    /// 辞書の語の点は，めったに使わない名前(舟上)とよく使う言い方(船が)の差が小さい．英単語のほうがもっともらしい語は，
    /// 文字のつながりの言語モデルでも同じ 2 つの文を比べ，2 つの差の平均でも上回るときだけ英単語にする．
    /// 差が DefaultSettings.clearEnglishWordMargin より大きい語は，確かめても変わらないので比べない．
    /// この範囲では，辞書のカタカナの語の途中を割る語(「間違えてタイポして」の ipo)も，日本語より上にしない(splitsLoanword)
    func advantage(before: String, word: String, after: String, above minimum: Double) -> Double? {
        // 「する」が続く英単語は，動作の名詞の代わりに出たものとして比べる．日本語の 1 語としても読める綴り(「空手した」の karate)は，
        // 日本語の動作の名詞とも取れるので，ほかと同じ名詞で比べる．「で」で終わる読みに し が続くもの(「記者でした」の shade)は，する とは限らないので同じ．
        // 前が「を」なら，「でした」は続かないので する とみなす(「ファイルをdecodeした」)
        let mayBeCopula = after.hasPrefix("し") && word.hasSuffix("de") && !before.hasSuffix("を")
        let isAction = Self.actionEndings.contains(where: after.hasPrefix) && !mayBeCopula && !readsAsJapaneseWord(word)
        let ratio = lexicon.logRatio(of: word) + (isAction ? lexicon.actionNounLogRatio : 0)
        // 名詞を置いた文がいちばんもっともらしい場合でも届かないなら，変換を求めない
        guard japanesePlausibility.isFinite, ratio - DefaultSettings.minimumJapaneseCost - japanesePlausibility > minimum else { return nil }
        let english = before + (isAction ? DefaultSettings.englishActionPlaceholder : DefaultSettings.englishWordPlaceholder) + after
        var advantage = converter.plausibility(of: english) + ratio - japanesePlausibility
        guard advantage.isFinite else { return nil }
        if usesLanguageModel, advantage > DefaultSettings.englishWordMargin, advantage < DefaultSettings.clearEnglishWordMargin {
            if let difference = languageModelDifference(of: english) { advantage = (advantage + difference + ratio) / 2 }
            if advantage > DefaultSettings.englishWordMargin, splitsLoanword(before: before, word: word, after: after) {
                advantage = DefaultSettings.englishWordMargin
            }
        }
        return advantage > minimum ? advantage : nil
    }

    /// 日本語として読んだ読みの 英単語の前か後ろの切れ目が，辞書に 1 語としてあるカタカナの語(「タイポ」)の途中か．
    ///
    /// 点だけでは決められないので残している決まり．日本語の文では，略語(IPO)のほうがまれなカタカナの語(タイポ)よりずっと多く，
    /// 前の語とのつながり(「間違えてた」+ 名詞)も自然なので，2 つの点がどちらも英単語を選ぶ．小文字で打った人が大文字の略語のつもりだったかは，
    /// 手元の文からは数えられない．ひらがなと漢字の語は，英単語をローマ字として読んだ読みにも偶然現れるので数えない
    private func splitsLoanword(before: String, word: String, after: String) -> Bool {
        let end = japanese.count - after.count
        let isVerb = after.hasPrefix("する")
        // 「する」の す までで終わるカタカナの語(「defineする」の フィネス + る)は，後ろが る だけ残って語にならないので数えない
        let brokenVerb = isVerb ? end + 1 : nil
        // 英単語の終わりの子音が「する」の頭に付く読み(「commitする」→ こっみつる)では，英単語の終わりがかなの区切りに無いので，前だけを調べる
        let positions = isVerb && WordLanguageClassifier.reading(of: word) == nil ? [before.count] : [before.count, end]
        var start = 0
        for piece in converter.segmentationWords(for: japanese) {
            let pieceEnd = start + piece.readingCount
            if pieceEnd != brokenVerb, positions.contains(where: { start < $0 && $0 < pieceEnd }), piece.readingCount >= DefaultSettings.unsplitLoanwordLookupLength.lowerBound,
               piece.text.allSatisfy({ KanaWidth.isKatakana($0) || $0 == "ー" }) { return true }
            start = pieceEnd
        }
        return hasLoanword(across: positions, brokenVerb: brokenVerb)
    }

    /// 変換した文では別の語に分かれた読み(「このセアトして」→ この背後して)でも，positions のどれかをまたぐカタカナの語が辞書に 1 語としてあるか．
    /// 長い語は変換した文でも 1 語になるので，短い語(DefaultSettings.unsplitLoanwordLookupLength)だけを引く．
    /// 辞書を何度も引くので，英単語にする直前(2 つの点がどちらも英単語を選んだとき)だけ調べる
    private func hasLoanword(across positions: [Int], brokenVerb: Int?) -> Bool {
        let kana = Array(japanese)
        for length in DefaultSettings.unsplitLoanwordLookupLength where length <= kana.count {
            for start in 0...(kana.count - length) where positions.contains(where: { start < $0 && $0 < start + length }) {
                // 語の頭に来ないかなから始まる読みは引かない
                guard !Self.neverStartsWord.contains(kana[start]), start + length != brokenVerb else { continue }
                let reading = String(kana[start..<start + length])
                if loanwords.contains(reading, in: converter) { return true }
            }
        }
        return false
    }

    /// 「する」の活用した形の頭
    private static let actionEndings = ["する", "すれ", "した", "して", "しま", "しな", "しよ", "しろ", "され", "させ", "せず", "でき"]
    private static let neverStartsWord: Set<Character> = ["ん", "っ", "ー", "ゃ", "ゅ", "ょ", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "ゎ", "を"]

    /// 英単語の綴りをローマ字として読んだ読みが，辞書の 1 語として変換されるか(karate → 空手)
    private func readsAsJapaneseWord(_ word: String) -> Bool {
        guard !lexicon.hasImpossibleReading(word), let reading = WordLanguageClassifier.reading(of: word) else { return false }
        return converter.segmentationWords(for: reading).count == 1
    }

    /// 読み(english)を変換した文が，日本語として読んだ文(japanese)より，文字のつながりとしてどれだけ自然か．言語モデルが無ければ nil
    private func languageModelDifference(of english: String) -> Double? {
        let texts = [english, japanese].map { converter.segmentationWords(for: $0).map(\.text).joined() }
        guard texts.allSatisfy({ !$0.isEmpty }), let scores = converter.sentenceScores(of: texts), scores.count == texts.count else { return nil }
        return scores[0] - scores[1]
    }
}

/// 読みが，辞書に 1 語としてあるカタカナの語かを調べた結果(EnglishSentence.hasLoanword)．止まったとき・Space・Enter で同じ読みを何度も引かないよう，
/// 1 回の入力のあいだだけ覚えておく
@MainActor
final class LoanwordMemo {
    private var known: [String: Bool] = [:]

    func contains(_ reading: String, in converter: any KanaKanjiConverting) -> Bool {
        if let value = known[reading] { return value }
        let value = converter.alignedWords(of: KanaWidth.katakana(from: reading), reading: reading)?.count == 1
        known[reading] = value
        return value
    }

    func forget() { known = [:] }
}
