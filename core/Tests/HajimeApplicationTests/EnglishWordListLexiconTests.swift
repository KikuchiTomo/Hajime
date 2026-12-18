import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("同梱の英単語のデータを足した英単語の辞書")
struct EnglishWordListLexiconTests {
    private final class Words: EnglishWordProviding {
        var englishWords: EnglishWordList?
        init(_ words: [String]?) {
            englishWords = words.map { EnglishWordList(bytes: Array($0.sorted().joined(separator: "\n").utf8)) }
        }
    }

    @Test("R-24: OS のスペルチェッカーが知らない語も，同梱のデータにあれば英単語にする．綴りの誤りに近い語は OS のスペルチェッカーに聞き，同梱のデータにある語だけを使う")
    func union() {
        let base = FakeLexicon(words: ["kotlin"], suggestions: ["pthon": ["python"], "mergify": ["mergefy"]])
        let lexicon = EnglishWordListLexicon(base, words: Words(["colour", "python"]))
        #expect(lexicon.isWord("colour"))
        #expect(lexicon.isWord("kotlin"))
        #expect(!lexicon.isWord("colr"))
        #expect(lexicon.suggestions(for: "pthon") == ["python"])
        #expect(lexicon.suggestions(for: "mergify").isEmpty)
    }

    @Test("R-02: よく使う英単語かどうかは，よく使う英単語のデータで答える．データが無ければどの語もよく使う語ではない")
    func commonWords() {
        let lexicon = EnglishWordListLexicon(FakeLexicon(), words: Words(["game", "rune"]), commonWords: Words(["game"]))
        #expect(lexicon.isCommonWord("game"))
        #expect(!lexicon.isCommonWord("rune"))
        #expect(!EnglishWordListLexicon(FakeLexicon(), words: Words(["game"])).isCommonWord("game"))
    }

    @Test("R-24: 同梱のデータを読めなければ，OS のスペルチェッカーだけで答える")
    func withoutList() {
        let lexicon = EnglishWordListLexicon(FakeLexicon(words: ["python"]), words: Words(nil))
        #expect(lexicon.isWord("python"))
        #expect(!lexicon.isWord("colour"))
    }

    @Test("R-02: OS のスペルチェッカーが使えなくても，同梱のデータの語(「window」)を英単語にする")
    func sessionUsesList() {
        let words = Words(["window"])
        let harness = Harness(wrapLexicon: { lexicon, _ in EnglishWordListLexicon(lexicon, words: words) })
        harness.type("window")
        harness.press(.enter)
        #expect(harness.committed == "window")
    }
}
