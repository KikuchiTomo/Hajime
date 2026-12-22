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
    private let japanesePlausibility: Double

    init(converter: any KanaKanjiConverting, lexicon: any EnglishLexicon, japanese: String, usesLanguageModel: Bool) {
        self.converter = converter
        self.lexicon = lexicon
        self.japanese = japanese
        self.usesLanguageModel = usesLanguageModel
        japanesePlausibility = japanese.isEmpty ? 0 : converter.plausibility(of: japanese)
    }

    /// before + word + after を英単語を含む文として読んだもっともらしさが，日本語として読んだ文を上回る差．
    /// minimum を超えないときと，もっともらしさがまだ分からないとき(-∞)は nil．
    ///
    /// 辞書の語の点は，めったに使わない名前(舟上)とよく使う言い方(船が)の差が小さい．英単語のほうがもっともらしい語は，
    /// 文字のつながりの言語モデルでも同じ 2 つの文を比べ，2 つの差の平均でも上回るときだけ英単語にする．
    /// 差が DefaultSettings.clearEnglishWordMargin より大きい語は，確かめても変わらないので比べない
    func advantage(before: String, word: String, after: String, above minimum: Double) -> Double? {
        let ratio = lexicon.logRatio(of: word)
        // 名詞を置いた文がいちばんもっともらしい場合でも届かないなら，変換を求めない
        guard japanesePlausibility.isFinite, ratio - DefaultSettings.minimumJapaneseCost - japanesePlausibility > minimum else { return nil }
        let english = before + DefaultSettings.englishWordPlaceholder + after
        var advantage = converter.plausibility(of: english) + ratio - japanesePlausibility
        guard advantage.isFinite else { return nil }
        if usesLanguageModel, advantage > DefaultSettings.englishWordMargin, advantage < DefaultSettings.clearEnglishWordMargin,
           let difference = languageModelDifference(of: english) {
            advantage = (advantage + difference + ratio) / 2
        }
        return advantage > minimum ? advantage : nil
    }

    /// 読み(english)を変換した文が，日本語として読んだ文(japanese)より，文字のつながりとしてどれだけ自然か．言語モデルが無ければ nil
    private func languageModelDifference(of english: String) -> Double? {
        let texts = [english, japanese].map { converter.segmentationWords(for: $0).map(\.text).joined() }
        guard texts.allSatisfy({ !$0.isEmpty }), let scores = converter.sentenceScores(of: texts), scores.count == texts.count else { return nil }
        return scores[0] - scores[1]
    }
}
