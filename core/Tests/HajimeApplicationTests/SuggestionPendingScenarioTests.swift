import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 子音を打ちかけているあいだの入力中の候補のウィンドウ．ウィンドウは消さず(打つたびに出し直さず)，出している候補は打ちかけより前のかなに対するものとして，
/// Tab・↓・番号キーで選べる．選んで確定しても，打ちかけの子音は消さずに後ろに残る
@Suite("子音を打ちかけているあいだの入力中の候補")
@MainActor
struct SuggestionPendingScenarioTests {
    private static func harness() -> Harness {
        var settings = DefaultSettings.settings
        settings.suggestionDisplay = .always
        settings.predictionDisplay = .off
        let converter = FakeConverter(["えぴ": [("エピ", nil), ("絵ピ", nil), ("epi", nil)], "きょう": [("今日", nil), ("京", nil), ("教", nil)], "ちょ": [("蝶", nil), ("調", nil)], "ゆん": [("湯ん", nil), ("悠ん", nil)], "ゆ": [("湯", nil), ("由", nil)]])
        return Harness(converter: converter, settings: settings)
    }

    @Test("打ちかけの子音を足しても，ウィンドウは消さず出し直さない(同じ候補のまま)")
    func panelStaysUnchanged() {
        let harness = Self.harness()
        harness.type("epi")
        let before = harness.panel
        #expect(before?.entries.map(\.text) == ["エピ", "絵ピ", "epi"])
        harness.press(.character("s"))
        #expect(harness.panel == before)
        harness.press(.character("y"))
        #expect(harness.panel == before)
    }

    @Test("Tab で選び始めると，打ちかけより前のかなを候補で選び，打ちかけの子音は後ろに残る")
    func tabSelectsKeepingPending() {
        let harness = Self.harness()
        harness.type("epis")
        harness.press(.tab)
        #expect(harness.marked.text == "エピs")
        #expect(harness.panel?.selectedEntry == 0)
        #expect(harness.committed.isEmpty)
    }

    @Test("↓ で選んで Enter で確定すると，選んだ候補だけが確定し，打ちかけの子音は組み立て中の文字に残る")
    func enterCommitsCandidateAndKeepsPending() {
        let harness = Self.harness()
        harness.type("epis")
        harness.press(.down)
        harness.press(.down)
        #expect(harness.marked.text == "絵ピs")
        harness.press(.enter)
        #expect(harness.committed == "絵ピ")
        #expect(harness.marked.text == "s")
        #expect(harness.panel == nil)
        // 続けて母音を打てば，続きのかなになる
        harness.press(.character("a"))
        #expect(harness.marked.text == "さ")
    }

    @Test("↓ で選んでから続けて母音を打つと，選んだ候補を確定し，打ちかけと母音で続きのかなになる(打った文字は 1 つも失われない)")
    func typingAfterSelectionContinuesKana() {
        let harness = Self.harness()
        harness.type("epis")
        harness.press(.down)
        harness.press(.character("a"))
        #expect(harness.committed == "エピ")
        #expect(harness.marked.text == "さ")
    }

    @Test("選んでいるときの番号キーは，その候補を確定し，打ちかけの子音は残す")
    func numberKeySelectsKeepingPending() {
        let harness = Self.harness()
        harness.type("kyouh")
        #expect(harness.panel?.entries.map(\.text) == ["今日", "京", "教"])
        harness.press(.down)
        harness.press(.character("2"))
        #expect(harness.committed == "京")
        #expect(harness.marked.text == "h")
    }

    @Test("選んでいる途中で Esc を押すと，打ちかけを含めた入力中の読みに戻る")
    func escapeReturnsToComposing() {
        let harness = Self.harness()
        harness.type("epis")
        harness.press(.down)
        harness.press(.escape)
        #expect(harness.marked.text.hasSuffix("s"))
        #expect(harness.committed.isEmpty)
        harness.press(.character("u"))
        #expect(harness.marked.text.hasSuffix("す"))
    }

    @Test("打ちかけが無いときの選び方は今までどおりで，読み全体を確定する")
    func withoutPendingCommitsWhole() {
        let harness = Self.harness()
        harness.type("epi")
        harness.press(.down)
        harness.press(.enter)
        #expect(harness.committed == "エピ")
        #expect(harness.marked.isEmpty)
    }

    @Test("促音でかなが増えても窓は消さず出し直さない．選ぶと，候補の読みのあとの促音と打ちかけが残り，続けて打つと続きのかなになる")
    func geminateKeepsPanel() {
        let harness = Self.harness()
        harness.type("chot")
        let before = harness.panel
        #expect(before?.entries.map(\.text) == ["蝶", "調"])
        harness.press(.character("t"))
        #expect(harness.panel == before)
        harness.press(.down)
        #expect(harness.marked.text == "蝶っt")
        harness.press(.character("o"))
        #expect(harness.committed == "蝶")
        #expect(harness.marked.text == "っと")
    }

    @Test("「ん」のあとに y を打って読みが短くなっても，窓は消さずに短い読みの候補に替える")
    func shrinkingReadingReplacesPanel() {
        let harness = Self.harness()
        harness.type("yun")
        #expect(harness.panel?.entries.map(\.text) == ["湯ん", "悠ん"])
        harness.press(.character("y"))
        #expect(harness.panel?.entries.map(\.text) == ["湯", "由"])
        harness.press(.down)
        #expect(harness.marked.text == "湯ny")
    }

    @Test("↓ で選んでいるときに候補の行を押すと，その候補を確定し，打ちかけの子音は残す")
    func clickSelectsKeepingPending() {
        let harness = Self.harness()
        harness.type("kyouh")
        harness.press(.down)
        harness.click(.entry(1))
        #expect(harness.committed == "京")
        #expect(harness.marked.text == "h")
        harness.press(.character("a"))
        #expect(harness.marked.text == "は")
    }
}
