import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 「次の入力」を持つ綴りがあると，ローマ字の表は表だけで決める表(RomajiTable.Resolution.tableDriven)になる．
/// 標準の綴りの読みは変わらず，標準の綴りを前提にする機能(打ち間違いの見直し・nn のあとの母音の読み分け)は働かない
@MainActor
@Suite("ローマ字の表の「次の入力」(入力の流れ)")
struct RomajiTableResolutionScenarioTests {
    private func harness(_ converter: FakeConverter = FakeConverter(), rules: [RomajiRule]) -> Harness {
        var settings = DefaultSettings.settings
        settings.customRomaji = rules
        return Harness(converter: converter, settings: settings)
    }

    /// 標準にもある行を「次の入力」付きで足す．読みは変わらず，表の持ち方だけが変わる
    private static let nextRule = RomajiRule(keys: "tt", kana: "っ", next: "t")

    @Test("R-05: 「次の入力」を持つ綴りを足しても，標準の綴りは同じ読みになる", arguments: [
        ("kittekudasai", "きってください"), ("konnnitiha", "こんにちは"), ("kissatende", "きっさてんで"), ("matcha", "まっちゃ"),
    ])
    func standardSpellings(keys: String, reading: String) {
        let harness = harness(rules: [Self.nextRule])
        harness.type(keys)
        #expect(harness.marked.text == reading)
    }

    @Test("R-05: 「次の入力」を持つ綴りで読みを組み立てる(kz → かん，vv → っ と打ちかけの k)")
    func customNext() {
        let harness = harness(rules: [RomajiRule(keys: "vv", kana: "っ", next: "k"), RomajiRule(keys: "kz", kana: "かん")])
        harness.type("gavvoukz")
        #expect(harness.marked.text == "がっこうかん")
    }

    @Test("R-02: 表だけで決める表では，打ち間違いを見直さない(標準の綴りでキーを読み直せないため)")
    func noReadingCorrection() {
        func converter() -> FakeConverter {
            let converter = FakeConverter()
            converter.corrections["arigatoou"] = [ReadingCorrection(keys: "arigatoou", reading: "アリガトオウ", score: -40, cost: 0)]
            converter.corrections["arigatou"] = [ReadingCorrection(keys: "arigatou", reading: "アリガトウ", score: -1, cost: 0)]
            return converter
        }
        let legacy = harness(converter(), rules: [RomajiRule(keys: "wyi", kana: "ゐ")])
        legacy.type("arigatoou")
        legacy.settle()
        #expect(legacy.marked.text == "ありがとう")

        let tableDriven = harness(converter(), rules: [Self.nextRule])
        tableDriven.type("arigatoou")
        tableDriven.settle()
        #expect(tableDriven.marked.text == "ありがとおう")
    }

    @Test("R-02: 表だけで決める表では，nn のあとの母音を読み分けない(nn は ん，続く母音は あ行)")
    func noNasalReading() {
        let converter = FakeConverter(["おんな": [("女", nil)], "おんあ": [("温亜", nil)]])
        converter.scores = ["おんな": -10, "おんあ": -30]
        let harness = harness(converter, rules: [Self.nextRule])
        harness.type("onna")
        #expect(harness.marked.text == "温亜")
        harness.press(.enter)
        harness.type("onnna")
        #expect(harness.marked.text == "女")
    }
}
