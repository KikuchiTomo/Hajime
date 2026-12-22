import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 組み立て中の文字を，入力欄の側が終わらせたとき(InputSession.abandon)
@Suite("入力欄の側が組み立てを終わらせたときの学習")
@MainActor
struct AbandonScenarioTests {
    private func converting() -> Harness {
        let harness = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]))
        harness.type("kana")
        harness.press(.space)
        #expect(harness.marked.text == "仮名")
        return harness
    }

    @Test("変換中に，アプリが欄を空にしたか，残った文字を読めなければ，学習しない", arguments: ["", "仮", "仮名です"])
    func clearedText(remaining: String) {
        let harness = converting()
        _ = harness.session.abandon(shown: remaining)
        #expect(!harness.session.isComposing)
        // 学習した語が無いので，取り消すものも無い
        #expect(!harness.converter.forgetLastCommit())
    }

    @Test("変換中の文字が見えていたとおりに残ったら，学習する")
    func remainingText() {
        let harness = converting()
        _ = harness.session.abandon(shown: "仮名")
        #expect(!harness.session.isComposing)
        #expect(harness.converter.forgetLastCommit())
    }

    @Test("学習しないのは終わらせた 1 回だけで，次の入力からはまた学習する")
    func nextInputLearns() {
        let harness = converting()
        _ = harness.session.abandon(shown: "")
        harness.type("kana")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.converter.forgetLastCommit())
    }
}
