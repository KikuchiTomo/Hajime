import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 単位・進数・色の値の変換と，カタカナの読みから引く英語の表記を，打つ・変換・取り消し・確定の流れで確かめる
@MainActor
@Suite("値の変換と英語の表記")
struct ValueConversionScenarioTests {
    private func harness(valueConversion: Bool = true, live: Bool = false) -> Harness {
        var settings = DefaultSettings.settings
        settings.valueConversion = valueConversion
        settings.liveConversion = live
        settings.candidatePresentation = .list
        let converter = FakeConverter(["10いんち": [("10インチ", nil)], "ちーむず": [("チームズ", nil), ("地ー無図", nil)]])
        let terms = FakeEnglishTermProvider(text: "Teams\tちーむず")
        return Harness(converter: converter, settings: settings, wrap: { base, store in
            SupplementedConverter(base, settings: store, calendar: FakeCalendar(), englishTerms: EnglishTerms(bundled: terms, settings: store))
        })
    }

    @Test("単位の候補は，変換したときの一覧に出し，第 1 候補は変えない．既定(オフ)では出さない", arguments: [true, false])
    func unit(isOn: Bool) {
        let harness = harness(valueConversion: isOn)
        harness.type("10inti")
        harness.press(.space)
        #expect(harness.marked.text == "10インチ")
        #expect(harness.panel?.entries.contains { $0.text == "25.4cm" } == isOn)
    }

    @Test("色の値と 16 進数は，日本語のモードのまま打ったとおりに入る．続けて日本語を打てる", arguments: [("#ff8800", false), ("#FF8800", true), ("0xff", false), ("#ffffff", true)])
    func typedCode(keys: String, live: Bool) {
        let harness = harness(live: live)
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == keys)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    @Test("色の値を変換すると rgb の候補が出る．Esc で戻すと打ったまま")
    func convertsColor() {
        let harness = harness()
        harness.type("#ff8800")
        harness.press(.space)
        #expect(harness.marked.text == "#ff8800")
        #expect(harness.panel?.entries.contains { $0.text == "rgb(255, 136, 0)" } == true)
        harness.press(.escape)
        #expect(harness.marked.text == "#ff8800")
        harness.press(.enter)
        #expect(harness.committed == "#ff8800")
    }

    @Test("設定がオフ(既定)なら，打ったとおりに入るが，書き換えた候補は出さない")
    func offKeepsLiteralWithoutCandidates() {
        let harness = harness(valueConversion: false)
        harness.type("#ff8800")
        harness.press(.space)
        #expect(harness.marked.text == "#ff8800")
        #expect(harness.panel?.entries.contains { $0.text == "rgb(255, 136, 0)" } != true)
    }

    @Test("カタカナで読む名前は，英語の表記を 2 番目の候補に出す．第 1 候補はカタカナのまま")
    func names() {
        let harness = harness()
        harness.type("chi-muzu")
        harness.press(.space)
        #expect(harness.marked.text == "チームズ")
        #expect(harness.panel?.entries.map(\.text).prefix(2) == ["チームズ", "Teams"])
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "Teams")
    }
}
