import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 決まった間隔でキーが届いたときの，キーが届いてから処理し終えるまでの時間を測る．
///
/// 1 キーの処理だけを測る道具(LatencyProbeTests)では，打鍵の合間にメインスレッドで進める処理(あとから足す候補・
/// 入力中に済ませなかった変換・分岐図の先読み)が次のキーを待たせる時間が見えない．ここではアプリの入力コントローラ
/// (HajimeInputController)と同じ段取りで合間の処理を動かし，キーは別のスレッドから決まった時刻にメインスレッドへ届ける．
/// 届いた時刻から処理し終えた時刻までが，利用者が感じる遅れになる(画面に出す時間は含まない)
@MainActor
final class TypingLatencyProbe {
    private let session: InputSession
    private let service: (any EvaluationTypoService)?
    private let settings: Settings
    private var settleTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var committed = ""
    private let clock = ContinuousClock()
    /// 合間の処理の種類ごとの 1 歩の時間(ミリ秒)
    fileprivate(set) var steps: [String: [Double]] = [:]

    /// 変換を待つ表示を出してから，変換した表示に出し直すまでの時間(ミリ秒)
    fileprivate(set) var conversionLags: [Double] = []
    private var pendingSince: ContinuousClock.Instant?
    private var lastContext = InputContext()
    /// 打鍵が止まったあとの処理に使う変換を，裏で求め終えてから進めるか(アプリと同じ)．false なら今までどおりその処理の中で待つ
    private let prepares: Bool
    /// 組み立て中の文字を出し直した記録(--trace-display)．時刻は文の最初のキーから(ミリ秒)
    fileprivate(set) var displays: [(time: Double, source: String, text: String)] = []
    fileprivate var displayOrigin: ContinuousClock.Instant?
    var tracesDisplay = false
    /// キーの処理を，経った時間の代わりにプロセスの CPU の時間で測るか(--cpu-time．--blocking と合わせて使う)．
    /// ほかの処理が同じコアで動いていても値が揺れにくいので，変換を速くする変更の前後を比べるために使う
    var measuresCPUTime = false

    /// 入力先に出す操作を，出すたびに受け取るもの(--evaluate-typing が組み立て中の文字の移り変わりを数える)
    var observer: (([ClientAction]) -> Void)?
    /// 合間の処理を 1 歩終えるたびに呼ぶもの(--evaluate-settling が，合議を求め終えた時刻を知るのに使う)
    var stepObserver: (() -> Void)?
    /// 打ち始める前に入力位置の前にある文字(評価用の文の左の文脈)
    var leftContext = ""
    /// 打鍵が止まってから合議を求め始めるまでの時間(秒)
    var fusionStartDelay = DefaultSettings.fusionStartDelay
    /// 打鍵が止まったあとの処理を，アプリと同じく時計で始めるか．false なら時計では何も始めず，道具が finishPause で順に最後まで進める．
    /// 時計で始めると，機械が混んで変換が遅れたときに，文の途中で「止まった」扱いになったり，合議の途中で確定したりして，結果が変わる
    var followsClock = true

    private func record(_ actions: [ClientAction], source: String) {
        observer?(actions)
        guard tracesDisplay else { return }
        for action in actions {
            if case .setMarkedText(let marked) = action {
                let origin = displayOrigin ?? clock.now
                displayOrigin = origin
                displays.append((Self.milliseconds(clock.now - origin), source, marked.text))
            }
        }
    }

    /// - Parameter defers: 打っているあいだの変換を裏で求めるか(アプリと同じ)．false なら今までどおりキーの処理の中で待つ
    init(session: InputSession, service: (any EvaluationTypoService)?, settings: Settings, defers: Bool, prepares: Bool = true) {
        self.prepares = prepares
        self.session = session
        self.service = service
        self.settings = settings
        if defers {
            session.setConversionArrivalHandler { [weak self] in self?.conversionArrived() }
        }
    }

