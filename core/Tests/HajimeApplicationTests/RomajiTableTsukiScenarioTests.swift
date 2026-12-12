import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("ローマ字の表のプリセット 月配列(入力の流れ)")
struct RomajiTableTsukiScenarioTests {
    private func harness(_ converter: FakeConverter = FakeConverter(), change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.romajiTable = .tsuki
        settings.liveConversion = false
        settings.candidatePresentation = .list
        change(&settings)
        return Harness(converter: converter, lexicon: FakeLexicon(), settings: settings)
    }

    @Test("R-05: 打って，Space で変換し，Esc で戻し，Backspace で消し，Enter で確定する")
    func flow() {
        // 「が」(s l)「っ」(n)「こ」(w)「う」(j)
        let harness = harness(FakeConverter(["がっこう": [("学校", nil), ("がっこう", nil)]]))
        harness.type("slnwj")
        #expect(harness.marked.text == "がっこう")
        harness.press(.space)
        #expect(harness.marked.text == "学校")
        harness.press(.escape)
        #expect(harness.marked.text == "がっこう")
        harness.press(.backspace)
        #expect(harness.marked.text == "がっこ")
        harness.press(.enter)
        #expect(harness.committed == "がっこ")
    }

    @Test("R-05: 記号のキー(@ ; : / _)も表の行で読み，句読点は設定の文字にする．シフトのあとの「,」「.」は表の行で読む")
    func symbols() {
        let harness = harness { $0.punctuation = .commaPeriod }
        harness.type("@;:a/_")
        #expect(harness.marked.text == "ちきれぱ・")
        harness.type("d,d.")
        #expect(harness.marked.text == "ちきれぱ・ねー")
        harness.type(",.")
        #expect(harness.marked.text == "ちきれぱ・ねー，．")
    }
}
