import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 入力中の読みの表示(R-31)．変換して見せている文字の読みを，入力位置の近くの小さなウィンドウにひらがなで出す
@Suite("読みのウィンドウ")
@MainActor
struct ReadingWindowScenarioTests {
    private static func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = DefaultSettings.settings
        settings.showsReadingWindow = true
        change(&settings)
        return settings
    }

    private static func converter() -> FakeConverter {
        FakeConverter(["へんかん": [("変換", nil), ("返還", nil)], "へんかんする": [("変換する", nil)], "これは": [("これは", nil)]])
    }

    @Test("既定では出さない")
    func offByDefault() {
        #expect(DefaultSettings.settings.showsReadingWindow == false)
        let harness = Harness(converter: Self.converter())
        harness.type("henkann")
        #expect(harness.marked.text == "変換")
        #expect(harness.reading == nil)
        #expect(!harness.lastResult.actions.contains { if case .showReading = $0 { true } else { false } })
        harness.press(.space)
        #expect(harness.reading == nil)
    }

    @Test("ライブ変換で変換して見せているあいだは，読みの全体を出す．かなになっていないローマ字も見えているとおりに含める")
    func showsWhileLiveConverting() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.type("henka")
        // まだ読みのまま見えているあいだは出さない
        #expect(harness.marked.text == "へんか")
        #expect(harness.reading == nil)
        harness.type("nn")
        #expect(harness.marked.text == "変換")
        #expect(harness.reading == "へんかん")
        harness.type("s")
        #expect(harness.marked.text == "変換s")
        #expect(harness.reading == "へんかんs")
        harness.type("uru")
        #expect(harness.reading == "へんかんする")
    }

    @Test("読みが変わらないあいだは送り直さず，変わったときだけ送る")
    func sendsOnlyChanges() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.type("henkann")
        #expect(harness.lastResult.actions.contains(.showReading("へんかん")))
        // 打鍵が止まっても，読みは同じなので送らない
        let settled = harness.session.settle(context: harness.context)
        #expect(!settled.contains { if case .showReading = $0 { true } else { false } })
    }

    @Test("見えている文字が読みそのもののとき(かなだけの文・ライブ変換がオフ)は出さない")
    func hidesWhenMarkedTextIsReading() {
        let kana = Harness(converter: Self.converter(), settings: Self.settings())
        kana.type("koreha")
        #expect(kana.marked.text == "これは")
        #expect(kana.reading == nil)
        let off = Harness(converter: Self.converter(), settings: Self.settings { $0.liveConversion = false })
        off.type("henkann")
        #expect(off.marked.text == "へんかん")
        #expect(off.reading == nil)
    }

    @Test("ライブ変換がオフでも，Space で変換したあと(分岐図・一覧)は読みの全体を出し，読みに戻すと消す",
          arguments: [CandidatePresentation.automatic, .list])
    func showsWhileConverting(presentation: CandidatePresentation) {
        let harness = Harness(converter: Self.converter(), settings: Self.settings {
            $0.liveConversion = false
            $0.candidatePresentation = presentation
        })
        harness.type("henkann")
        #expect(harness.reading == nil)
        harness.press(.space)
        #expect(harness.marked.text == "変換")
        #expect(harness.reading == "へんかん")
        // 候補を移っても読みは同じ
        harness.press(.space)
        #expect(harness.reading == "へんかん")
        // Esc で読みに戻す(選んでいる候補を戻してから，読みに戻る)
        for _ in 0..<3 where harness.marked.text != "へんかん" { harness.press(.escape) }
        #expect(harness.marked.text == "へんかん")
        #expect(harness.reading == nil)
    }

    @Test("確定したら消す")
    func hidesOnCommit() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.type("henkann")
        #expect(harness.reading == "へんかん")
        harness.press(.enter)
        #expect(harness.committed == "変換")
        #expect(harness.reading == nil)
        #expect(harness.lastResult.actions.contains(.showReading(nil)))
    }

    @Test("Esc で打った文字を消したとき，入力欄から外れたときも消す")
    func hidesOnCancelAndDeactivate() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.type("henkann")
        harness.press(.escape)
        harness.press(.escape)
        #expect(harness.marked.isEmpty)
        #expect(harness.reading == nil)
        harness.type("henkann")
        #expect(harness.reading == "へんかん")
        #expect(harness.session.deactivate().contains(.showReading(nil)))
    }

    @Test("英数のモードでは出さない．英数に切り替えたら消す")
    func hidesInDirectMode() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.type("henkann")
        #expect(harness.reading == "へんかん")
        harness.press(.eisu)
        #expect(harness.session.mode == .direct)
        #expect(harness.reading == nil)
        harness.type("henkann")
        #expect(harness.reading == nil)
    }

    @Test("IME を使わないアプリ(除外設定)では出さない")
    func hidesInDirectProfile() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.context = InputContext(profile: .direct)
        harness.type("henkann")
        #expect(harness.marked.isEmpty)
        #expect(harness.reading == nil)
    }

    @Test("打ち間違いを直して見せているときは，直したあとの読みを出す．Esc で打ったままに戻すと，打った読みにする")
    func showsCorrectedReading() {
        let converter = FakeConverter(["よいですね": [("良いですね", nil)], "ようですね": [("様ですね", nil)]])
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]
        let harness = Harness(converter: converter, settings: Self.settings())
        harness.type("youdesu")
        harness.settle()
        #expect(harness.marked.text == "よいです")
        harness.type("ne")
        #expect(harness.marked.text == "良いですね")
        #expect(harness.reading == "よいですね")
        harness.press(.escape)
        #expect(harness.marked.text == "様ですね")
        #expect(harness.reading == "ようですね")
    }

    @Test("あとから求めて出し直した表示で読みと違う文字になったときも出す(裏で求めた変換が届いたとき)")
    func showsWhenConversionArrives() {
        let harness = Harness(converter: Self.converter(), settings: Self.settings())
        harness.deferConversions()
        harness.type("henkann")
        if harness.marked.text == "へんかん" { #expect(harness.reading == nil) }
        harness.deliverConversions()
        #expect(harness.marked.text == "変換")
        #expect(harness.reading == "へんかん")
    }
}
