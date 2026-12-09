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
}
