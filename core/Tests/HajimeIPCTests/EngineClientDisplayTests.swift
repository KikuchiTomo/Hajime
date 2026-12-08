import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

@MainActor
@Suite("候補を手元側が出すセッション(Linux の Fcitx 5 のアドオン)")
struct EngineClientDisplayTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let window = Box<[WireUiCommand]>([])
    private let client = Box<[WireUiCommand]>([])
    private let service: EngineService

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        let settings = FakeSettings(initial)
        let converter = FakeConverter(["かな": [("仮名", nil), ("かな", nil)]])
        let window = window
        let client = client
        let make = { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) }
        service = EngineService(makeSession: make, settings: settings, ui: { window.value.append($0) }, openSettings: { _ in },
                                clientDisplay: EngineService.ClientDisplay(makeSession: make, ui: { client.value.append($0) }))
    }

    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "org.example.editor", isSecure: false)

    private func greeted(isCandidateWindow: Bool = false) -> EngineService.ConnectionID {
        let id = service.connect(isCandidateWindow: isCandidateWindow)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    private func open(_ body: WireRequestBody, from id: EngineService.ConnectionID) throws -> UInt32 {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: body), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return session
    }

    private func press(_ key: WireKey, session: UInt32, from id: EngineService.ConnectionID) -> WireResponseBody {
        service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false), context: Self.field)), from: id).body
    }

    private func convert(session: UInt32, from id: EngineService.ConnectionID) {
        for character in "kana" { _ = press(.character(text: String(character)), session: session, from: id) }
        _ = press(.space, session: session, from: id)
        _ = press(.space, session: session, from: id)
    }

    private static func showsCandidates(_ commands: [WireUiCommand]) -> Bool {
        commands.contains {
            switch $0 {
            case .showCandidates, .showBranchMap: true
            default: false
            }
        }
    }

    @Test("候補の指示は，手元側が出すセッションでは手元側の口に，ほかのセッションでは候補ウィンドウに送る")
    func routesByDisplay() throws {
        let id = greeted()
        let clientSession = try open(.openClientSession, from: id)
        convert(session: clientSession, from: id)
        #expect(Self.showsCandidates(client.value))
        #expect(!Self.showsCandidates(window.value))

        _ = service.handle(WireRequest(id: 4, body: .deactivate(session: clientSession)), from: id)
        #expect(client.value.last == .hide)
        client.value = []

        let windowSession = try open(.openSession, from: id)
        convert(session: windowSession, from: id)
        #expect(Self.showsCandidates(window.value))
        #expect(!Self.showsCandidates(client.value))
    }

    @Test("手元側が出すセッションの候補は，そのセッションを開いた接続から押して選べる．ほかの接続からは選べない")
    func choosesFromOwner() throws {
        let id = greeted()
        let session = try open(.openClientSession, from: id)
        convert(session: session, from: id)
        let other = greeted()
        #expect(service.handle(WireRequest(id: 5, body: .chooseCandidate(target: .alternative(index: 0))), from: other).body == .error(code: .malformed))
        #expect(service.handle(WireRequest(id: 6, body: .chooseCandidate(target: .alternative(index: 0))), from: id).body == .done)
    }

    @Test("候補ウィンドウに出すセッションの候補は，候補ウィンドウの接続からだけ選べる")
    func windowSessionAcceptsOnlyCandidateWindow() throws {
        let id = greeted()
        let session = try open(.openSession, from: id)
        convert(session: session, from: id)
        #expect(service.handle(WireRequest(id: 5, body: .chooseCandidate(target: .alternative(index: 0))), from: id).body == .error(code: .malformed))
        let candidateWindow = greeted(isCandidateWindow: true)
        #expect(service.handle(WireRequest(id: 6, body: .chooseCandidate(target: .alternative(index: 0))), from: candidateWindow).body == .done)
    }

    @Test("手元側の口を持たない作り(Windows)では，手元側が出すセッションを開けない")
    func refusesWithoutClientDisplay() {
        let settings = FakeSettings(DefaultSettings.settings)
        let plain = EngineService(makeSession: { InputSession(converter: FakeConverter([:]), lexicon: FakeLexicon(), settings: settings) },
                                  settings: settings, ui: { _ in }, openSettings: { _ in })
        let id = plain.connect()
        _ = plain.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        #expect(plain.handle(WireRequest(id: 2, body: .openClientSession), from: id).body == .error(code: .malformed))
    }
}
