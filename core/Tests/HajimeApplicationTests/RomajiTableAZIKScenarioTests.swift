import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 設定でローマ字の表に AZIK を選んだときの入力の流れ．期待するかなは，作者の解説書
/// (http://hp.vector.co.jp/authors/VA002116/azik/azikinfo.htm)の表と例から書き写したもの
@MainActor
@Suite("ローマ字の表のプリセット AZIK(入力の流れ)")
struct RomajiTableAZIKScenarioTests {
    private func harness(_ converter: FakeConverter = FakeConverter(), lexicon: FakeLexicon = FakeLexicon(),
                         change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.romajiTable = .azik
        change(&settings)
        return Harness(converter: converter, lexicon: lexicon, settings: settings)
    }

    @Test("R-05: AZIK の行で読みを組み立てて確定する", arguments: [
        // 撥音拡張
        ("kzji", "かんじ"), ("sdsw", "せんせい"), ("nkgd", "にんげん"), ("sndn", "さんだん"),
        // 二重母音拡張
        ("kqsq", "かいさい"), ("tpkyp", "とうきょう"), ("khki", "くうき"), ("fpku", "ふぉーく"),
        // 「っ」「ん」「ー」のキー
        ("ka;ta", "かった"), ("pika;", "ぴかっ"), ("aqi", "あんい"), ("se:ta:", "せーたー"), ("ko-hi-", "こーひー"),
        // 拗音
        ("kqxa", "かいしゃ"), ("oca", "おちゃ"), ("nghjpkd", "にゅうじょうけん"), ("pa-tgi-", "ぱーてぃー"),
        // 特殊拡張
        ("ktds", "ことです"), ("srtm", "するため"), ("mnkr", "ものから"), ("htbt", "ひとびと"),
        // 互換キー
        ("kfmf", "きむ"), ("sfzx", "さいぜい"), ("pfzc", "ぽんざ"),
        // 標準の綴り
        ("kyouha", "きょうは"), ("tsukue", "つくえ"), ("jisyo", "じしょ"), ("sinsetu", "しんせつ"),
        // 促音
        ("ki;pu", "きっぷ"), ("i;xo", "いっしょ"), ("baggu", "ばっぐ"), ("katta", "かたちあ"),
        // 文
        ("kyphaiitdkidsne", "きょうはいいてんきですね"), ("kzjiwokakuktgadekims", "かんじをかくことができます"),
    ])
    func typing(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
        harness.press(.enter)
        #expect(harness.committed == reading)
    }

    @Test("R-05: 綴りの途中で Backspace を押すと打ちかけが戻り，打ち直せる")
    func backspace() {
        let harness = harness()
        harness.type("kzky")
        #expect(harness.marked.text == "かんky")
        harness.press(.backspace)
        #expect(harness.marked.text == "かんk")
        harness.type("q")
        #expect(harness.marked.text == "かんかい")
        harness.press(.backspace)
        #expect(harness.marked.text == "かんか")
        harness.press(.backspace)
        harness.press(.backspace)
        #expect(harness.marked.text == "か")
        harness.type(";ta")
        #expect(harness.marked.text == "かった")
    }

    @Test("R-05: 数字のあとの「:」「/」は時刻・日付の区切りのまま．かなのあとの「:」は長音", arguments: [
        ("12:30", "12:30"), ("2026/09/30", "2026/09/30"), ("3.14", "3.14"), ("a:", "あー"), ("me:ru", "めーる"),
    ])
    func colonAfterDigits(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-05: 句読点・括弧・行に無い記号は設定のまま")
    func symbolsOutsideTable() {
        let plain = Harness()
        let azik = harness()
        for keys in ["ka,", "ka.", "ka[", "ka!", "ka?", "1,000"] {
            plain.type(keys)
            azik.type(keys)
            #expect(azik.marked == plain.marked)
            plain.press(.enter)
            azik.press(.enter)
        }
    }

    @Test("R-05: 足した綴りは AZIK の表にも重なる")
    func additionsOverlay() {
        let harness = harness { $0.customRomaji = [RomajiRule(keys: "wyi", kana: "ゐ")] }
        harness.type("wyikz")
        #expect(harness.marked.text == "ゐかん")
        // 標準に戻すと，AZIK の行は使わない
        harness.press(.enter)
        harness.settings.current.romajiTable = .standard
        harness.type("wyikza")
        #expect(harness.marked.text == "ゐkざ")
    }

    @Test("R-02: AZIK の表では英単語を探さない(打ったキーを標準の綴りとして読み直せないため)")
    func noEnglishWords() {
        let harness = harness(lexicon: FakeLexicon(words: ["python"], suggestions: ["pthon": ["python"]]))
        harness.type("pthonha")
        harness.settle()
        #expect(harness.marked.text == "pつうおぬうあ")
    }

    @Test("R-05: 英字入力の Tab は，AZIK を選んでいても標準の綴りで読んで日本語にする(日本語かの見分けと同じ読み)")
    func englishInputReadsStandardSpellings() {
        let harness = harness(FakeConverter(["こんにちは": [("こんにちは", nil)]])) { $0.inputStyle = .english }
        harness.type("konnnitiha")
        harness.press(.tab)
        harness.press(.enter)
        #expect(harness.committed == "こんにちは")
    }
}
