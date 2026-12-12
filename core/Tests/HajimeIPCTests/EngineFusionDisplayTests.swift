import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 打鍵が止まったあとに合議で第 1 候補が替わったら，求め終えた wake で組み立て中の文字も出し直す(見えている文と Space の第 1 候補を同じにする)
@MainActor
@Suite("合議を求め終えたら表示を出し直す")
struct EngineFusionDisplayTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private let converter = FakeConverter(["あめ": [("雨", nil), ("亜目", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
    private let fuser: FakeCandidateFuser
    private let clock = Box<ContinuousClock.Instant>(ContinuousClock.now)
    private let service: EngineService
    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: WireRect(x: 10, y: 20, width: 1, height: 16))

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = true
        // 短い読みもライブ変換する(「あめ」で，打鍵が止まったときの表示を確かめるため)
        initial.liveConversionSkipLength = 0
        let settings = FakeSettings(initial)
        let converter = converter
        let clock = clock
        let fuser = FakeCandidateFuser(converter: converter, results: ["あめ": ("飴", true)], stepsToFinish: 2)
        self.fuser = fuser
        service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows, fusing: fuser) },
            settings: settings, ui: { _ in }, openSettings: { _ in }, now: { clock.value }, defersConversion: true)
    }

    /// 応答に入っている組み立て中の文字．出し直していなければ nil
    private func composition(_ body: WireResponseBody) -> String? {
        guard case .edit(_, let operations, _) = body else { return nil }
        return operations.compactMap { operation -> String? in
            guard case .setComposition(let segments, _, _, _) = operation else { return nil }
            return segments.map(\.text).joined()
        }.last
    }

    @Test("打鍵が止まったあとの wake で合議を求め終えたら，同じ wake で替わった文を出す")
    func rerendersInSameWake() throws {
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            return
        }
        for key in "ame" {
            _ = service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: .character(text: String(key)), modifiers: Self.plain,
                                                                                                   isKeypad: false), context: Self.field)), from: id)
        }
        clock.value += .seconds(DefaultSettings.settings.liveConversionDelay)
        var shown: String?
        var finished = false
        for _ in 0..<40 where !finished {
            let text = composition(service.handle(WireRequest(id: 4, body: .wake(session: session, context: Self.field)), from: id).body)
            if let text { shown = text }
            finished = fuser.hasFusion(for: "あめ")
            if finished {
                // 求め終えた wake の応答に，替わった文が入っている
                #expect(text == "飴")
            } else if let shown {
                // 求め終える前は，Zenzai の第 1 候補を出している
                #expect(shown == "雨")
            }
        }
        #expect(finished)
        #expect(shown == "飴")
    }
}
