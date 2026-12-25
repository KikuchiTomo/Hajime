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

    @Test("R-02: 語彙の大きさは同梱のデータで答える．データが無ければ OS のスペルチェッカーの答え(既定は無し)")
    func vocabularySize() {
        let lexicon = EnglishWordListLexicon(FakeLexicon(words: ["kotlin"]), words: Words(["kana\t60", "make\t35"]))
        #expect(lexicon.vocabularySize(of: "kana") == 60)
        #expect(lexicon.vocabularySize(of: "make") == 35)
        #expect(lexicon.vocabularySize(of: "kotlin") == nil)
        #expect(EnglishWordListLexicon(FakeLexicon(words: []), words: Words(nil)).vocabularySize(of: "make") == nil)
    }

    /// 大文字の混ざる並びに「誤りなし」と答えるスペルチェッカー(macOS は「karaOK」「moOU」にそう答える)
    private final class SkippingMixedCaseLexicon: EnglishLexicon {
        func isWord(_ text: String) -> Bool { text.contains(where: \.isUppercase) || text == "window" }
        func suggestions(for text: String) -> [String] { [] }
    }

    @Test("R-02: 大文字と小文字の混ざる並びは，OS のスペルチェッカーが「誤りなし」と答えても英単語にしない．同梱のデータにある語(「iPhone」)は英単語にする")
    func ignoresMixedCaseAnsweredBySystem() {
        let lexicon = EnglishWordListLexicon(SkippingMixedCaseLexicon(), words: Words(["iPhone"]))
        #expect(!lexicon.isWord("karaOK"))
        #expect(!lexicon.isWord("moOU"))
        #expect(lexicon.isWord("iPhone"))
        #expect(lexicon.isWord("window"))
        #expect(lexicon.isWord("Window"))
    }

    @Test("R-02: 日本語に大文字の略語を続けて打ったら(「からOK」)，日本語はかなのままにする", arguments: [
        ("karaOK", "からOK"), ("soredeOK", "それでOK"), ("asitakaraOKdesu", "あしたからOKです"), ("karaNG", "からNG"),
    ])
    func keepsJapaneseBeforeUppercase(keys: String, expected: String) {
        let lexicon = EnglishWordListLexicon(SkippingMixedCaseLexicon(), words: Words(["iPhone"]))
        let converter = FakeConverter()
        // 範囲を選ぶときは，読みのどの一部も，もっともらしさが分かっていないと比べない
        let kana = Array(expected.filter { !$0.isASCII })
        for start in kana.indices {
            for end in start..<kana.count { converter.scores[String(kana[start...end])] = -8 - Double(end - start) }
        }
        let session = InputSession(converter: converter, lexicon: lexicon, settings: FakeSettings())
        for character in keys { _ = session.handle(KeyEvent(.character(character)), context: InputContext()) }
        let committed = session.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { action -> String? in
            if case .commit(let value) = action { return value }
            return nil
        }.joined()
        #expect(committed == expected)
    }

    /// 聞かれた綴りを覚える辞書
    private final class AskedLexicon: EnglishLexicon {
        private(set) var asked: [String] = []
        func isWord(_ text: String) -> Bool { false }
        func suggestions(for text: String) -> [String] {
            asked.append(text)
            return ["python"]
        }
    }

    @Test("R-02: 使う候補がありえない綴りは，時間のかかる OS のスペルチェッカーに聞かない(打鍵を待たせない)")
    func asksOnlyWhenUseful() {
        let base = AskedLexicon()
        let lexicon = EnglishWordListLexicon(base, words: Words(["python"]))
        #expect(lexicon.suggestions(for: "kyouhaame").isEmpty)
        #expect(base.asked.isEmpty)
        #expect(lexicon.suggestions(for: "pthon") == ["python"])
        #expect(base.asked == ["pthon"])
    }

    private final class Frequencies: EnglishWordFrequencyProviding {
        let englishWordFrequencies = EnglishWordFrequencies(bytes: Array("=noun\t100\n=unseen4\t1\ngame\t100\n".utf8))
    }

    @Test("R-02: 日本語の文の中に出る割合は，回数のデータで答える．データが無ければどの語も同じにする")
    func logRatio() {
        let lexicon = EnglishWordListLexicon(FakeLexicon(), words: Words(["game", "rune"]), frequencies: Frequencies())
        #expect(lexicon.logRatio(of: "game") == 0)
        #expect(lexicon.logRatio(of: "rune") < 0)
        #expect(EnglishWordListLexicon(FakeLexicon(), words: Words(["game"])).logRatio(of: "game") == DefaultSettings.uncountedEnglishWordLogRatio)
    }

    @Test("R-02: 日本語としても読める語は，OS のスペルチェッカーだけが知っていても英単語にしない(「ルミナを」の rumina)")
    func ignoresWordKnownOnlyToSystem() {
        func committed(listed: [String]) -> String {
            let words = Words(listed)
            let converter = FakeConverter()
            converter.scores = ["るみなを": -40, "でーたを": -15, "るみな": -30]
            let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["rumina"]), wrapLexicon: { lexicon, _ in EnglishWordListLexicon(lexicon, words: words) })
            harness.type("ruminawo")
            harness.press(.enter)
            return harness.committed
        }
        #expect(committed(listed: ["game"]) == "るみなを")
        #expect(committed(listed: ["rumina"]) == "ruminaを")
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

    /// macOS と Windows のスペルチェッカーのように，長い並びを調べずに「誤りなし」と答えるもの
    private final class LongTextLexicon: EnglishLexicon {
        func isWord(_ text: String) -> Bool { text.count >= 64 }
        func suggestions(for text: String) -> [String] { [] }
    }

    @Test("R-02: 長い日本語の文を確定せずに打って手を止めても，OS のスペルチェッカーの答えで文の全体を英単語にしない",
          arguments: [KeyEvent.Key.enter, .space])
    func longJapaneseIsNotEnglish(key: KeyEvent.Key) {
        let typed = String(repeating: "asagohannwotaberu", count: 6), reading = String(repeating: "あさごはんをたべる", count: 6)
        let converter = FakeConverter([reading: [("変換した文", nil)]])
        // 1 文字あたりでは日本語らしくても，文の全体では，英単語をローマ字として読んだ読みより低くなる
        converter.scores[reading] = Double(reading.count) * -3
        let harness = Harness(converter: converter, wrapLexicon: { _, _ in EnglishWordListLexicon(LongTextLexicon(), words: Words(["at"])) })
        harness.type(typed)
        #expect(harness.marked.text == "変換した文")
        harness.settle()
        #expect(harness.marked.text == "変換した文")
        harness.press(key)
        if key == .space { harness.press(.enter) }
        #expect(harness.committed == "変換した文")
    }

    @Test("英単語にしては長すぎる並びは，OS のスペルチェッカーに聞かない．同梱のデータの語は長さによらず英単語にする")
    func doesNotAskAboutLongText() {
        let longest = String(repeating: "a", count: DefaultSettings.maximumSpellCheckLength), tooLong = longest + "a"
        let base = FakeLexicon(words: [longest, tooLong], suggestions: [longest: ["word"], tooLong: ["word"]])
        let lexicon = EnglishWordListLexicon(base, words: Words(nil))
        #expect(lexicon.isWord(longest) && lexicon.suggestions(for: longest) == ["word"])
        #expect(!lexicon.isWord(tooLong) && lexicon.suggestions(for: tooLong).isEmpty)
        #expect(EnglishWordListLexicon(base, words: Words([tooLong])).isWord(tooLong))
    }
}
