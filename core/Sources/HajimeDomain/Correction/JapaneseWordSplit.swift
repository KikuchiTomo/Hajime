/// 文の途中の英単語(「さかなとにく」の nato)が，日本語の語を途中で割るかの判定．
///
/// 英単語の前と後ろを別々に日本語として読むと，かなが減る分だけもっともらしく見える(「さか」+「にく」)．打ったとおりの読みが
/// 辞書の語だけで切れ目なく読めるなら(魚 + と + 肉)，その語を割ってまで英単語にしない．
/// 本物の英単語をローマ字として読んだ読みには，たいてい 1 字の半端なかなが残る(「わたしのおらんげは」→ オラン + ゲ)
public struct JapaneseWordSplit: Sendable, Equatable {
    /// 英単語の始まりが，日本語の語の途中か
    public var splitsAtStart = false
    /// 英単語の終わりが，日本語の語の途中か
    public var splitsAtEnd = false

    /// - Parameters:
    ///   - words: 打ったとおりの読みを日本語として変換したときの語
    ///   - range: 英単語の範囲(読みの文字の位置)
    ///   - startsSentence: 読みの前に文字が無いか
    public init(words: [Candidate.Word], range: Range<Int>, startsSentence: Bool) {
        let reads = Self.readsAsJapanese(words, startsSentence: startsSentence)
        var start = 0
        var previous: Candidate.Word?
        for word in words {
            let end = start + word.readingCount
            let isLoanword = word.readingCount >= DefaultSettings.minimumSplitLoanwordLength && word.text.allSatisfy { KanaWidth.isKatakana($0) || $0 == "ー" }
            let cutsStart = start < range.lowerBound && range.lowerBound < end, cutsEnd = start < range.upperBound && range.upperBound < end
            // エンジンの語には，助詞をつないだもの(「の意味」「音を」)がある．助詞との境目は語の切れ目なので，割ったことにしない
            func isBeforeOrAfterParticle(_ cut: Int) -> Bool {
                (word.startsWithParticle && cut == start + 1) || (word.endsWithParticle && cut == end - 1)
            }
            if cutsStart, isLoanword || (reads && !isBeforeOrAfterParticle(range.lowerBound)) { splitsAtStart = true }
            if cutsEnd, isLoanword || (reads && !isBeforeOrAfterParticle(range.upperBound)) { splitsAtEnd = true }
            // 前の語に付く助詞から始まる英単語(「子どもがてをふる」の gate)は，助詞を前の語から切り離す
            if start == range.lowerBound, end < range.upperBound, reads, word.isFunctionWord, word.startsWithParticle, let previous, !previous.endsWithParticle {
                splitsAtStart = true
            }
            start = end
            previous = word
        }
    }

    /// 辞書の語だけで切れ目なく読めるか．エンジンは，語にならないところを 1 字ずつのかなで埋める
    private static func readsAsJapanese(_ words: [Candidate.Word], startsSentence: Bool) -> Bool {
        if startsSentence, let first = words.first, first.isFunctionWord { return false }
        return !words.isEmpty && words.allSatisfy { word in
            word.readingCount > 1 || word.isFunctionWord || word.startsWithPredicate || !word.text.allSatisfy(Self.isKana)
        }
    }

    private static func isKana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x30FF).contains($0.value) }
    }
}
