import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// パスワードなどの秘密の入力欄．変換・学習・使い方の記録・候補の表示・打ち間違いの見直し・文脈の読み取りのどれも行わず，キーをそのままアプリに渡す
@MainActor
@Suite("秘密の入力欄")
struct SecureFieldScenarioTests {
    /// 記録した回数を数えるもの
    @MainActor
    private final class CountingUsage: UsageRecording {
        private(set) var events: [UsageEvent] = []
        func record(_ event: UsageEvent) { events.append(event) }
    }

    private static let secure = InputContext(isSecure: true)

    /// 「きょう｜あめ」の 2 つの文節に分けて変換する変換器．「kyouame」の打ち間違いの訂正も持つ
    private static func converter() -> FakeConverter {
        let converter = FakeConverter(["きょうあめ": [("今日雨", nil)], "きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil), ("飴", nil)]])
        converter.predictionTexts["きょう"] = ["今日は"]
        return converter
    }

    @Test("打ったキーはすべてアプリに渡り，何も出さず，変換も学習も記録もしない",
          arguments: [InputStyle.romaji, .english, .englishAuto, .kana])
    func passesEveryKey(style: InputStyle) {
        var settings = DefaultSettings.settings
        settings.inputStyle = style
        settings.suggestionDisplay = .always
        settings.showsReadingWindow = true
        let converter = Self.converter()
        let usage = CountingUsage()
        let harness = Harness(converter: converter, settings: settings, calendar: FakeCalendar(), usage: usage)
        harness.context = InputContext(isSecure: true, precedingText: "秘密")
        let keys: [(KeyEvent.Key, KeyEvent.Modifiers)] = "kyou1!".map { (.character($0), []) }
            + [(.space, []), (.space, []), (.enter, []), (.backspace, []), (.escape, []), (.tab, []), (.left, []), (.yen, []), (.function(6), []),
               (.character("e"), [.control, .option]), (.character("z"), .control), (.space, .option), (.henkan, []), (.eisu, []), (.kana, [])]
        for (key, modifiers) in keys {
            harness.press(key, modifiers)
            #expect(harness.lastResult == .passThrough)
        }
        harness.settle()
        #expect(harness.committed.isEmpty)
        #expect(harness.marked.isEmpty)
        #expect(harness.panel == nil && harness.lattice == nil && harness.palette == nil)
        #expect(harness.note == nil && harness.prediction == nil && harness.reading == nil)
        #expect(converter.requests.isEmpty)
        #expect(converter.committed.isEmpty)
        #expect(converter.leftContext == nil)
        #expect(usage.events.isEmpty)
        #expect(harness.corrections.ledger.records.isEmpty)
        #expect(harness.session.mode == .japanese)
        // 打鍵のあとの処理(止まったときの変換，打ち間違いの見直し，予測，前もって求める変換)も予約しない
        #expect(!harness.session.awaitsSettle && !harness.session.awaitsReview && !harness.session.awaitsPrediction)
        #expect(!harness.session.awaitsConversion && !harness.session.awaitsDeferredConversion)
        #expect(harness.session.correctionRequest == nil && harness.session.prefetchRequest == nil)
        #expect(harness.session.conversionCorrectionRequest == nil && harness.session.lateCorrectionRequest == nil)
    }

    @Test("組み立て中に秘密の欄に変わったら，見えているとおりに入れて終え，学習も記録もしない．そのあとのキーは何もせずアプリに渡す",
          arguments: [false, true])
    func leavesComposition(converting: Bool) {
        let converter = Self.converter()
        let usage = CountingUsage()
        let harness = Harness(converter: converter, calendar: FakeCalendar(), usage: usage)
        harness.type("kyou")
        harness.press(.space, .option)
        harness.type("ame")
        if converting {
            // 「雨」を「飴」に選び直したところ(確定すれば，学習と直した変換の記録に残る)
            harness.press(.space)
            harness.press(.right)
            harness.press(.space)
            #expect(harness.marked.text == "今日飴")
        }
        let shown = harness.marked.text
        let recorded = usage.events
        harness.context = Self.secure
        harness.press(.character("p"))
        #expect(!harness.lastResult.handled)
        #expect(harness.committed == shown)
        #expect(harness.marked.isEmpty)
        #expect(harness.panel == nil && harness.lattice == nil && harness.prediction == nil)
        #expect(!harness.session.isComposing)
        #expect(converter.committed.isEmpty)
        #expect(!converter.learningSuspended)
        #expect(usage.events == recorded)
        #expect(harness.corrections.ledger.records.isEmpty)
        harness.press(.character("w"))
        #expect(harness.lastResult == .passThrough)
        #expect(harness.committed == shown)
    }

    @Test("英字入力の英字も，見えているとおりに入れて終え，学習しない", arguments: [InputStyle.english, .englishAuto])
    func leavesEnglishInput(style: InputStyle) {
        var settings = DefaultSettings.settings
        settings.inputStyle = style
        let converter = Self.converter()
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyou")
        let shown = harness.marked.text
        #expect(!shown.isEmpty)
        harness.context = Self.secure
        harness.press(.character("p"))
        #expect(harness.lastResult.handled == false)
        #expect(harness.committed == shown)
        #expect(!harness.session.isComposing)
        #expect(!converter.learningSuspended)
        #expect(converter.committed.isEmpty || converter.suspendCount > 0)
    }

    @Test("秘密の欄に変わる前の確定は，秘密の欄を出たあとに取り消せない")
    func forgetsUndoableCommit() {
        let harness = Harness(converter: Self.converter())
        harness.type("kyou")
        harness.press(.enter)
        #expect(harness.session.hasUndoableCommit)
        harness.context = Self.secure
        harness.press(.character("p"))
        #expect(!harness.session.hasUndoableCommit)
    }

    @Test("再変換・候補のマウスの操作も，秘密の欄では何もしない")
    func ignoresOtherOperations() {
        let converter = Self.converter()
        let harness = Harness(converter: converter)
        #expect(harness.session.reconvert("今日", reading: "きょう", context: Self.secure).isEmpty)
        #expect(harness.session.choose(.entry(0), context: Self.secure).isEmpty)
        #expect(!harness.session.isComposing)
        #expect(converter.requests.isEmpty)
    }

    @Test("パレットを開いたまま秘密の欄に変わったら閉じ，キーを探す欄に入れずアプリに渡す")
    func closesPalette() {
        let usage = FakePaletteUsageStore()
        let before = usage.usage
        let harness = Harness(palette: { _ in
            PaletteServices(catalog: FakePaletteCatalog(PaletteScenarioTests.table), usage: usage, now: { Date(timeIntervalSince1970: 1_800_000_000) },
                            showsSelectionInClient: true)
        })
        harness.press(.character("e"), [.control, .option])
        #expect(harness.palette != nil)
        harness.context = Self.secure
        harness.press(.enter)
        #expect(!harness.lastResult.handled)
        #expect(harness.palette == nil)
        #expect(harness.marked.isEmpty)
        #expect(harness.committed.isEmpty)
        #expect(!harness.session.isPaletteOpen)
        #expect(usage.usage == before)
        // ウィンドウを押す操作が遅れて届いても，入れない
        #expect(harness.session.palette(.cell(.init(row: 0, column: 0)), context: Self.secure).isEmpty)
    }

    @Test("秘密の欄を出たら，ふつうに変換できる")
    func worksAfterLeaving() {
        let harness = Harness(converter: Self.converter())
        harness.context = Self.secure
        harness.type("pass")
        harness.press(.enter)
        harness.context = InputContext()
        harness.type("kyou")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "今日")
    }
}
