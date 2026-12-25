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
    /// 手元側が候補ウィンドウと同じ画像を描くセッション(drawsWindow)を作った回数
    private let windowSessions = Box(0)
    private let service: EngineService

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        let settings = FakeSettings(initial)
        let converter = FakeConverter(["かな": [("仮名", nil), ("かな", nil)]])
        let window = window
        let client = client
        let windowSessions = windowSessions
        let make = { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) }
        let makeWindow = {
            windowSessions.value += 1
            return make()
        }
        service = EngineService(makeSession: make, settings: settings, ui: { window.value.append($0) }, openSettings: { _ in },
                                clientDisplay: EngineService.ClientDisplay(makeSession: make, makeWindowSession: makeWindow, ui: { client.value.append($0) }))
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

    @Test("候補の指示は，手元側が出すセッションでは手元側の接続に，ほかのセッションでは候補ウィンドウに送る")
    func routesByDisplay() throws {
        let id = greeted()
        let clientSession = try open(.openClientSession(drawsWindow: nil), from: id)
        convert(session: clientSession, from: id)
        #expect(Self.showsCandidates(client.value))
        #expect(!Self.showsCandidates(window.value))

        _ = service.handle(WireRequest(id: 4, body: .deactivate(session: clientSession, leaves: nil)), from: id)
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
        let session = try open(.openClientSession(drawsWindow: nil), from: id)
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

    @Test("手元側が候補ウィンドウと同じ絵を描くセッションは，そのための作り方で作り，候補の指示を手元側の接続に送る")
    func drawsWindowInClient() throws {
        let id = greeted()
        _ = try open(.openClientSession(drawsWindow: nil), from: id)
        _ = try open(.openClientSession(drawsWindow: false), from: id)
        #expect(windowSessions.value == 0)
        let session = try open(.openClientSession(drawsWindow: true), from: id)
        #expect(windowSessions.value == 1)
        convert(session: session, from: id)
        #expect(Self.showsCandidates(client.value))
        #expect(!Self.showsCandidates(window.value))
        // 押した候補も，1 列の一覧に出すセッションと同じく，開いた接続から受ける
        #expect(service.handle(WireRequest(id: 5, body: .chooseCandidate(target: .alternative(index: 0))), from: id).body == .done)
    }

    @Test("読み上げてもらう文は，候補ウィンドウと同じ絵を描くセッションを開いた接続からだけ受けて，候補ウィンドウに渡す")
    func announcesThroughCandidateWindow() throws {
        let list = greeted()
        _ = try open(.openClientSession(drawsWindow: nil), from: list)
        #expect(service.handle(WireRequest(id: 5, body: .announce(text: "仮名")), from: list).body == .error(code: .malformed))
        #expect(!window.value.contains(.announce(text: "仮名")))
        let drawing = greeted()
        _ = try open(.openClientSession(drawsWindow: true), from: drawing)
        #expect(service.handle(WireRequest(id: 6, body: .announce(text: "仮名")), from: drawing).body == .done)
        #expect(window.value.last == .announce(text: "仮名"))
        #expect(!client.value.contains(.announce(text: "仮名")))
    }

    @Test("先の枝を左へ出しているかは，候補ウィンドウと同じ絵を描くセッションを開いた接続からだけ受ける")
    func branchLayoutFromDrawingClient() throws {
        let list = greeted()
        _ = try open(.openClientSession(drawsWindow: nil), from: list)
        #expect(service.handle(WireRequest(id: 5, body: .branchLayout(mirrored: true)), from: list).body == .error(code: .malformed))
        let drawing = greeted()
        _ = try open(.openClientSession(drawsWindow: true), from: drawing)
        #expect(service.handle(WireRequest(id: 6, body: .branchLayout(mirrored: true)), from: drawing).body == .done)
    }

    @Test("候補ウィンドウと同じ絵を描くセッションの作り方が無ければ，1 列の一覧に出すセッションとして開く")
    func drawsWindowFallsBackToList() throws {
        let settings = FakeSettings(DefaultSettings.settings)
        let make = { InputSession(converter: FakeConverter([:]), lexicon: FakeLexicon(), settings: settings) }
        let listOnly = EngineService(makeSession: make, settings: settings, ui: { _ in }, openSettings: { _ in },
                                     clientDisplay: EngineService.ClientDisplay(makeSession: make, ui: { _ in }))
        let id = listOnly.connect()
        _ = listOnly.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened = listOnly.handle(WireRequest(id: 2, body: .openClientSession(drawsWindow: true)), from: id).body else {
            Issue.record("セッションを作れない")
            return
        }
        #expect(listOnly.handle(WireRequest(id: 3, body: .branchLayout(mirrored: true)), from: id).body == .error(code: .malformed))
    }

    @Test("手元側の接続を持たない作り(Windows)では，手元側が出すセッションを開けない")
    func refusesWithoutClientDisplay() {
        let settings = FakeSettings(DefaultSettings.settings)
        let plain = EngineService(makeSession: { InputSession(converter: FakeConverter([:]), lexicon: FakeLexicon(), settings: settings) },
                                  settings: settings, ui: { _ in }, openSettings: { _ in })
        let id = plain.connect()
        _ = plain.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        #expect(plain.handle(WireRequest(id: 2, body: .openClientSession(drawsWindow: nil)), from: id).body == .error(code: .malformed))
    }
}