    private func conversionArrived() {
        record(measure("届いた変換を出す") { session.conversionDidArrive(context: lastContext) }, source: "届")
        if session.needsFollowUpsAfterArrival {
            followUpTask?.cancel()
            runFollowUps(context: lastContext)
        }
        if !session.awaitsConversion, let since = pendingSince {
            conversionLags.append(Self.milliseconds(clock.now - since))
            pendingSince = nil
        }
    }

    private func measure<T>(_ kind: String, _ work: () -> T) -> T {
        let start = clock.now
        let value = work()
        steps[kind, default: []].append(Self.milliseconds(clock.now - start))
        stepObserver?()
        return value
    }

    nonisolated static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
    }

    /// キーを 1 つ処理する(HajimeInputController.handle と同じ順)．キーの処理そのものの時間を返す
    func press(_ key: KeyEvent.Key, _ modifiers: KeyEvent.Modifiers = []) -> Double {
        followUpTask?.cancel()
        followUpTask = nil
        // アプリと同じく，入力位置の前の文字は決まった長さまでしか渡さない(InputContextProvider)
        let context = InputContext(precedingText: session.isComposing ? nil : String((leftContext + committed).suffix(DefaultSettings.maximumLeftContextLength)))
        let start = clock.now
        let cpuStart = measuresCPUTime ? processCPUMilliseconds() : 0
        let result = session.handle(KeyEvent(key, modifiers: modifiers), context: context)
        let elapsed = measuresCPUTime ? processCPUMilliseconds() - cpuStart : Self.milliseconds(clock.now - start)
        for action in result.actions { if case .commit(let value) = action { committed += value } }
        // エンジンが扱わずにアプリへ渡した Space(半角の空白)は，アプリが入力欄に入れる．次の左の文脈に入るように同じく足す
        if !result.handled, key == .space, modifiers.isEmpty { committed += " " }
        record(result.actions, source: "鍵")
        lastContext = context
        if session.awaitsConversion {
            if pendingSince == nil { pendingSince = start }
        } else {
            pendingSince = nil
        }
        runFollowUps(context: context)
        scheduleSettle(context: context)
        return elapsed
    }

    /// 確定済みの文字を変換し直す(アプリが，選んでいる文字と，その読みを渡したときと同じ)
    func reconvert(_ text: String, reading: String) {
        let context = InputContext()
        lastContext = context
        record(session.reconvert(text, reading: reading, context: context), source: "再")
        runFollowUps(context: context)
        scheduleSettle(context: context)
    }

    private func runFollowUps(context: InputContext) {
        let steps = session.followUps(context: context)
        guard !steps.isEmpty || session.awaitsWorkAfterShowing else { return }
        followUpTask = Task { @MainActor [weak self] in
            for step in steps {
                await Task.yield()
                guard !Task.isCancelled, let self else { return }
                self.record(self.measure("あとから足す") { step() }, source: "足")
                if self.session.awaitsShownScoring { guard await self.fuse() else { return } }
            }
            if let self, self.session.awaitsWorkAfterShowing { _ = await self.fuse() }
        }
    }

    /// 裏で求めている変換が届くまで待つ(アプリの HajimeInputController と同じ)．待つあいだメインスレッドは空いている．取り消されたら false
    private func waitUntil(_ isReady: () -> Bool) async -> Bool {
        guard prepares else { return true }
        while !isReady() {
            try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            if Task.isCancelled { return false }
        }
        return true
    }

    /// 合議を，推論を待たずに進める(HajimeInputController.fuse と同じ)．until を過ぎたら途中でやめて false を返す(続きは次に呼んだときに進める)
    private func fuse(until: ContinuousClock.Instant? = nil) async -> Bool {
        while !session.prepareWarming() || session.awaitsFusion {
            if let until, ContinuousClock.now >= until { return false }
            let progress = session.prepareWarming() ? measure("合議") { session.continueFusion() } : .waiting
            if progress == .finished { break }
            if progress == .waiting { try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval)) } else { await Task.yield() }
            if Task.isCancelled { return false }
        }
        return true
    }

    /// 候補の並べ替えに使う点数を，推論を待たずに求める．until を過ぎたら途中でやめて false を返す
    private func score(focusedOnly: Bool = false, until: ContinuousClock.Instant? = nil) async -> Bool {
        while !Task.isCancelled {
            if let until, ContinuousClock.now >= until { return false }
            switch measure("採点の先読み", { session.continueScoring(focusedOnly: focusedOnly) }) {
            case .waiting: try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            case .advanced: await Task.yield()
            case .finished: return true
            }
        }
        return false
    }

    /// 打ち間違いの訂正を前もって求め始める(合議を終えてから)
    private func startPrefetch() {
        guard followsClock, prefetchTask == nil, let service, let request = session.prefetchRequest else { return }
        prefetchTask = Task { await service.prefetch(forKeys: request.keys, leftContext: request.leftContext) }
    }

    private func warmLattice() async {
        guard await fuse(), await score(focusedOnly: true) else { return }
        startPrefetch()
        guard await waitUntil({ session.preparesWarmingSteps() }) else { return }
        for step in session.latticeWarmingSteps {
            await Task.yield()
            guard !Task.isCancelled, await waitUntil({ session.preparesWarming(step) }) else { return }
            measure("先読み") { step() }
        }
        _ = await score()
    }

    private func scheduleSettle(context: InputContext) {
        settleTask?.cancel()
        settleTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        guard followsClock else {
            // 裏へ回した変換は，待っている waitUntilQuiet のために済ませる
            if session.awaitsDeferredConversion { measure("追いかける変換") { session.performDeferredConversion() } }
            return
        }
        let settles = session.awaitsSettle
        guard settles || session.awaitsReview else { return }
        let settleDelay = settings.liveConversionDelay
        let correctionDelay = settings.correctionDelay
        settleTask = Task { @MainActor [weak self] in
            let start = ContinuousClock.now
            if let self, self.session.awaitsDeferredConversion {
                try? await Task.sleep(for: .seconds(DefaultSettings.deferredConversionPollInterval))
                guard !Task.isCancelled else { return }
                self.measure("追いかける変換") { self.session.performDeferredConversion() }
                await self.warmLattice()
            }
            if let self {
                try? await Task.sleep(until: start + .seconds(self.fusionStartDelay), clock: .continuous)
                guard !Task.isCancelled else { return }
                let end = start + .seconds(settleDelay)
                if await self.fuse(until: end), await self.score(focusedOnly: true, until: end) { self.startPrefetch() }
                guard !Task.isCancelled else { return }
            }
            if settles {
                try? await Task.sleep(until: start + .seconds(settleDelay), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                guard await self.waitUntil({ self.session.prepareSettle() }) else { return }
                self.record(self.measure("止まったとき") { self.session.settle(context: context) }, source: "止")
                await self.warmLattice()
            }
            guard let self else { return }
            guard self.session.awaitsReview else {
                await self.reread(since: start, context: context)
                return
            }
            try? await Task.sleep(until: start + .seconds(correctionDelay), clock: .continuous)
            guard !Task.isCancelled else { return }
            if let request = self.session.correctionRequest, let service = self.service {
                let prefetch = self.prefetchTask
                let corrections = await Deadline.run(seconds: self.settings.reviewCorrectionTimeout) {
                    await prefetch?.value
                    return await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
                }
                guard !Task.isCancelled else { return }
                guard let corrections else {
                    self.session.skipReview()
                    return
                }
                self.session.provideCorrections(corrections)
            }
            self.record(self.measure("見直し") { self.session.review(context: context) }, source: "見")
            await self.warmLattice()
            await self.reread(since: start, context: context)
        }
    }

    /// 読み直し(HajimeInputController.rereadAfterPause と同じ順)
    private func reread(since start: ContinuousClock.Instant, context: InputContext) async {
        guard !Task.isCancelled, session.awaitsRereading else { return }
        try? await Task.sleep(until: start + .seconds(settings.rereadingDelay), clock: .continuous)
        while !Task.isCancelled, session.awaitsRereading {
            guard ContinuousClock.now - start <= .seconds(settings.rereadingDelay + DefaultSettings.rereadingPatience) else {
                session.skipRereading()
                return
            }
            switch measure("読み直し", { session.advanceRereading(context: context) }) {
            case .waiting: try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            case .finished(let actions): record(actions, source: "読")
            }
        }
    }

    /// 裏の変換が届くまで待つ上限(ミリ秒)．決まった間隔で打たない評価の道具が使う．
    /// 100 では，混んだ機械で待ちきれずに次のキーを打つことがあり，同じプログラムでも候補の一覧が回ごとに変わった
    nonisolated static let quietLimit = 600_000.0

    /// 裏で求めている変換が届き，打鍵の合間の変換も済むまで待つ．limit(ミリ秒)たっても済まなければ戻る．
    /// 打鍵の間隔より速く済む処理を待つ時間を省いて，決まった間隔で打ったときと同じ順に進めるために使う(--evaluate-typing)
    func waitUntilQuiet(limit: Double) async {
        let end = clock.now + .milliseconds(Int(limit))
        await followUpTask?.value
        while session.awaitsConversion || session.awaitsDeferredConversion, clock.now < end {
            try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
        }
        await followUpTask?.value
    }

    /// 打鍵が止まったときの表示を出す前に，別のモデルとの合議だけを求め終える(--evaluate-stability)
    func finishFusion() async { _ = await fuse() }

    /// 打鍵が止まったときの表示だけを出し，合議は求めない(--evaluate-stability)
    func settleOnly() async {
        guard session.awaitsSettle else { return }
        _ = await waitUntil { session.prepareSettle() }
        record(measure("止まったとき") { session.settle(context: lastContext) }, source: "止")
    }

    /// 今の読みの AI の変換が裏で求め終わり，表示に出るまで待つ(打鍵は止まったことにしない)．limit(ミリ秒)たっても済まなければ戻る(--evaluate-flicker)
    func waitUntilRefined(limit: Double) async {
        let end = clock.now + .milliseconds(Int(limit))
        while !session.prepareSettle(), clock.now < end { try? await Task.sleep(for: .milliseconds(1)) }
    }

    /// 打ち終えたあとの処理(打鍵が止まったときの表示．reviews なら打ち間違いの見直しも)を，設定の待ち時間を置かずに順に済ませる．
    /// 訂正は時間を切らずに待つ(負荷で結果を変えないため)．
    /// アプリと同じく，それぞれのあとに先読み(合議を含む)も済ませる．合議で第 1 候補が替われば，組み立て中の文字も出し直される
    func finishPause(reviews: Bool) async {
        stop()
        let context = lastContext
        if session.awaitsDeferredConversion {
            measure("追いかける変換") { session.performDeferredConversion() }
            await warmLattice()
        }
        if session.awaitsSettle {
            _ = await waitUntil { session.prepareSettle() }
            record(measure("止まったとき") { session.settle(context: context) }, source: "止")
            await warmLattice()
        }
        guard reviews else { return }
        if session.awaitsReview {
            if let request = session.correctionRequest, let service {
                session.provideCorrections(await service.corrections(forKeys: request.keys, leftContext: request.leftContext))
            }
            record(measure("見直し") { session.review(context: context) }, source: "見")
            await warmLattice()
        }
        // 読み直し(設定の rereading)も，時間を切らずに最後まで進める
        while session.awaitsRereading {
            switch measure("読み直し", { session.advanceRereading(context: context) }) {
            case .waiting: try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            case .finished(let actions): record(actions, source: "読")
            }
        }
    }

    /// 打鍵が止まったあとの処理(設定の待ち時間を含む)と，届いた変換に続く処理がすべて済むまで待つ
    func waitUntilDone() async {
        while true {
            let settle = settleTask
            let follow = followUpTask
            await settle?.value
            await follow?.value
            // 待っているあいだに次の処理が始まっていれば，それも待つ
            if settle == settleTask, follow == followUpTask, !session.isComposing || !session.awaitsConversion { return }
            try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
        }
    }

    /// 別の入力欄に移る
    func leave() {
        let actions = session.deactivate()
        for action in actions { if case .commit(let value) = action { committed += value } }
        record(actions, source: "欄")
    }

    /// 前に呼んでから確定した文字
    func takeCommitted() -> String {
        defer { committedSinceTake = committed.count }
        return String(committed.dropFirst(committedSinceTake))
    }

    private var committedSinceTake = 0

    func stop() {
        settleTask?.cancel()
        followUpTask?.cancel()
        prefetchTask?.cancel()
    }

    struct Sample: Sendable {
        var handle: Double
        var latency: Double
        /// Space(変換)のキーか
        var isSpace = false
    }

    /// file の各行(ローマ字)を，intervals の間隔(ミリ秒)ごとに打ち，届いてから処理し終えるまでの時間をまとめて出す．
    /// 行の中の空白は Space(変換)，「⎋」は Esc，「⌫」は Backspace，行の終わりで Enter を押す
    static func run(file: String, intervals: [Double], engine: any ConversionEngine, service: (any EvaluationTypoService)?,
                    terms: (any TermDictionaryLookup)?, usesFusion: Bool, trace: Bool, traceThreshold: Double = 16, defers: Bool, pause: Double, printsText: Bool,
                    tracesDisplay: Bool = false, settleDelay: Double? = nil, correctionDelay: Double? = nil, prepares: Bool = true, rereads: Bool = false,
                    memoryReturnInterval: Int? = nil, measuresCPUTime: Bool = false, ledgerReadings: [String]? = nil) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }.map(String.init)
        var settings = DefaultSettings.settings
        if !usesFusion { settings.jinenModel = .off }
        if let settleDelay { settings.liveConversionDelay = settleDelay }
        if let correctionDelay { settings.correctionDelay = correctionDelay }
        settings.rereading = rereads
        let store = StaticSettings(settings)
        print("負荷: \(loadAverage())")
        // 英単語の見分けはアプリと同じ組み立てにする(英語の語の辞書の略語 usb なども英単語として見分ける．空の一覧だとアプリと違う道筋を測る)
        let spellChecker = languageEvaluationLexicon()
        // --ledger-readings <ファイル> で，直した変換の記録(文脈学習)を使う組み立てにして，ファイルの各行の読みの行を最大まで入れる(空のファイルなら記録は空．
        // 付けなければ，記録を使わない前の組み立てのまま)．行の読みは，打つ文のかなの 2〜4 字．評価用の読みで，実際の利用者の入力ではない
        var corrections: FileCorrectionLedgerStore?
        if let ledgerReadings {
            let store = FileCorrectionLedgerStore(
                fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-latency-ledger-\(UUID().uuidString)"), settings: store)
            let day = SystemCalendar(clock: { Date() }).now().dayNumber
            store.update { ledger in
                for (index, reading) in ledgerReadings.prefix(DefaultSettings.maximumCorrectionRecords).enumerated() {
                    _ = ledger.record(CorrectionRecord(source: .reselected, reading: reading, rejected: "語\(index)", chosen: "字\(index)", previous: .word("前の")), day: day)
                }
            }
            corrections = store
            print("記録: \(store.ledger.records.count) 行")
        }
        print("メモリー(組み立て前): \(residentKilobytes()) KB")
        for interval in intervals {
            let engineSession = engine.makeEvaluationSession()
            let englishTerms = EnglishTermCheck.appTerms(settings: store)
            let converter = SupplementedConverter(engineSession, settings: store, calendar: SystemCalendar(clock: { Date() }), terms: terms,
                                                  englishTerms: englishTerms, corrections: corrections)
            let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                    frequencies: EnglishTermCheck.frequencies), terms: englishTerms)
            let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: service,
                                       branchStations: true, groupsBranchSegments: true, calendar: corrections == nil ? nil : SystemCalendar(clock: { Date() }),
                                       scorer: engineSession, fusing: usesFusion ? engineSession : nil, corrections: corrections)
            let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: defers, prepares: prepares)
            // --left-context-text <文字列> で，打ち始める前の入力位置の前の文字(左の文脈)を決める
            if let index = CommandLine.arguments.firstIndex(of: "--left-context-text"), CommandLine.arguments.indices.contains(index + 1) {
                probe.leftContext = CommandLine.arguments[index + 1]
            }
            // 辞書とモデルを読み込ませる 1 文は数えない
            for key in "kyouhaiitenkidesu" { _ = probe.press(KeyEvent.Key.character(key)) }
            _ = probe.press(KeyEvent.Key.enter)
            probe.steps = [:]
            probe.conversionLags = []
            probe.tracesDisplay = tracesDisplay
            probe.measuresCPUTime = measuresCPUTime
            var handle: [Double] = []
            var latency: [Double] = []
            // 文の最初のキー(左の文脈を読む分が重なる)の処理の時間
            var firstHandle: [Double] = []
            var spaceHandle: [Double] = []
            var spaceLatency: [Double] = []
            // memoryReturnInterval の数の文を打つごとに，次の打ち始めと同時に空いたメモリーを返し，その文の初めの数打の時間をほかの文と比べる
            var firstKeys: [Bool: [Double]] = [:]
            for (lineIndex, line) in lines.enumerated() {
                let isReturned = memoryReturnInterval.map { lineIndex > 0 && lineIndex.isMultiple(of: $0) } ?? false
                // 打ち始めと重なったとき(いちばん待たせうる場合)を測る．アプリと同じく，メインスレッドの外で返す
                if isReturned { DispatchQueue.global(qos: .utility).async { FreedMemory.returnToSystem() } }
                // 「|」は打鍵の止まり(止まったあとの処理が動くあいだ待ってから，次のキーを打つ)
                // 「⎋」は Esc，「⌫」は Backspace(止まったあとに打ち足す・取り消す・消す流れを，アプリと同じ段取りで確かめるため)
                let keys: [KeyEvent.Key?] = line.map { character -> KeyEvent.Key? in
                    switch character {
                    case "|": nil
                    case " ": .space
                    case "⎋": .escape
                    case "⌫": .backspace
                    case "⇥": .tab
                    default: .character(character)
                    }
                } + [KeyEvent.Key.enter]
                let results: [Sample] = waitFor { await deliver(keys, every: interval, pause: pause, to: probe) }
                handle += results.map(\.handle)
                latency += results.map(\.latency)
                firstHandle += results.prefix(1).map(\.handle)
                spaceHandle += results.filter(\.isSpace).map(\.handle)
                spaceLatency += results.filter(\.isSpace).map(\.latency)
                if memoryReturnInterval != nil { firstKeys[isReturned, default: []] += results.prefix(10).map(\.latency) }
                if isReturned { print("  返しながら打った初めの 10 打: " + results.prefix(10).map { String(format: "%.1f", $0.latency) }.joined(separator: " ")) }
                if trace {
                    for (index, result) in results.enumerated() where result.latency > traceThreshold {
                        print(String(format: "  間隔 %.0f ms  キー %d  処理 %.1f ms  遅れ %.1f ms", interval, index + 1, result.handle, result.latency))
                    }
                }
                probe.stop()
                if tracesDisplay {
                    // 出し直すたびの時刻・きっかけ(鍵: キー，届: 届いた変換，止: 打鍵の止まり，見: 見直し，足: あとから足す)・文字
                    for display in probe.displays { print(String(format: "  %7.1f ms  ", display.time) + display.source + "  " + display.text) }
                    probe.displays = []
                    probe.displayOrigin = nil
                }
                if printsText { print("  確定: \(probe.takeCommitted())") }
                // 次の文の前に，止まったあとの処理を終わらせる
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
            print(String(format: "間隔 %.0f ms  キー %d", interval, handle.count))
            print((measuresCPUTime ? "  キーの処理(CPU) " : "  キーの処理      ") + summary(handle))
            print((measuresCPUTime ? "  文の最初のキー(CPU) " : "  文の最初のキー      ") + summary(firstHandle))
            print("  届いてからの遅れ " + summary(latency)
                  + String(format: "  16ms 超 %d  50ms 超 %d  100ms 超 %d", latency.filter { $0 > 16 }.count, latency.filter { $0 > 50 }.count,
                           latency.filter { $0 > 100 }.count))
            if !spaceHandle.isEmpty {
                print("  Space(\(spaceHandle.count) 回) キーの処理 " + summary(spaceHandle))
                print("  Space 届いてからの遅れ " + summary(spaceLatency))
            }
            if memoryReturnInterval != nil {
                print("  初めの 10 打: 返しながら " + summary(firstKeys[true] ?? []) + "  返さないとき " + summary(firstKeys[false] ?? []))
            }
            if let peak = peakResidentMegabytes() { print(String(format: "  メモリの最大(常駐) %.0f MB", peak)) }
            if defers { print("  変換が表示に出るまで " + summary(probe.conversionLags) + " (\(probe.conversionLags.count) 回)") }
            for (kind, values) in probe.steps.sorted(by: { $0.key < $1.key }) {
                print("  合間: \(kind) \(values.count) 回  " + summary(values))
            }
        }
    }

    /// このプロセスが使ったメモリ(常駐)の最大(MB)．Linux だけ．/proc/self/status の VmHWM
    static func peakResidentMegabytes() -> Double? {
        guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
              let line = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM:") }),
              let kilobytes = Double(line.split(whereSeparator: { $0 == " " || $0 == "\t" }).dropFirst().first ?? "") else { return nil }
        return kilobytes / 1024
    }

    private static func summary(_ values: [Double]) -> String {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return "なし" }
        func percentile(_ value: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * value))] }
        return String(format: "中央値 %.1f ms  95%% %.1f ms  99%% %.1f ms  最大 %.1f ms", percentile(0.5), percentile(0.95), percentile(0.99), sorted.last ?? 0)
    }

    /// このプロセスの常駐メモリー(KB)．Linux の /proc だけ．読めなければ 0
    private static func residentKilobytes() -> Int {
        guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
              let line = status.split(separator: "\n").first(where: { $0.hasPrefix("VmRSS:") }) else { return 0 }
        return Int(line.split(separator: " ").dropFirst().first ?? "") ?? 0
    }

    private static func loadAverage() -> String {
        #if os(Windows)
        // Windows には負荷の平均を返す関数が無い
        return "不明"
        #else
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return "不明" }
        return String(format: "%.1f", loads[0])
        #endif
    }

    /// キーを決まった時刻にメインスレッドへ届ける．届ける側はメインスレッドの外で待つので，メインスレッドが塞がっていれば届くのが遅れる
    private nonisolated static func deliver(_ keys: [KeyEvent.Key?], every interval: Double, pause: Double, to probe: TypingLatencyProbe) async -> [Sample] {
        let clock = ContinuousClock()
        var due = clock.now + .milliseconds(20)
        var results: [Sample] = []
        for key in keys {
            guard let key else {
                due += .milliseconds(Int(pause))
                continue
            }
            due += .milliseconds(Int(interval))
            try? await Task.sleep(until: due, clock: .continuous)
            let arrived = clock.now
            let handle = await MainActor.run { probe.press(key) }
            results.append(Sample(handle: handle, latency: milliseconds(clock.now - arrived), isSpace: key == .space))
        }
        return results
    }
}

/// このプロセスが使った CPU の時間(ミリ秒)．負荷の高い機械でも，前後を比べられるように使う
func processCPUMilliseconds() -> Double {
    #if os(Windows)
    // Windows には同じ関数が無いので，経った時間で代える
    return ProcessInfo.processInfo.systemUptime * 1000
    #else
    var time = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
    return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
    #endif
}
