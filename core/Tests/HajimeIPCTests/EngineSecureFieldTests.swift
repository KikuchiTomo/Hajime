import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// パスワードなどの秘密の入力欄での，エンジンのプロセス(Windows と Linux)の要求の扱い
@MainActor
@Suite("エンジンのプロセスの秘密の入力欄")
struct EngineSecureFieldTests {
    private let service: EngineService
    private let sent: Box<[WireUiCommand]>
    private let converter = FakeConverter(["かな": [("仮名", nil)]])

    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    init() {
        var initial = DefaultSettings.settings
        initial.handwriting = true
        let settings = FakeSettings(initial)
        let sent = Box<[WireUiCommand]>([])
        let converter = converter
        let palette = PaletteServices(catalog: FakePaletteCatalog([["symbol", "arrows", "→", "", "右向矢印", "みぎむきやじるし", "rightwards arrow", "やじるし", "arrow", "", ""]
                                                                       .joined(separator: "\t")]
                                                                      .joined(separator: "\n")),
                                      usage: FakePaletteUsageStore(), now: { Date(timeIntervalSince1970: 1_800_000_000) }, showsSelectionInClient: false)
        self.sent = sent
        self.service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, palette: palette) },
            settings: settings, ui: { sent.value.append($0) }, openSettings: { _ in })
    }

    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: WireRect(x: 10, y: 20, width: 1, height: 16))
    private static let secure = WireFieldContext(applicationId: "notepad.exe", isSecure: true, caret: WireRect(x: 10, y: 60, width: 1, height: 16))

    private func greeted(isCandidateWindow: Bool = false) -> EngineService.ConnectionID {
        let id = service.connect(isCandidateWindow: isCandidateWindow)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    private func open(_ id: EngineService.ConnectionID) throws -> UInt32 {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return session
    }

    private struct Edit: Equatable {
        var handled: Bool
        var operations: [WireEditOperation]
        var isComposing: Bool
        var wake: UInt32?
    }

    private func send(_ body: WireRequestBody, from id: EngineService.ConnectionID) throws -> Edit {
        guard case .edit(let handled, let operations, let state) = service.handle(WireRequest(id: 3, body: body), from: id).body else {
            Issue.record("編集の応答にならない")
            throw CancellationError()
        }
        return Edit(handled: handled, operations: operations, isComposing: state.isComposing, wake: state.wakeAfterMilliseconds)
    }

    private func type(_ text: String, context: WireFieldContext, session: UInt32, from id: EngineService.ConnectionID) throws -> [Edit] {
        try text.map { character in
            try send(.key(session: session, input: WireKeyInput(key: .character(text: String(character)), modifiers: Self.plain, isKeypad: false), context: context),
                     from: id)
        }
    }

    @Test("キーはアプリに渡し，何も出さず，あとの処理のために来てもらうこともない")
    func passesKeys() throws {
        let id = greeted()
        let session = try open(id)
        for edit in try type("kana", context: Self.secure, session: session, from: id) {
            #expect(edit == Edit(handled: false, operations: [], isComposing: false, wake: nil))
        }
        #expect(sent.value.isEmpty)
        #expect(converter.requests.isEmpty)
    }

    @Test("組み立て中に秘密の欄に変わったら，次の wake で組み立てを終え，裏で求めていた処理を続けない")
    func wakeEndsComposition() throws {
        let id = greeted()
        let session = try open(id)
        _ = try type("kana", context: Self.field, session: session, from: id)
        let edit = try send(.wake(session: session, context: Self.secure), from: id)
        #expect(edit.operations.contains { if case .commit = $0 { true } else { false } })
        #expect(!edit.isComposing)
        #expect(edit.wake == nil)
        #expect(converter.committed.isEmpty)
        #expect(sent.value.last == .hide)
        #expect(try send(.wake(session: session, context: Self.secure), from: id).operations.isEmpty)
    }

    @Test("入力メニューの手書き・パレット，再変換は，秘密の欄では何もしない")
    func ignoresMenu() throws {
        let id = greeted()
        let session = try open(id)
        for body in [WireRequestBody.openHandwriting(session: session, context: Self.secure), .openPalette(session: session, context: Self.secure),
                     .requestReconversion(session: session, context: Self.secure),
                     .reconvert(session: session, text: "仮名", reading: "かな", context: Self.secure)] {
            let edit = try send(body, from: id)
            #expect(edit.operations.isEmpty)
            #expect(!edit.isComposing)
            #expect(edit.wake == nil)
        }
        #expect(sent.value.isEmpty)
        #expect(converter.requests.isEmpty)
    }

    @Test("手書きのウィンドウで選んだ文字は，秘密の欄には入れない．入力先が移っても，秘密の欄を出ても入らない")
    func dropsHandwriting() throws {
        let id = greeted()
        let session = try open(id)
        _ = try send(.openHandwriting(session: session, context: Self.field), from: id)
        _ = service.handle(WireRequest(id: 4, body: .handwritingChosen(text: "鬱")), from: greeted(isCandidateWindow: true))
        #expect(try send(.activate(session: session, context: Self.secure), from: id).operations.isEmpty)
        #expect(try send(.wake(session: session, context: Self.secure), from: id).operations.isEmpty)
        #expect(try send(.wake(session: session, context: Self.field), from: id).operations.isEmpty)
    }

    @Test("ほかの入力欄で開いた手書きのウィンドウの文字は，秘密の欄に移しても入れず，元の入力欄に残す")
    func keepsHandwritingTarget() throws {
        let id = greeted()
        let first = try open(id)
        let second = try open(id)
        _ = try send(.openHandwriting(session: first, context: Self.field), from: id)
        _ = try send(.activate(session: second, context: Self.secure), from: id)
        _ = service.handle(WireRequest(id: 4, body: .handwritingChosen(text: "鬱")), from: greeted(isCandidateWindow: true))
        #expect(try send(.wake(session: second, context: Self.secure), from: id).operations.isEmpty)
        #expect(try send(.wake(session: first, context: Self.field), from: id).operations == [.commit(text: "鬱")])
    }
}
