import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 日本語と英数字のあいだに空白を入れる設定で，打つ・変換・取り消し・確定の流れを確かめる
@MainActor
@Suite("確定するときに入れる空白")
struct AlphanumericSpacingScenarioTests {
    private func harness(_ spacing: AlphanumericSpacing = .letters, live: Bool = false, _ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.liveConversion = live
        settings.alphanumericSpacing = spacing
        change(&settings)
        let converter = FakeConverter(["きょうはGoogleで": [("今日はGoogleで", nil)], "きょうは": [("今日は", nil)], "で": [("で", nil)], "ひと": [("人", nil)],
                                       "てぃーしゃつ": [("Tシャツ", nil)]])
        return Harness(converter: converter, lexicon: FakeLexicon(words: ["google"]), settings: settings)
    }

    private func type(_ harness: Harness) {
        harness.type("kyouha")
        harness.press(.character("G"), .shift)
        harness.type("oogle")
    }

    @Test("英単語を含む文を確定すると，英単語の前に空白が入る．打っているあいだは見せない", arguments: [false, true])
    func commit(live: Bool) {
        let harness = harness(live: live)
        type(harness)
        harness.settle()
        #expect(!harness.marked.text.contains(" "))
        harness.press(.enter)
        #expect(harness.committed.hasSuffix(" Google"))
        #expect(harness.committed.filter { $0 == " " }.count == 1)
    }

    @Test("続けて確定した文字とのあいだにも入る．既定(オフ)では何も入らない", arguments: [AlphanumericSpacing.letters, .off])
    func nextCommit(spacing: AlphanumericSpacing) {
        let harness = harness(spacing)
        harness.context.precedingText = "Google"
        harness.type("de")
        harness.press(.enter)
        #expect(harness.committed == (spacing == .off ? "で" : " で"))
        harness.context.precedingText = "Google" + harness.committed
        harness.type("de")
        harness.press(.enter)
        #expect(harness.committed == (spacing == .off ? "でで" : " でで"))
    }

    @Test("確定の取り消しは，入れた空白ごと戻す．戻したあとに確定し直しても，空白は 1 つ")
    func undo() {
        let harness = harness()
        harness.context.precedingText = "Google"
        harness.type("kyouha")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == " 今日は")
        harness.context.precedingText = "Google" + harness.committed
        harness.press(.backspace, .control)
        #expect(harness.committed.isEmpty)
        #expect(harness.marked.text == "今日は")
        harness.context.precedingText = nil
        harness.press(.enter)
        #expect(harness.committed == " 今日は")
    }

    @Test("変換して Esc・Backspace で戻しても，打っていない空白は残らない")
    func escape() {
        let harness = harness()
        harness.context.precedingText = "Google"
        harness.type("kyouha")
        harness.press(.space)
        harness.press(.escape)
        harness.press(.backspace)
        #expect(!harness.marked.text.contains(" "))
        harness.press(.escape)
        #expect(harness.marked.isEmpty)
        #expect(harness.committed.isEmpty)
    }

    @Test("ターミナルでは入れない．再変換をやめたときは元の文字のまま")
    func exceptions() {
        let terminal = harness { $0.terminalCommands = false }
        terminal.context.profile = .terminal
        terminal.context.precedingText = "echo"
        terminal.type("kyouha")
        terminal.press(.enter)
        #expect(!terminal.committed.contains(" "))
        let other = harness()
        #expect(!other.session.reconvert("Googleで", reading: "で", context: InputContext()).isEmpty)
        other.press(.escape)
        other.press(.escape)
        #expect(!other.committed.contains(" "))
    }
}
