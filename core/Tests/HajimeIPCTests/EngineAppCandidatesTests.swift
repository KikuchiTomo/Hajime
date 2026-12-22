import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 候補を自分で描くアプリ(TSF の UILess モード．フルスクリーンのゲームなど)では，こちらのウィンドウを出さず，候補の文字を状態に入れて渡す
@MainActor
@Suite("候補を自分で描くアプリ")
struct EngineAppCandidatesTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let sent = Box<[WireUiCommand]>([])
    private let settings: FakeSettings
    private let service: EngineService
    private let id: EngineService.ConnectionID
    private let session: UInt32
    private static let plain = WireModifiers(shift: false, control: false, alt: false)

    init() throws {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        initial.candidatePresentation = .list
        let settings = FakeSettings(initial)
        self.settings = settings
        let converter = FakeConverter(["きょう": [("今日", nil), ("京", nil), ("きょう", nil)]], clauses: ["きょう": [("今日", 3), ("京", 3)]])
        let sent = sent
        service = EngineService(makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows) },
                                settings: settings, ui: { sent.value.append($0) }, openSettings: { _ in })
        id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        self.session = session
    }

    private func press(_ key: WireKey, appDraws: Bool?) -> (state: WireSessionState?, committed: String) {
        let field = WireFieldContext(applicationId: "game.exe", isSecure: false, appDrawsCandidates: appDraws)
        let body = service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false), context: field)), from: id).body
        guard case .edit(_, let operations, let state) = body else { return (nil, "") }
        return (state, operations.map { if case .commit(let text) = $0 { text } else { "" } }.joined())
    }

    private func type(_ text: String, appDraws: Bool?) -> WireSessionState? {
        text.map { press(.character(text: String($0)), appDraws: appDraws).state }.last ?? nil
    }

    private var showsWindow: Bool {
        sent.value.contains {
            switch $0 {
            case .showCandidates, .showBranchMap, .showPrediction(.some, _), .showReading(.some, _), .showMode, .showNote: true
            default: false
            }
        }
    }

    @Test("変換した候補と選んでいる番号を状態に入れ，ウィンドウは出さない．確定したら候補を消す", arguments: [CandidatePresentation.list, .automatic])
    func passesCandidates(presentation: CandidatePresentation) throws {
        try settings.update { $0.candidatePresentation = presentation }
        _ = type("kyou", appDraws: true)
        let converted = press(.space, appDraws: true).state
        #expect(converted?.candidates?.texts.prefix(2) == ["今日", "京"])
        #expect(converted?.candidates?.selected == 0)
        #expect(press(.space, appDraws: true).state?.candidates?.selected == 1)
        let committed = press(.enter, appDraws: true)
        #expect(committed.committed == "京")
        #expect(committed.state?.candidates == nil)
        #expect(!showsWindow)
    }

    @Test("候補を描かないアプリでは，今までどおりウィンドウを出し，状態に候補を入れない", arguments: [nil, false])
    func ordinaryApplication(appDraws: Bool?) {
        _ = type("kyou", appDraws: appDraws)
        let converted = press(.space, appDraws: appDraws).state
        #expect(converted?.candidates == nil)
        #expect(sent.value.contains { if case .showCandidates = $0 { true } else { false } })
    }

    @Test("途中で描くアプリに変わったら，もう出しているウィンドウを消す")
    func hidesOpenWindow() {
        _ = type("kyou", appDraws: false)
        _ = press(.space, appDraws: false)
        sent.value = []
        #expect(press(.space, appDraws: true).state?.candidates?.texts.isEmpty == false)
        #expect(sent.value.contains(.hide))
        #expect(!showsWindow)
    }

    @Test("候補を描くと宣言したスレッドでは，入力先を移したときのモードの表示も出さない", arguments: [(UInt32(4), false), (0, true)])
    func modeIndicator(activeFlags: UInt32, shows: Bool) throws {
        // 既定は OS で違う(macOS はオフ)ので，出す設定にする
        try settings.update { $0.showsModeIndicator = true }
        let target = WireTargetInfo(hasContext: true, keyboardDisabled: false, emptyContext: false, activeFlags: activeFlags)
        _ = service.handle(WireRequest(id: 4, body: .activate(session: session, context: WireFieldContext(applicationId: "game.exe", isSecure: false, target: target))), from: id)
        _ = press(.hankakuZenkaku, appDraws: nil)
        #expect(showsWindow == shows)
    }
}
