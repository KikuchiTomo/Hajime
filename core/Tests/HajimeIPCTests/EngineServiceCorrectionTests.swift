import HajimeApplication
import HajimeDomain
@testable import HajimeIPC
import HajimeTestSupport
import Testing

/// 打ち間違いの訂正を別に求めるとき(Zenzai があるとき)の，エンジンのプロセスの流れ(R-02)．
/// DLL からは要求と応答しか無いので，訂正を求めているあいだは短い wake を頼み，求め終わったあとの wake で結果を返す
@MainActor
@Suite("エンジンのプロセスで打ち間違いの訂正を裏で求める")
struct EngineServiceCorrectionTests {
    /// 「youdesu」を「yoidesu」に直す訂正を返す．finishes が false なら取り消されるまで返さない
    struct Service: TypoCorrecting {
        var finishes = true
        /// 前もって求めたことを記録する．記録するときは，取り消されるまで返さない
        var prefetches: Prefetches?

        func prefetch(forKeys keys: [String], leftContext: String?) async {
            guard let prefetches else { return }
            await prefetches.requested(keys)
            await Self.waitForCancellation()
            await prefetches.cancelled()
        }

        /// 取り消されるまで待つ．取り消されたかを繰り返し聞くと，スレッドの少ない機械でほかの試験を遅らせる．
        /// 取り消しを忘れた試験があっても，眠っているだけなのでほかの試験は進む
        private static func waitForCancellation() async {
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        }

