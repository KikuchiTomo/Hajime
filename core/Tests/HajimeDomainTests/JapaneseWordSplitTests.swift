import HajimeDomain
import Testing

@Suite("日本語の語を途中で割る英単語")
struct JapaneseWordSplitTests {
    private func noun(_ text: String, _ count: Int) -> Candidate.Word { .init(text: text, readingCount: count, startsWithNoun: true) }
    private func particle(_ text: String) -> Candidate.Word {
        .init(text: text, readingCount: text.count, startsWithParticle: true, endsWithParticle: true, isFunctionWord: true)
    }
    private func split(_ words: [Candidate.Word], _ range: Range<Int>, startsSentence: Bool = true) -> JapaneseWordSplit {
        JapaneseWordSplit(words: words, range: range, startsSentence: startsSentence)
    }

    @Test("R-02: 辞書の語だけで読める文の，語の途中から始まる・途中で終わる英単語は，語を割る(魚と肉 の nato)")
    func splitsWord() {
        #expect(split([noun("魚", 3), particle("と"), noun("肉", 2)], 2..<4).splitsAtStart)
        #expect(split([noun("港", 3), particle("に")], 0..<2).splitsAtEnd)
        // 語の切れ目に合う英単語は割らない
        #expect(split([noun("今日", 3), noun("魚", 3), particle("を")], 3..<6) == split([], 0..<0))
    }

    @Test("R-02: 1 字の半端なかなが残る読みは，日本語として読めないので割ったとみなさない(おらんげは → オラン + ゲ)")
    func brokenReading() {
        let words = [noun("尾", 1), noun("欄外", 4), noun("ゲ", 1), particle("は")]
        #expect(!split(words, 3..<6).splitsAtStart)
    }

    @Test("R-02: 助詞との境目は語の切れ目．助詞から始まる英単語は，前の語に付く助詞なら割ったとみなす(子どもが手を の gate)")
    func particles() {
        let theirs = Candidate.Word(text: "の意味", readingCount: 3, startsWithParticle: true)
        #expect(!split([noun("明日", 3), theirs, noun("立", 2)], 4..<8).splitsAtStart)
        #expect(split([noun("明日", 3), theirs, noun("立", 2)], 5..<8).splitsAtStart)
        let hand = Candidate.Word(text: "手を", readingCount: 2, endsWithParticle: true, startsWithNoun: true)
        #expect(split([noun("子ども", 3), particle("が"), hand, noun("振る", 2)], 3..<5).splitsAtStart)
    }
}
