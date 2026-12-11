import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 入力中の読みの表示(R-31)を，エンジンが候補ウィンドウに送る
@MainActor
@Suite("読みのウィンドウを候補ウィンドウに送る")
struct EngineReadingWindowTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let sent = Box<[WireUiCommand]>([])
    private let service: EngineService
    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let caret = WireRect(x: 60, y: 20, width: 1, height: 16)
    private static let composition = WireRect(x: 10, y: 20, width: 50, height: 16)

    init() {
        var initial = DefaultSettings.settings
        initial.showsReadingWindow = true
        initial.typoCorrection = .off
        initial.misreadings = false
        let settings = FakeSettings(initial)
        let converter = FakeConverter(["へんかん": [("変換", nil)]])
        let sent = sent
        service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows) },
            settings: settings, ui: { sent.value.append($0) }, openSettings: { _ in })
    }

    private var readings: [String?] {
        sent.value.compactMap { command -> String?? in
            if case .showReading(let reading, _) = command { .some(reading) } else { nil }
        }
    }

    private func open() throws -> (EngineService.ConnectionID, UInt32) {
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return (id, session)
    }

    private func type(_ text: String, session: UInt32, from id: EngineService.ConnectionID) {
        let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: Self.caret)
        for character in text {
            _ = service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: .character(text: String(character)), modifiers: Self.plain,
                                                                                               isKeypad: false), context: field)), from: id)
        }
    }

    @Test("変換して見せているあいだは読みを送り，セッションを閉じたら消す(読みのウィンドウは候補のウィンドウを消す指示では消えない)")
    func sendsAndHidesOnClose() throws {
        let (id, session) = try open()
        type("henkann", session: session, from: id)
        #expect(readings.last == .some("へんかん"))
        sent.value = []
        _ = service.handle(WireRequest(id: 5, body: .closeSession(session: session)), from: id)
        #expect(sent.value.contains(.showReading(reading: nil, anchor: nil)))
    }

    @Test("アプリが落ちて接続が切れたときも，出していた読みのウィンドウを消す")
    func disconnectHides() throws {
        let (id, session) = try open()
        type("henkann", session: session, from: id)
        sent.value = []
        service.disconnect(id)
        #expect(sent.value.contains(.showReading(reading: nil, anchor: nil)))
    }

    @Test("確定して読みを消したあとは，セッションを閉じても消す指示を重ねて送らない")
    func noRedundantHide() throws {
        let (id, session) = try open()
        type("henkann", session: session, from: id)
        let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: Self.caret)
        _ = service.handle(WireRequest(id: 4, body: .key(session: session, input: WireKeyInput(key: .enter, modifiers: Self.plain, isKeypad: false),
                                                         context: field)), from: id)
        #expect(readings.last == .some(nil))
        sent.value = []
        _ = service.handle(WireRequest(id: 5, body: .closeSession(session: session)), from: id)
        #expect(readings.isEmpty)
    }
}
