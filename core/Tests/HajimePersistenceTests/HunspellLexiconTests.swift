#if os(Linux)
import HajimeApplication
import HajimePersistence
import Testing

@MainActor
@Suite("Hunspell の英単語の辞書(Linux)")
struct HunspellLexiconTests {
    /// Hunspell と英語の辞書が入っている機械でだけ確かめる(入っていなければ，どの語も英単語と答えないことだけを確かめる)
    @Test("R-02: 英単語かを答え，綴りを誤った語に近い語を返す")
    func spellsAndSuggests() {
        let lexicon = HunspellLexicon()
        guard lexicon.isAvailable else {
            #expect(!lexicon.isWord("python"))
            #expect(lexicon.suggestions(for: "pthon").isEmpty)
            return
        }
        #expect(lexicon.isWord("keyboard"))
        #expect(!lexicon.isWord("keybaord"))
        #expect(lexicon.suggestions(for: "keybaord").contains("keyboard"))
        #expect(lexicon.suggestions(for: "keybaord").count <= 8)
    }

    @Test("英字とアポストロフィのほかを含む語と，長すぎる語は調べない")
    func ignoresNonWords() {
        let lexicon = HunspellLexicon()
        #expect(!lexicon.isWord(""))
        #expect(!lexicon.isWord("日本語"))
        #expect(!lexicon.isWord("key board"))
        #expect(!lexicon.isWord(String(repeating: "a", count: 200)))
        #expect(lexicon.suggestions(for: "abc1").isEmpty)
    }
}
#endif
