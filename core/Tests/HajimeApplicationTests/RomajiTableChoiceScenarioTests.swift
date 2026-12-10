import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 設定でカスタムのローマ字の表を選ぶと，取り込んだ行だけで読みを組み立てる．数字と記号も，表の行になるならローマ字の続きとして読む．
/// 標準の表を選んでいるあいだは，これまでと何も変わらない
@MainActor
@Suite("ローマ字の表の選択(入力の流れ)")
struct RomajiTableChoiceScenarioTests {
    /// テストのために書いた小さな表．「;」で促音，「kz」で「かん」，「k1」で「かい」，「,」と「.」と「-」は 1 キーの行
    private static let rows: [RomajiRule] = {
        let vowels = Array("aiueo")
        let lines: [(String, String)] = [("", "あいうえお"), ("k", "かきくけこ"), ("s", "さしすせそ"), ("t", "たちつてと"), ("n", "なにぬねの"), ("h", "はひふへほ")]
        var rows = lines.flatMap { consonant, kana in zip(vowels, kana).map { RomajiRule(keys: "\(consonant)\($0)", kana: String($1)) } }
        rows += [
            RomajiRule(keys: "n", kana: "ん"), RomajiRule(keys: "tt", kana: "っ", next: "t"), RomajiRule(keys: ";", kana: "っ"),
            RomajiRule(keys: "kz", kana: "かん"), RomajiRule(keys: "k1", kana: "かい"),
            RomajiRule(keys: ",", kana: "・"), RomajiRule(keys: ".", kana: "。"), RomajiRule(keys: "-", kana: "ー"),
        ]
        return rows
    }()

    private func harness(_ converter: FakeConverter = FakeConverter(), lexicon: FakeLexicon = FakeLexicon(), choice: RomajiTableChoice = .custom,
                         rows: [RomajiRule] = RomajiTableChoiceScenarioTests.rows, change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.romajiTable = choice
        settings.romajiTableRows = rows
        change(&settings)
        return Harness(converter: converter, lexicon: lexicon, settings: settings)
    }

    @Test("R-05: カスタムの表の行で読みを組み立てる．記号や数字を含む行も使える", arguments: [
        ("katta", "かった"), ("ka;ta", "かった"), ("kzsa", "かんさ"), ("k1ta", "かいた"), ("hon;", "ほんっ"), (";", "っ"), ("sa,ta", "さ・た"),
    ])
    func customRows(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
        harness.press(.enter)
        #expect(harness.committed == reading)
    }

    @Test("R-05: 表の行にならない数字と記号は，これまでどおり(数字はそのまま，記号は設定の記号)", arguments: [
        ("s1", "s1"), ("ka1", "か1"), ("ka!", "か！"), ("ka[", "か「"),
    ])
    func keysOutsideTable(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-05: 1 キーの行は句読点の設定より先に使う．前の文字で決まる小数点・桁区切り・英数字のあとのハイフンは設定のまま")
    func singleKeyRows() {
        let harness = harness { $0.punctuation = .commaPeriod }
        harness.type("sa,")
        #expect(harness.marked.text == "さ・")
        harness.press(.enter)
        harness.type("3.14")
        #expect(harness.marked.text == "3.14")
        harness.press(.enter)
        harness.type("1,000")
        #expect(harness.marked.text == "1,000")
        harness.press(.enter)
        harness.type("3-4")
        #expect(harness.marked.text == "3-4")
        harness.press(.enter)
        harness.type("ka-")
        #expect(harness.marked.text == "かー")
    }

    @Test("R-05: 表の行で入った句読点も，句読点で確定する設定に従う")
    func punctuationCommits() {
        let harness = harness { $0.punctuationCommits = true }
        harness.type("sa.")
        #expect(harness.committed == "さ。")
        #expect(harness.marked.text.isEmpty)
    }

    @Test("R-05: カスタムの表では，足した綴りと標準の綴りは使わない")
    func ignoresAdditions() {
        let harness = harness { $0.customRomaji = [RomajiRule(keys: "wyi", kana: "ゐ")] }
        harness.type("wyi")
        #expect(harness.marked.text == "wyい")
        // 選択を標準に戻すと，足した綴りがまた使える(行は消していない)
        harness.press(.enter)
        harness.settings.current.romajiTable = .standard
        harness.type("wyi")
        #expect(harness.marked.text == "ゐ")
        #expect(harness.settings.current.romajiTableRows == Self.rows)
    }

    @Test("R-05: カスタムを選んでも，使える行が無ければ標準の表で打てる")
    func fallsBackToStandard() {
        let harness = harness(rows: [RomajiRule(keys: "a", kana: "あ", next: "a")])
        harness.type("kittekudasai")
        #expect(harness.marked.text == "きってください")
    }

    @Test("R-05: 標準の表を選んでいるあいだは，カスタムの表の行があっても，数字と記号の扱いは変わらない", arguments: [
        "ka;ta", "k1ta", "sa,ta.", "3.14", "3-4", "ka-", "kz", "z.", ";", "hon;",
    ])
    func standardUnchanged(keys: String) {
        let plain = Harness()
        let withRows = harness(choice: .standard)
        plain.type(keys)
        withRows.type(keys)
        #expect(withRows.marked == plain.marked)
        #expect(withRows.committed == plain.committed)
        #expect(withRows.lastResult.handled == plain.lastResult.handled)
    }

    @Test("R-02: カスタムの表では英単語を探さない(打ったキーを標準の綴りとして読み直せないため)")
    func noEnglishWords() {
        func lexicon() -> FakeLexicon { FakeLexicon(words: ["python"], suggestions: ["pthon": ["python"]]) }
        let standard = Harness(lexicon: lexicon())
        standard.type("pthonha")
        standard.settle()
        #expect(standard.marked.text == "pythonは")

        let custom = harness(lexicon: lexicon())
        custom.type("pthonha")
        custom.settle()
        #expect(custom.marked.text == "ptほんは")
        custom.press(.enter)
        #expect(custom.committed == "ptほんは")
    }

    @Test("R-05: 英字入力の Tab は，カスタムの表でも標準の綴りで読んで日本語にする(日本語かの見分けと同じ読み)")
    func englishInputReadsStandardSpellings() {
        let harness = harness(FakeConverter(["こんにちは": [("こんにちは", nil)]])) { $0.inputStyle = .english }
        harness.type("konnnitiha")
        harness.press(.tab)
        harness.press(.enter)
        #expect(harness.committed == "こんにちは")
    }
}
