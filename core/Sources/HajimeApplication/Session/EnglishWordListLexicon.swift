import HajimeDomain

/// 英単語の辞書に，同梱の英単語のデータ(R-24)の語を足したもの．
/// OS のスペルチェッカーは OS や入っている辞書で知っている語が違い(Linux は Hunspell の辞書が無ければ 1 語も知らない)，
/// イギリスの綴り(colour)も知らないことがあるので，英単語かどうかは同梱のデータでも答える．
/// 綴りの誤りに近い語は，今までどおり OS のスペルチェッカーに聞く．
/// 英単語にしては長すぎる並び(確定せずに打った日本語の文のローマ字)は，OS のスペルチェッカーに聞かない．
/// 長い並びを調べずに「誤りなし」と答えるものがあり，文の全体が 1 つの英単語になるため．
/// 途中に大文字のある並びも聞かない．macOS は，日本語に略語を続けた「karaOK」(からOK)にも「誤りなし」と答える
@MainActor
public final class EnglishWordListLexicon: EnglishLexicon {
    private let base: any EnglishLexicon
    private let words: any EnglishWordProviding
    /// 日本語の文の中に英単語が出る回数のデータ(data/english/word-counts.txt)．無ければ，どの語も同じ割合とみなす
    private let frequencies: (any EnglishWordFrequencyProviding)?

    public init(_ base: any EnglishLexicon, words: any EnglishWordProviding, frequencies: (any EnglishWordFrequencyProviding)? = nil) {
        self.base = base
        self.words = words
        self.frequencies = frequencies
    }

    public func logRatio(of word: String) -> Double {
        frequencies?.englishWordFrequencies?.logRatio(of: word) ?? base.logRatio(of: word)
    }

    public var actionNounLogRatio: Double { frequencies?.englishWordFrequencies?.actionNounLogRatio ?? base.actionNounLogRatio }

    public func isOftenerJapanese(_ word: String) -> Bool {
        frequencies?.englishWordFrequencies?.isOftenerJapanese(word) ?? base.isOftenerJapanese(word)
    }

    public func hasImpossibleReading(_ word: String) -> Bool {
        frequencies?.englishWordFrequencies?.hasImpossibleReading(word) ?? base.hasImpossibleReading(word)
    }

    public func vocabularySize(of word: String) -> Int? {
        words.englishWords?.vocabularySize(of: word) ?? base.vocabularySize(of: word)
    }

    public func isListed(_ word: String) -> Bool {
        words.englishWords?.contains(word) ?? base.isListed(word)
    }

    public func isWord(_ text: String) -> Bool {
        (words.englishWords?.contains(text) ?? false) || (Self.isCheckable(text) && !Self.isMixedCase(text) && base.isWord(text))
    }

    /// 同梱のデータにある語だけを候補にする．OS の辞書の候補には，めったに使わない語や語尾を付けて作った語(mergefy)が混ざり，
    /// 辞書に無い名前(mergify)を別の語に直してしまうため
    public func suggestions(for text: String) -> [String] {
        guard Self.isCheckable(text) else { return [] }
        guard let words = words.englishWords, !words.isEmpty else { return base.suggestions(for: text) }
        // 使う候補がありえないときは，OS に聞かない(聞くのには時間がかかり，そのあいだに打ったキーを待たせる)
        guard words.hasCorrection(for: text) else { return [] }
        return base.suggestions(for: text).filter(words.contains)
    }

    /// OS のスペルチェッカーに聞いてよい長さか
    private static func isCheckable(_ text: String) -> Bool { text.count <= DefaultSettings.maximumSpellCheckLength }

    /// 先頭のほかに大文字があり，小文字も混ざる並びか(「karaOK」「iPhone」)．こう書く英単語は，同梱のデータと用語の辞書で答える
    private static func isMixedCase(_ text: String) -> Bool {
        text.dropFirst().contains(where: \.isUppercase) && text.contains(where: \.isLowercase)
    }

    public func spelling(of word: String) -> String? {
        base.spelling(of: word)
    }
}