        func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]] {
            if !finishes {
                await Self.waitForCancellation()
                return [:]
            }
            return ["youdesu": [
                ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
                ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
            ]]
        }
    }

    actor Prefetches {
        private(set) var requests: [[String]] = []
        private(set) var cancellations = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func requested(_ keys: [String]) { requests.append(keys) }
        func cancelled() {
            cancellations += 1
            waiting.forEach { $0.resume() }
            waiting = []
        }
        /// 取り消されるまで待つ．裏の処理に順番が回るまでの時間は機械の混み具合で変わるので，回数を決めて待たない
        func untilCancelled() async {
            guard cancellations == 0 else { return }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// DLL のタイマーのように，前の応答で頼まれた間隔(wakeAfterMilliseconds)だけ待ってから wake する時計
    final class Clock {
        var now = ContinuousClock.now
        var requestedWait: UInt32?
    }

    private let settings: FakeSettings
    private let service: EngineService
    private let clock = Clock()

    init(service typo: Service = Service(), liveConversion: Bool = false) {
        var initial = DefaultSettings.settings
        initial.liveConversion = liveConversion
        let settings = FakeSettings(initial)
        let converter = FakeConverter(["ようです": [("様です", nil)], "よいです": [("良いです", nil)]])
        converter.scores = ["ようです": -40, "よいです": -10]
        let clock = clock
        self.settings = settings
        self.service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings, typoService: typo) },
            settings: settings, ui: { _ in }, openSettings: { _ in }, typoService: typo, now: { clock.now }
        )
    }

    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false)

    private func open() throws -> (EngineService.ConnectionID, UInt32) {
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return (id, session)
    }

    private func press(_ key: WireKey, _ session: UInt32, _ id: EngineService.ConnectionID) -> WireResponseBody {
        let body = service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false), context: Self.field)), from: id).body
        clock.requestedWait = Self.wakeAfter(body)
        return body
    }

    private func type(_ text: String, _ session: UInt32, _ id: EngineService.ConnectionID) {
        for character in text { _ = press(.character(text: String(character)), session, id) }
    }

    private func wake(_ session: UInt32, _ id: EngineService.ConnectionID) -> WireResponseBody {
        if let wait = clock.requestedWait { clock.now = clock.now + .milliseconds(Int(wait)) }
        let body = service.handle(WireRequest(id: 4, body: .wake(session: session, context: Self.field)), from: id).body
        clock.requestedWait = Self.wakeAfter(body)
        return body
    }

    private static func composition(_ body: WireResponseBody) -> String? {
        guard case .edit(_, let operations, _) = body else { return nil }
        return operations.compactMap { operation -> String? in
            if case .setComposition(let segments, _, _, _) = operation { return segments.map(\.text).joined() }
            return nil
        }.last
    }

    /// 見直すまでに要る wake の回数の上限(いちばん長い correctionDelay を，いちばん短い wake の間隔で割った数)
    private static let wakesUntilReview = Int(DefaultSettings.correctionDelayRange.upperBound / DefaultSettings.latticeWarmingPollInterval) + 2

    private static func wakeAfter(_ body: WireResponseBody) -> UInt32? {
        guard case .edit(_, _, let state) = body else { return nil }
        return state.wakeAfterMilliseconds
    }

    @Test("Space ですぐ変換を出し，訂正は裏で求めて，届いたあとの wake で直した変換に入れ替える")
    func conversionShowsAtOnceAndCorrectsLater() async throws {
        let (id, session) = try open()
        type("youdesu", session, id)
        let space = press(.space, session, id)
        // 訂正を待たずに変換を出す(候補が遅れて出ない)．文節の長さの先読みなどは，すぐ来てもらう wake で足す
        #expect(Self.composition(space) == "様です")
        #expect(Self.wakeAfter(space) == EngineService.followUpPollMilliseconds)
        var followed = wake(session, id)
        while Self.wakeAfter(followed) == EngineService.followUpPollMilliseconds { followed = wake(session, id) }
        #expect(Self.wakeAfter(followed) == EngineService.correctionPollMilliseconds)
        await service.waitForCorrections()
        let woke = wake(session, id)
        #expect(Self.composition(woke) == "良いです")
        #expect(Self.wakeAfter(woke) != EngineService.correctionPollMilliseconds)
    }

    @Test("訂正が長くかかるときは，期限を過ぎたら求めるのをやめ，出した変換はそのまま")
    func conversionGivesUpAfterDeadline() throws {
        let test = EngineServiceCorrectionTests(service: Service(finishes: false))
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        #expect(Self.composition(test.press(.space, session, id)) == "様です")
        // 変換を出したあとの並べ替えや先読み(followUps)を先に済ませる
        var early = test.wake(session, id)
        while Self.wakeAfter(early) == EngineService.followUpPollMilliseconds { early = test.wake(session, id) }
        #expect(Self.composition(early) == nil)
        #expect(Self.wakeAfter(early) == EngineService.correctionPollMilliseconds)
        test.clock.now = test.clock.now + .seconds(DefaultSettings.lateCorrectionTimeout + 1)
        let late = test.wake(session, id)
        #expect(Self.composition(late) == nil)
        #expect(Self.wakeAfter(late) != EngineService.correctionPollMilliseconds)
    }

    @Test("変換後の補正をあきらめる時間は設定の値に従う", arguments: [
        (DefaultSettings.lateCorrectionTimeoutRange.lowerBound, true),
        (DefaultSettings.lateCorrectionTimeoutRange.upperBound, false),
    ])
    func conversionDeadlineFollowsSetting(timeout: Double, givesUp: Bool) throws {
        let test = EngineServiceCorrectionTests(service: Service(finishes: false))
        try test.settings.update { $0.lateCorrectionTimeout = timeout }
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        _ = test.press(.space, session, id)
        // 変換を出したあとの並べ替えや先読みなどを先に済ませる(その wake では期限を見ない)
        var followed = test.wake(session, id)
        while Self.wakeAfter(followed) == EngineService.followUpPollMilliseconds { followed = test.wake(session, id) }
        #expect(Self.wakeAfter(followed) == EngineService.correctionPollMilliseconds)
        // 既定の上限と設定の上限のあいだの時刻．短い設定ならあきらめ，長い設定ならまだ求めている
        test.clock.now = test.clock.now + .seconds((DefaultSettings.lateCorrectionTimeout + timeout) / 2)
        #expect((Self.wakeAfter(test.wake(session, id)) != EngineService.correctionPollMilliseconds) == givesUp)
    }

    @Test("変換したあとに次のキーを打ったら，あとから届いた訂正では変換を直さない")
    func keyCancelsWaitingConversion() async throws {
        let (id, session) = try open()
        type("youdesu", session, id)
        _ = press(.space, session, id)
        _ = press(.character(text: "n"), session, id)
        await service.waitForCorrections()
        let woke = wake(session, id)
        #expect(Self.composition(woke) != "良いです")
    }

    @Test("打鍵が止まったら訂正を裏で求め，求め終わったあとの wake で見直して直す")
    func reviewUsesProvidedCorrections() async throws {
        let (id, session) = try open()
        type("youdesu", session, id)
        var marked: String?
        // 見直すのは打鍵が止まってから correctionDelay たったとき．それまで DLL の間隔で wake する
        for _ in 0..<Self.wakesUntilReview {
            let woke = wake(session, id)
            if let text = Self.composition(woke) { marked = text }
            await service.waitForCorrections()
        }
        #expect(marked == "よいです")
    }

    @Test("打鍵が止まったあとの訂正が長くかかるときは，期限を過ぎたらやめ，その入力は求め直さない")
    func reviewGivesUpAfterDeadline() throws {
        let test = EngineServiceCorrectionTests(service: Service(finishes: false))
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        var started = false
        for _ in 0..<Self.wakesUntilReview where !started {
            started = Self.wakeAfter(test.wake(session, id)) == EngineService.correctionPollMilliseconds
        }
        #expect(started)
        test.clock.now = test.clock.now + .seconds(DefaultSettings.reviewCorrectionTimeout + 1)
        _ = test.wake(session, id)
        // 見直したことにしたので，次の wake で訂正を求め直さない(求め直し続けると裏の仕事が止まらない)
        #expect(Self.wakeAfter(test.wake(session, id)) != EngineService.correctionPollMilliseconds)
        #expect(Self.wakeAfter(test.wake(session, id)) != EngineService.correctionPollMilliseconds)
    }

    @Test("打鍵が止まったあとの訂正をあきらめる時間は設定の値に従う", arguments: [
        (DefaultSettings.reviewCorrectionTimeoutRange.lowerBound, true),
        (DefaultSettings.reviewCorrectionTimeoutRange.upperBound, false),
    ])
    func reviewDeadlineFollowsSetting(timeout: Double, givesUp: Bool) throws {
        let test = EngineServiceCorrectionTests(service: Service(finishes: false))
        try test.settings.update { $0.reviewCorrectionTimeout = timeout }
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        var started = false
        for _ in 0..<Self.wakesUntilReview where !started {
            started = Self.wakeAfter(test.wake(session, id)) == EngineService.correctionPollMilliseconds
        }
        #expect(started)
        test.clock.now = test.clock.now + .seconds((DefaultSettings.reviewCorrectionTimeout + timeout) / 2)
        #expect((Self.wakeAfter(test.wake(session, id)) != EngineService.correctionPollMilliseconds) == givesUp)
    }

    @Test("見直し始めるのは，打鍵が止まってから設定の待ち時間がたったとき")
    func reviewWaitsForCorrectionDelay() throws {
        let test = EngineServiceCorrectionTests(service: Service(finishes: false))
        let delay = DefaultSettings.correctionDelayRange.upperBound
        try test.settings.update { $0.correctionDelay = delay }
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        let typed = test.clock.now
        // 既定の待ち時間を過ぎても，設定の待ち時間までは見直さない
        test.clock.now = typed + .seconds((DefaultSettings.liveCorrectionDelay + delay) / 2)
        var started = false
        for _ in 0..<Self.wakesUntilReview where !started {
            test.clock.requestedWait = nil
            started = Self.wakeAfter(test.wake(session, id)) == EngineService.correctionPollMilliseconds
        }
        #expect(!started)
        test.clock.now = typed + .seconds(delay)
        for _ in 0..<Self.wakesUntilReview where !started {
            test.clock.requestedWait = nil
            started = Self.wakeAfter(test.wake(session, id)) == EngineService.correctionPollMilliseconds
        }
        #expect(started)
    }

    /// 前もって求めた記録が付くのを，MainActor を離れて待つ．MainActor に戻るたびに，同時に流れているほかの試験の順番待ちになるため．
    /// 求め始めたかは外から分からないので，裏の処理に順番が回るだけの時間を取る
    private nonisolated static func hasRequest(_ prefetches: Prefetches) async -> Bool {
        for _ in 0..<2_000 {
            if await !prefetches.requests.isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return false
    }

    @Test("打鍵が少し止まったら，見直すときの訂正を前もって求め始め，次のキーが来たら取り消す")
    func prefetchesWhileTypingAndCancelsOnNextKey() async throws {
        let prefetches = Prefetches()
        let test = EngineServiceCorrectionTests(service: Service(prefetches: prefetches))
        let (id, session) = try test.open()
        test.type("youdesu", session, id)
        let typed = test.clock.now
        // DLL の wake の間隔で来てもらううちに，correctionPrefetchDelay たったところで前もって求め始める．見直す時機よりずっと早い
        var hasRequested = false
        for _ in 0..<Self.wakesUntilReview where !hasRequested {
            _ = test.wake(session, id)
            // 求め始める仕事(MainActor に積まれている)を先に始めさせてから待つ
            await Task.yield()
            hasRequested = await Self.hasRequest(prefetches)
        }
        #expect(await prefetches.requests == [["youdesu"]])
        let started = test.clock.now - typed
        #expect(started >= .seconds(DefaultSettings.correctionPrefetchDelay))
        #expect(started < .seconds(DefaultSettings.liveCorrectionDelay))
        _ = test.press(.character(text: "n"), session, id)
        await prefetches.untilCancelled()
        #expect(await prefetches.cancellations == 1)
    }
}
