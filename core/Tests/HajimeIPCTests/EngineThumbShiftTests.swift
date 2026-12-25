import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 親指シフト入力の同時打鍵を，DLL・アドオンと同じ手順で確かめる．決まっていない打鍵は，判定時間のあとの wake で決まる
@MainActor
@Suite("親指シフト入力のキーのやりとり")
struct EngineThumbShiftTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let clock = Box<ContinuousClock.Instant>(ContinuousClock.now)
    private let settings: FakeSettings
    private let service: EngineService
    private let id: EngineService.ConnectionID
    private let session: UInt32
    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false)

    init() throws {
        var initial = DefaultSettings.settings
        initial.inputStyle = .thumbShift
        initial.liveConversion = false
        initial.typoCorrection = .off
        initial.misreadings = false
        initial.suggestionDisplay = .off
        initial.predictionDisplay = .off
        let settings = FakeSettings(initial)
        self.settings = settings
        let converter = FakeConverter(["が": [("蛾", nil)], "か": [("蚊", nil)]])
        let clock = clock
        service = EngineService(makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows) },
                                settings: settings, ui: { _ in }, openSettings: { _ in }, now: { clock.value })
        id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        self.session = session
    }

    private struct Reply {
        var handled: Bool
        var marked: String?
        var committed: String
        var state: WireSessionState
    }

    private func reply(_ body: WireRequestBody) throws -> Reply {
        guard case .edit(let handled, let operations, let state) = service.handle(WireRequest(id: 3, body: body), from: id).body else {
            Issue.record("edit を返さない")
            throw CancellationError()
        }
        var result = Reply(handled: handled, marked: nil, committed: "", state: state)
        for operation in operations {
            switch operation {
            case .commit(let text): result.committed += text
            case .setComposition(let segments, _, _, _): result.marked = segments.map(\.text).joined()
            default: break
            }
        }
        return result
    }

    private func press(_ key: WireKey, label: String? = nil, pressedAt: UInt32? = nil) throws -> Reply {
        try reply(.key(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, keyLabel: label, isKeypad: false, pressedAt: pressedAt), context: Self.field))
    }

    private func wake(after milliseconds: Int) throws -> Reply {
        clock.value += .milliseconds(milliseconds)
        return try reply(.wake(session: session, context: Self.field))
    }

    @Test("文字のキーのあと判定時間だけ来てもらい，過ぎたら単独に決めて見せる．過ぎる前に来ても決めない")
    func decidesOnWake() throws {
        let pressed = try press(.character(text: "w"), label: "w", pressedAt: 5000)
        #expect(pressed.handled)
        #expect(pressed.marked == nil)
        // 決まるまでは，ほかのキーもすべて送ってもらう
        #expect(pressed.state.isComposing)
        #expect(pressed.state.wakeAfterMilliseconds == UInt32(DefaultSettings.thumbShiftWindow))
        let early = try wake(after: 40)
        #expect(early.marked == nil)
        #expect(early.state.wakeAfterMilliseconds == UInt32(DefaultSettings.thumbShiftWindow - 40))
        #expect(try wake(after: 60).marked == "か")
    }

    @Test("前のキーの処理で次のキーが遅れて届いても，OS が受けた時刻で判定する")
    func usesPressedTime() throws {
        _ = try press(.character(text: "w"), label: "w", pressedAt: 5000)
        clock.value += .milliseconds(400)
        let thumb = try press(.henkan, pressedAt: 5030)
        #expect(thumb.state.wakeAfterMilliseconds == 30)
        #expect(try wake(after: 30).marked == "が")
    }

    @Test("時刻を知らせないアドオンでは，届いた時刻で判定する", arguments: [(60, "が"), (150, "か")])
    func usesArrivalTime(gap: Int, expected: String) throws {
        _ = try press(.character(text: "w"), label: "w")
        clock.value += .milliseconds(gap)
        let thumb = try press(.henkan)
        let shown = try gap <= DefaultSettings.thumbShiftWindow ? wake(after: gap).marked : thumb.marked
        #expect(shown == expected)
    }

    @Test("入力していないときも親指キーを受け取り，単独なら変換のキーとして働く")
    func thumbKeysWhileIdle() throws {
        let state = try reply(.activate(session: session, context: Self.field)).state
        for key in [WireKey.muhenkan, .henkan, .eisu, .kana] {
            #expect(state.consumedKeys.contains(WireKeyChord(key: key, modifiers: Self.plain)))
        }
        _ = try press(.henkan, pressedAt: 5000)
        _ = try press(.character(text: "w"), label: "w", pressedAt: 5020)
        #expect(try wake(after: 20).marked == "が")
        #expect(try press(.henkan, pressedAt: 6000).marked == nil)
        #expect(try wake(after: 100).marked == "蛾")
        #expect(try press(.enter, pressedAt: 7000).committed == "蛾")
    }

    @Test("Space を親指キーにすると入力していないときも受け取る．英数のモードと，ほかの入力方式では受け取らない")
    func spaceThumbKey() throws {
        let space = WireKeyChord(key: .space, modifiers: Self.plain)
        #expect(try !reply(.activate(session: session, context: Self.field)).state.consumedKeys.contains(space))
        try settings.update { $0.thumbShiftKeys = .spaceHenkan }
        #expect(try reply(.activate(session: session, context: Self.field)).state.consumedKeys.contains(space))
        #expect(try press(.space, pressedAt: 5000).handled)
        #expect(try wake(after: 100).committed == " ")
        #expect(try !reply(.setMode(session: session, mode: .direct)).state.consumedKeys.contains(space))
        _ = try reply(.setMode(session: session, mode: .japanese))
        try settings.update { $0.inputStyle = .romaji }
        #expect(try !reply(.activate(session: session, context: Self.field)).state.consumedKeys.contains(space))
    }

    private func release(_ key: WireKey, label: String? = nil, at time: UInt32) throws -> Reply {
        try reply(.keyReleased(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, keyLabel: label, isKeypad: false, pressedAt: time), context: Self.field))
    }

    @Test("決まっていない打鍵があるあいだだけ，離したことを知らせるよう頼み，知らせが来たら待たずに決める")
    func releaseDecides() throws {
        let pressed = try press(.character(text: "w"), label: "w", pressedAt: 5000)
        #expect(pressed.state.wantsKeyReleases == true)
        let released = try release(.character(text: "w"), label: "w", at: 5040)
        #expect(released.marked == "か")
        #expect(released.state.wantsKeyReleases == nil)
        // 単独の親指キーは，離したときに変換のキーとして働く
        _ = try press(.henkan, pressedAt: 6000)
        #expect(try release(.henkan, at: 6050).marked == "蚊")
        #expect(try press(.enter, pressedAt: 7000).committed == "蚊")
        // 決まっていない打鍵が無ければ，離しても何も変わらない
        let idle = try release(.enter, at: 7050)
        #expect(idle.marked == nil && idle.committed.isEmpty && !idle.handled)
    }

    @Test("離す順: 同時に打ったキーは，どちらを先に離しても同じ文字になる", arguments: [true, false])
    func releaseOrder(characterFirst: Bool) throws {
        _ = try press(.character(text: "w"), label: "w", pressedAt: 5000)
        _ = try press(.henkan, pressedAt: 5020)
        let first = try characterFirst ? release(.character(text: "w"), label: "w", at: 5090) : release(.henkan, at: 5090)
        #expect(first.marked == "が")
        let second = try characterFirst ? release(.henkan, at: 5100) : release(.character(text: "w"), label: "w", at: 5100)
        #expect(second.marked == nil)
        #expect(try press(.enter, pressedAt: 6000).committed == "が")
    }

    @Test("入力先を離れるときに，決まっていない文字を確定する")
    func deactivateDecides() throws {
        _ = try press(.character(text: "w"), label: "w", pressedAt: 5000)
        let left = try reply(.deactivate(session: session, leaves: nil))
        #expect(left.committed == "か")
        #expect(!left.state.isComposing)
    }
}
