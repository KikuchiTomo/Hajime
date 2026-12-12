import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 打鍵が止まったあとの読み直し(設定の rereading)を，DLL に来てもらう wake で 1 歩ずつ進める．
/// 設定の時間を待ち，別の候補のウィンドウを文節の頭に出し，しばらく操作しなければ閉じる
@MainActor
@Suite("エンジンのプロセスの読み直し")
struct EngineRereadingTests {
    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private static let reading = "いとうさんはいどうします"
    private let clock = Box<ContinuousClock.Instant>(ContinuousClock.now)
    private let sent = Box<[WireUiCommand]>([])
    private let settings: FakeSettings
    private let service: EngineService
    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: WireRect(x: 10, y: 20, width: 1, height: 16))

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = true
        initial.rereading = true
        let settings = FakeSettings(initial)
        self.settings = settings
        let words: ([(String, Int)]) -> [Candidate.Word] = { $0.map { Candidate.Word(text: $0.0, readingCount: $0.1) } }
        let head = [("伊藤", 3), ("さん", 2), ("は", 1)]
        let converter = FakeConverter([Self.reading: [("伊藤さんは移動します", nil)]])
        converter.candidateWords["伊藤さんは移動します"] = words(head + [("移動", 3), ("します", 3)])
        converter.candidateWords["伊藤さんは異動します"] = words(head + [("異動", 3), ("します", 3)])
        converter.words[Self.reading] = converter.candidateWords["伊藤さんは移動します"]
        let fuser = FakeCandidateFuser(converter: converter, results: [Self.reading: ("伊藤さんは異動します", false)])
        fuser.margins[Self.reading] = -1
        let clock = clock
        let sent = sent
        let make = { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, keyNames: .windows, fusing: fuser) }
        service = EngineService(
            makeSession: make, settings: settings, ui: { sent.value.append($0) }, openSettings: { _ in },
            clientDisplay: EngineService.ClientDisplay(makeSession: make, makeWindowSession: make, ui: { sent.value.append($0) }), now: { clock.value })
    }

    private func open(_ body: WireRequestBody = .openSession) throws -> (EngineService.ConnectionID, UInt32) {
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: body), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return (id, session)
    }

    private static func wakeAfter(_ body: WireResponseBody) -> UInt32? {
        guard case .edit(_, _, let state) = body else { return nil }
        return state.wakeAfterMilliseconds
    }

    private static func composition(_ body: WireResponseBody) -> (text: String, anchor: UInt32?)? {
        guard case .edit(_, let operations, _) = body else { return nil }
        return operations.compactMap { operation -> (String, UInt32?)? in
            if case .setComposition(let segments, _, let anchor, _) = operation { (segments.map(\.text).joined(), anchor) } else { nil }
        }.last
    }

    private func press(_ key: WireKey, _ session: UInt32, _ id: EngineService.ConnectionID) -> WireResponseBody {
        service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false), context: Self.field)), from: id).body
    }

    private func type(_ session: UInt32, _ id: EngineService.ConnectionID) -> WireResponseBody {
        var last = press(.character(text: "i"), session, id)
        for character in "tousanhaidoushimasu" { last = press(.character(text: String(character)), session, id) }
        return last
    }

    /// DLL のタイマーのように，頼まれた間隔で wake しながら seconds だけ進める．組み立て中の文字を出し直した応答を，打ち終えてからの時刻と一緒に返す
    private func pass(_ seconds: Double, after body: WireResponseBody, _ session: UInt32, _ id: EngineService.ConnectionID)
        -> (edits: [(at: Double, text: String, anchor: UInt32?)], last: WireResponseBody) {
        var edits: [(Double, String, UInt32?)] = []
        var last = body
        var elapsed = 0.0
        while let wait = Self.wakeAfter(last), elapsed < seconds {
            let step = Double(max(wait, 1)) / 1000
            elapsed += step
            clock.value = clock.value + .seconds(step)
            last = service.handle(WireRequest(id: 4, body: .wake(session: session, context: Self.field)), from: id).body
            if let shown = Self.composition(last) { edits.append((elapsed, shown.text, shown.anchor)) }
        }
        return (edits, last)
    }

    private var shownLists: [WireCandidateList] {
        sent.value.compactMap { if case .showCandidates(let list, _) = $0 { list } else { nil } }
    }

    @Test("設定の時間がたってから示し，ウィンドウを違う所の頭に置く")
    func showsAfterDelay() throws {
        let (id, session) = try open()
        let (edits, _) = pass(3, after: type(session, id), session, id)
        let shown = try #require(edits.last)
        #expect(shown.at >= DefaultSettings.rereadingDelay)
        #expect(shown.text == "伊藤さんは移動します")
        #expect(shown.anchor == 5)
        #expect(shownLists.last?.entries.map(\.text) == ["異動"])
    }

    @Test("示したあとの Tab で文が替わり，Enter で同じ文を確定する")
    func tabThenEnter() throws {
        let (id, session) = try open()
        _ = pass(3, after: type(session, id), session, id)
        #expect(Self.composition(press(.tab, session, id))?.text == "伊藤さんは異動します")
        guard case .edit(_, let operations, _) = press(.enter, session, id) else { return #expect(Bool(false)) }
        #expect(operations.contains { if case .commit("伊藤さんは異動します") = $0 { true } else { false } })
    }

    @Test("操作しないまま時間がたったら，ウィンドウを閉じる")
    func closesAfterLifetime() throws {
        let (id, session) = try open()
        let (_, last) = pass(3, after: type(session, id), session, id)
        sent.value = []
        _ = pass(DefaultSettings.rereadingChipLifetime + 1, after: last, session, id)
        #expect(sent.value.contains { if case .hide = $0 { true } else { false } })
    }

    @Test("操作したら，閉じるまでの時間を数え直す")
    func lifetimeRestartsOnKey() throws {
        let (id, session) = try open()
        let (_, last) = pass(3, after: type(session, id), session, id)
        let half = DefaultSettings.rereadingChipLifetime / 2 + 1
        _ = pass(half, after: last, session, id)
        let replaced = press(.tab, session, id)
        sent.value = []
        let (_, still) = pass(half, after: replaced, session, id)
        #expect(!sent.value.contains { if case .hide = $0 { true } else { false } })
        _ = pass(half, after: still, session, id)
        #expect(sent.value.contains { if case .hide = $0 { true } else { false } })
    }

    @Test("候補を入力の枠組みの一覧に出す入力欄では示さない．候補ウィンドウと同じ絵を手元側が描く入力欄では示す", arguments: [(false, 0), (true, 1)])
    func clientDisplay(drawsWindow: Bool, expected: Int) throws {
        let (id, session) = try open(.openClientSession(drawsWindow: drawsWindow))
        _ = pass(5, after: type(session, id), session, id)
        #expect(shownLists.count == expected)
    }

    @Test("設定がオフなら，組み立て中の文字は止まったときのまま変わらない")
    func settingOff() throws {
        try settings.update { $0.rereading = false }
        let (id, session) = try open()
        _ = pass(5, after: type(session, id), session, id)
        #expect(shownLists.isEmpty)
    }
}
