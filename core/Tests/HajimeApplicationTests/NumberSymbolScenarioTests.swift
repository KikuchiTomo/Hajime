import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("数字と英字に続く記号(R-28)")
struct NumberSymbolScenarioTests {
    private func harness(_ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        change(&settings)
        return Harness(settings: settings)
    }

    @Test("R-28: 数字のあとの「.」「,」はピリオドとカンマ．数字のないところは句読点のまま", arguments: [
        ("3.14", "3.14"), ("1,000", "1,000"), ("1.5.", "1.5."), ("a.", "あ。"), ("ra,3", "ら、3"), (".5", "。5"),
    ])
    func separatorsAfterDigits(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("設定の画面の見本: 設定がオフなら見本の左の字，オンなら右の字が入る")
    func settingsExamples() {
        let examples = [("3.14", DefaultSettings.numberSeparatorsExample), ("A-1", DefaultSettings.alphanumericHyphenExample)]
        for (keys, example) in examples {
            let on = harness()
            on.type(keys)
            #expect(on.marked.text == example.candidate)
            let off = harness {
                $0.numberSeparators = false
                $0.alphanumericHyphen = false
            }
            off.type(keys)
            #expect(off.marked.text == example.reading)
        }
    }

    @Test("R-28: 数字のあいだの「/」「:」は日付・時刻・分数の区切り．数字が続かなければいつもの記号のまま", arguments: [
        ("2026/09/30", "2026/09/30"), ("12:30", "12:30"), ("1/2", "1/2"), ("3/", "3・"), ("3:", "3："), ("a/3", "あ・3"), ("3/a", "3・あ"),
        ("12:30:05", "12:30:05"),
    ])
    func separatorsBetweenDigits(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-28: 数字が全角なら「/」「:」も全角．設定をオフにすると置き換えない")
    func separatorsBetweenDigitsWidthAndSetting() {
        let fullwidth = harness { $0.numberWidth = .fullwidth }
        fullwidth.type("9/30")
        #expect(fullwidth.marked.text == "９／３０")
        let off = harness { $0.numberSeparators = false }
        off.type("9/30")
        #expect(off.marked.text == "9・30")
    }

    @Test("R-28: メールアドレスや URL の形になったら，かなにせず打ったとおりに入れる", arguments: [
        "tanaka@example.com", "yamada.taro@example.co.jp", "taro+news@example.com", "https://example.com/a?b=1", "www.example.com",
    ])
    func typedAddress(keys: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == keys)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    /// 英語の語の辞書の書き方のように，打ったとおりと違う書き方を 1 番目に返す変換器(「https」→「HTTPS」)
    private func recasingHarness(_ keys: String, _ presentation: CandidatePresentation) -> Harness {
        // 既定の設定で確かめる(単位・進数・色の値の候補を出す設定をオンにすると，まっさらな設定との違いを見落とす)
        var settings = DefaultSettings.settings
        settings.candidatePresentation = presentation
        return Harness(converter: FakeConverter([keys: [(keys.uppercased(), nil), ("全角", nil)]]), settings: settings)
    }

    nonisolated static let literals = ["https://example.com/path?q=1", "http://example.com", "www.example.com", "tanaka@example.com", "0xff", "#ff8800"]

    @Test("R-28: 既定の設定で 1 打ずつ打ったとき，途中のどの表示にも促音を出さず，打ち終わりは打ったとおり．打鍵が止まっても，Space を押しても変わらない", arguments: [
        "0xf", "0xff", "0x1F", "#fff", "#f80", "#00f", "#ff8800", "#00ff00", "#ff880080", "#ff8800aa",
        "10mm", "7ff", "2xx", "1ddk", "2ldk", "3ds", "4k", "1f", "2d", "v2", "b2b", "mp3", "h264", "k8s",
        "utf8", "web3", "usb3", "ec2", "es6", "ipv4", "arm64", "a1b2c3", "r2d2",
    ])
    func typedCodeStepByStep(keys: String) {
        let harness = Harness(converter: FakeConverter())
        for key in keys {
            harness.type(String(key))
            #expect(!harness.marked.text.contains { "っッ".contains($0) }, "\(harness.marked.text)")
        }
        #expect(harness.marked.text == keys)
        harness.pause()
        #expect(harness.marked.text == keys)
        harness.press(.space)
        #expect(harness.marked.text == keys)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    @Test("R-28: 数字や「#」のあとの日本語は，今までどおり読む", arguments: [
        ("#kyou", "＃きょう"), ("#10dai", "＃10だい"), ("#10do", "＃10ど"), ("#dabada", "＃だばだ"), ("#cafe", "＃かふぇ"), ("#3dayo", "＃3だよ"),
        ("1kkai", "1っかい"), ("10ppunn", "10っぷん"), ("5ggakkou", "5っがっこう"), ("404tte", "404って"), ("hon3satu", "ほん3さつ"), ("a4yousi", "あ4ようし"),
        ("ff14", "ff14"), ("ss1", "ss1"), ("id_ff", "いd＿ff"), ("kyouhav2", "きょうはv2"), ("0xffwo", "0xffを"), ("utf8de", "utf8で"),
        ("#ff8800wo", "#ff8800を"), ("#ff8800desu", "#ff8800です"), ("#ff8800do", "#ff8800ど"), ("#f80no", "#f80の"),
    ])
    func japaneseAfterCode(keys: String, text: String) {
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = Harness(converter: FakeConverter(), settings: settings)
        harness.type(keys)
        #expect(harness.marked.text == text)
    }

    @Test("R-28: 打ったとおりに入れたアドレス・16 進数・色の値は，Space を押しても字を変えず，Enter で打ったとおりに確定する",
          arguments: literals, [CandidatePresentation.automatic, .list])
    func spaceKeepsTypedLiteral(keys: String, presentation: CandidatePresentation) {
        let harness = recasingHarness(keys, presentation)
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == keys)
        harness.press(.space)
        #expect(harness.marked.text == keys)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    @Test("R-28: 打ったとおりに入れた文字は，Space を押しても文節に分けない", arguments: literals)
    func literalIsOneSegment(keys: String) {
        let converter = FakeConverter([keys: [(keys.uppercased(), nil)]])
        converter.words[keys] = keys.map { Candidate.Word(text: String($0), readingCount: 1, startsWithNoun: true) }
        let harness = Harness(converter: converter)
        harness.type(keys)
        harness.press(.space)
        #expect(harness.marked.segments.map(\.text) == [keys])
    }

    @Test("R-28: 打ったとおりに入れた文字は，変換から Esc で戻っても，もう一度 Space を押しても変わらない",
          arguments: literals, [CandidatePresentation.automatic, .list])
    func escapeKeepsTypedLiteral(keys: String, presentation: CandidatePresentation) {
        let harness = recasingHarness(keys, presentation)
        harness.type(keys)
        harness.press(.space)
        // 候補を動かしたあとの Esc は 1 番目の候補に戻り，もう一度押すと読みに戻る
        harness.press(.space)
        harness.press(.escape)
        #expect(harness.marked.text == keys)
        harness.press(.escape)
        #expect(harness.lattice == nil && harness.panel == nil)
        harness.settle()
        #expect(harness.marked.text == keys)
        harness.press(.space)
        #expect(harness.marked.text == keys)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    @Test("R-28: 打ったとおりに入れた文字の 2 番目からは，ほかの書き方を選べる", arguments: literals)
    func literalKeepsAlternatives(keys: String) {
        let harness = recasingHarness(keys, .list)
        harness.type(keys)
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == keys)
        #expect(harness.panel?.entries.dropFirst().contains { $0.text == keys.uppercased() } == true)
        harness.press(.space)
        #expect(harness.marked.text != keys)
    }

    @Test("R-28: アドレスのあとに日本語を続けたら，全体を今までどおり変換する")
    func literalFollowedByJapanese() {
        let reading = "www.example.com、きく"
        let converter = FakeConverter([reading: [("WWW.example.com、聞く", nil)]])
        let harness = Harness(converter: converter)
        harness.type("www.example.com,kiku")
        harness.press(.space)
        #expect(harness.marked.text == "WWW.example.com、聞く")
    }

    @Test("R-28: アドレスの形になるまでは日本語のまま．「名前@場所」や，途中で消した並びはアドレスにしない")
    func typedAddressStaysJapanese() {
        let harness = harness()
        harness.type("tanaka@toukyou")
        #expect(harness.marked.text == "たなか＠とうきょう")
        harness.press(.escape)
        harness.press(.escape)
        harness.type("tanaka@example.x")
        harness.press(.delete)
        harness.type("com")
        #expect(harness.marked.text != "tanaka@example.com")
    }

    @Test("R-28: 数字が全角なら，ピリオドとカンマも全角")
    func fullwidthSeparators() {
        let harness = harness { $0.numberWidth = .fullwidth }
        harness.type("3.14,1")
        #expect(harness.marked.text == "３．１４，１")
    }

    @Test("R-28: 英数字のあとの「-」はハイフン．かなのあとは長音のまま", arguments: [
        ("3-4", "3-4"), ("A-1", "A-1"), ("100-0001", "100-0001"), ("ra-", "らー"), ("ba-jonn", "ばーじょん"), ("A-ka", "A-か"),
    ])
    func hyphenAfterAlphanumerics(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-28: 全角の数字のあとの「-」は全角のハイフン")
    func fullwidthHyphen() {
        let harness = harness { $0.numberWidth = .fullwidth }
        harness.type("3-4")
        #expect(harness.marked.text == "３－４")
    }

    @Test("R-28: 読みの先頭の「-」は，数字が続けば符号にし，ほかの文字が続けば長音のまま", arguments: [
        ("-3", "-3"), ("-", "ー"), ("--", "ーー"), ("->", "→"), ("-a", "ーあ"), ("-12.5", "-12.5"),
    ])
    func leadingHyphen(keys: String, reading: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-28: 設定をオフにすると，今までどおり句読点と長音にする")
    func settingsOff() {
        let harness = harness {
            $0.numberSeparators = false
            $0.alphanumericHyphen = false
        }
        harness.type("3.14,-3-4")
        #expect(harness.marked.text == "3。14、ー3ー4")
        let leading = self.harness { $0.alphanumericHyphen = false }
        leading.type("-3")
        #expect(leading.marked.text == "ー3")
    }

    @Test("R-28: 「句読点で確定」がオンでも，数字のあとのピリオドとカンマでは確定しない")
    func separatorsDoNotCommit() {
        let harness = harness {
            $0.punctuationCommits = true
            $0.punctuation = .commaPeriod
        }
        harness.type("3.14")
        #expect(harness.committed.isEmpty)
        #expect(harness.marked.text == "3.14")
        harness.type("ra.")
        #expect(harness.committed == "3.14ら．")
    }

    @Test("R-28: 小数の式も計算できる")
    func decimalCalculation() {
        let harness = Harness(converter: FakeConverter(), settings: DefaultSettings.settings,
                              wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
        harness.settings.current.liveConversionSkipLength = 0
        harness.type("1.5*2=")
        harness.settle()
        #expect(harness.marked.text == "3")
    }

    @Test("R-28: 変換している候補を確定しながら打ったアドレスも，打ったとおりに入れる")
    func typedAddressAfterConversion() {
        let harness = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]))
        harness.type("kana")
        harness.press(.space)
        harness.type("tanaka@example.com")
        #expect(harness.committed == "仮名")
        #expect(harness.marked.text == "tanaka@example.com")
    }
}
