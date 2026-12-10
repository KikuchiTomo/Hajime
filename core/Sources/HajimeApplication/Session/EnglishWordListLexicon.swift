import HajimeDomain

/// 英単語の辞書に，同梱の英単語の表(R-24)の語を足したもの．
/// OS のスペルチェッカーは OS や入っている辞書で知っている語が違い(Linux は Hunspell の辞書が無ければ 1 語も知らない)，
/// イギリスの綴り(colour)も知らないことがあるので，英単語かどうかは同梱の表でも答える．
/// 綴りの誤りに近い語は，今までどおり OS のスペルチェッカーに聞く
@MainActor
public final class EnglishWordListLexicon: EnglishLexicon {
    private let base: any EnglishLexicon
    private let words: any EnglishWordProviding
    /// 日本語の文の中でもよく使う英単語の表(data/english/common-words.txt)．無ければ，どの語もよく使う語とは答えない
    private let commonWords: (any EnglishWordProviding)?

    public init(_ base: any EnglishLexicon, words: any EnglishWordProviding, commonWords: (any EnglishWordProviding)? = nil) {
        self.base = base
        self.words = words
        self.commonWords = commonWords
    }

    public func isCommonWord(_ word: String) -> Bool {
        (commonWords?.englishWords?.contains(word) ?? false) || base.isCommonWord(word)
    }

    public func isWord(_ text: String) -> Bool {
        (words.englishWords?.contains(text) ?? false) || base.isWord(text)
    }

    public func suggestions(for text: String) -> [String] {
        base.suggestions(for: text)
    }

    public func spelling(of word: String) -> String? {
        base.spelling(of: word)
    }
}
