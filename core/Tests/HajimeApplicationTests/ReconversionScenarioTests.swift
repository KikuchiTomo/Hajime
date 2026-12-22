import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 読みを決めて返す(OS の機能の代わり)
@MainActor
private final class FakeTranscriber: ReadingTranscribing {
    let table: [String: String]
    init(_ table: [String: String]) { self.table = table }
    func reading(of text: String) -> String? { table[text] }
}

@Suite("再変換")
@MainActor
struct ReconversionScenarioTests {
    @Test("入力文字なしで再変換のキーを押すと，入力先の選んでいる文字を求める．組み立て中は効かない")
    func requestsSelection() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.handle(KeyEvent(.henkan), context: InputContext()).actions == [.requestReconversion])
        #expect(session.handle(KeyEvent(.character("r"), modifiers: [.control, .shift]), context: InputContext()).actions == [.requestReconversion])
        _ = session.handle(KeyEvent(.character("k")), context: InputContext())
        #expect(!session.handle(KeyEvent(.henkan), context: InputContext()).actions.contains(.requestReconversion))
    }

    @Test("選んでいる文字を読みに戻して変換し，選び直して確定する．Esc で元の文字に戻す")
    func reconvert() {
        let converter = FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]])
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = Harness(converter: converter, settings: settings)
        let actions = harness.session.reconvert("変換", transcriber: FakeTranscriber(["変換": "へんかん"]), context: InputContext())
        #expect(actions.contains { if case .showCandidates = $0 { true } else { false } })
        harness.click(.entry(1))
        #expect(harness.committed == "返還")

        let other = Harness(converter: converter, settings: settings)
        _ = other.session.reconvert("変換", reading: "へんかん", context: InputContext())
        other.press(.escape)
        #expect(other.committed == "変換")
    }

    @Test("入力メニューの「再変換」は，選んでいる文字を求める．組み立て中・秘密の欄・IME を使わないアプリでは何もしない")
    func menuRequestsSelection() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.requestReconversion(context: InputContext()) == [.requestReconversion])
        #expect(session.requestReconversion(context: InputContext(profile: .direct)).isEmpty)
        #expect(!session.requestReconversion(context: InputContext(isSecure: true)).contains(.requestReconversion))
        _ = session.handle(KeyEvent(.character("k")), context: InputContext())
        #expect(session.requestReconversion(context: InputContext()).isEmpty)
        #expect(session.isComposing)
    }

    @Test("英数のときも入力メニューから再変換できる．変換し直せたときだけ日本語にする")
    func menuInDirectMode() {
        let converter = FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]])
        let harness = Harness(converter: converter)
        harness.press(.eisu)
        #expect(harness.session.requestReconversion(context: InputContext()) == [.requestReconversion])
        #expect(harness.session.reconvert("変換", reading: "", context: InputContext()).isEmpty)
        #expect(harness.session.mode == .direct)
        let actions = harness.session.reconvert("変換", reading: "へんかん", context: InputContext())
        #expect(actions.first == .selectMode(.japanese))
        #expect(harness.session.mode == .japanese && harness.session.isComposing)
        // 候補を選ぶキーが効く
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "返還")
    }

    @Test("読みを渡されないとき(Linux)は，かなだけの文字に限り，その文字を読みにする")
    func kanaWithoutReading() {
        let harness = Harness(converter: FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil)]]))
        #expect(!harness.session.reconvert("キシャ", context: InputContext()).isEmpty)
        #expect(harness.session.isComposing)
        let kanji = Harness(converter: FakeConverter())
        #expect(kanji.session.reconvert("記者", context: InputContext()).isEmpty)
    }

    @Test("読みが求められない・かなでない・長すぎる・空のときは何もしない")
    func rejects() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.reconvert("変換", transcriber: FakeTranscriber([:]), context: InputContext()).isEmpty)
        #expect(session.reconvert("abc", reading: "abc", context: InputContext()).isEmpty)
        #expect(session.reconvert("", reading: "", context: InputContext()).isEmpty)
        let long = String(repeating: "あ", count: DefaultSettings.maximumReconversionLength + 1)
        #expect(session.reconvert(long, reading: long, context: InputContext()).isEmpty)
        // かなも漢字も無い文字は，読みがあっても変換し直さない(キーをアプリに渡す)
        for text in ["Google", "let x = 1", "123", "・", "A・B"] {
            #expect(session.reconvert(text, reading: "ぐーぐる", context: InputContext()).isEmpty)
        }
        #expect(!session.isComposing)
    }

    @Test("かなか漢字が 1 字でもあれば変換し直せる", arguments: ["漢", "佐々木", "あ", "カ", "ｶﾅ", "Tシャツ", "〆"])
    func reconvertible(text: String) {
        #expect(ReconvertibleText.contains(text))
    }
}
