import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 分岐図を出したあとに裏で求めた点数での並べ替えが，エンジンのプロセス(Windows・Linux)でも届くこと．
/// エンジンのプロセスは，届いたことを覚えて，あとの手順で InputSession.conversionDidArrive を呼ぶ(macOS は届いたその場で呼ぶ)
@MainActor
@Suite("候補を出したあとの並べ替え(エンジンのプロセス)")
struct EngineShownScoringTests {
    @MainActor
    private final class Screen {
        var maps: [[String]] = []
        func show(_ command: WireUiCommand) {
            guard case .showBranchMap(let map, _) = command, let focused = map.columns.first(where: \.isFocused) else { return }
            if maps.last != focused.alternatives { maps.append(focused.alternatives) }
        }
    }

    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: WireRect(x: 10, y: 20, width: 1, height: 16))

    @Test("Space のあとの wake で点数が求まったら，並べ替えて出し直す")
    func reordersAfterShowing() {
        let scorer = FakeCandidateScorer(["雨": -9, "飴": -5, "天": -1, "亜目": -3])
        scorer.prefersPrecomputedScores = true
        let converter = FakeConverter(["あめ": [("雨", nil), ("亜目", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2), ("天", 2)]])
        let settings = FakeSettings(DefaultSettings.settings)
        let screen = Screen()
        let start = ContinuousClock.now
        let service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows, scorer: scorer, now: { start }) },
            settings: settings, ui: { screen.show($0) }, openSettings: { _ in }, now: { start }, defersConversion: true)
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            return
        }
        for key in [WireKey.character(text: "a"), .character(text: "m"), .character(text: "e"), .space] {
            let input = WireKeyInput(key: key, modifiers: WireModifiers(shift: false, control: false, alt: false), isKeypad: false)
            _ = service.handle(WireRequest(id: 3, body: .key(session: session, input: input, context: Self.field)), from: id)
        }
        for _ in 0..<40 { _ = service.handle(WireRequest(id: 4, body: .wake(session: session, context: Self.field)), from: id) }
        #expect(screen.maps == [["雨", "飴", "天", "亜目"], ["雨", "天", "亜目", "飴"]])
    }
}
