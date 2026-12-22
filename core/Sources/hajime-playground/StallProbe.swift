import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 打鍵・取り消し・Space・Enter・欄の移動・モデルの手放しを混ぜて何回も流し，処理が止まらないかを確かめる(--stall-check <TSV>)．
/// 1 回ごとに，キーの種類ごとの待ち(届いてから処理し終えるまで)を集める．別のスレッドが進み具合を見て，30 秒進まなければ STALL と書く
@MainActor
enum StallProbe {
    /// 進み具合．見張りのスレッドが読む
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var step = "", changed = ContinuousClock.now, count = 0
        func note(_ step: String) { lock.withLock { self.step = step; changed = .now; count += 1 } }
        var current: (step: String, since: Duration, count: Int) { lock.withLock { (step, ContinuousClock.now - changed, count) } }
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// 待たせた時間(ミリ秒)を，押したものごとに集める
    private static var delays: [String: [Double]] = [:]

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, service: ZenzaiTypoService?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, rounds: Int, seed: UInt64, releases: Bool, slow: Double) {
        let progress = Progress()
        Thread.detachNewThread {
            var reported = -1
            while true {
                Thread.sleep(forTimeInterval: 1)
                let current = progress.current
                if current.since > .seconds(30), reported != current.count {
                    reported = current.count
                    print("STALL \(current.step) \(processTimes())")
                } else if reported != -1, reported != current.count {
                    print("RESUMED \(current.step)")
                    reported = -1
                }
            }
        }
        var generator = Generator(state: seed)
        var settings = DefaultSettings.settings
        if !usesFusion { settings.jinenModel = .off }
        let spellChecker = languageEvaluationLexicon()
        let typed = cases.compactMap { OperationEvaluation.typingKeys(for: $0.reading, nasal: "nn")?.map(\.key) }
        let scenarios = ["enter", "settle-enter", "review-cancel", "review-enter", "space-enter", "space-move", "escape", "leave"]
        for round in 0..<rounds {
            let scenario = scenarios[round % scenarios.count]
            let keys = typed[Int(generator.next() % UInt64(typed.count))]
            let (session, _, _) = TypingEvaluation.makeSession(settings: settings, engine: engine, service: service, terms: terms, usesFusion: usesFusion,
                                                               spellChecker: spellChecker, walksSegments: false)
            let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: true)
            let interval = Double(20 + generator.next() % 100)
            let wait = Double(generator.next() % 900)
            let label = "回 \(round) \(scenario)"
            progress.note(label)
            let release: @Sendable () async -> Void = {
                guard releases else { return }
                await MainActor.run { _ = engine.releaseIdleJinen(after: .zero) }
            }
            let result: [(String, Double)] = waitFor {
                var result: [(String, Double)] = []
                let clock = ContinuousClock()
                func press(_ key: KeyEvent.Key, _ name: String) async {
                    progress.note(label + " " + name)
                    let arrived = clock.now
                    let (handled, ran, queued) = await MainActor.run {
                        let before = mainThreadTimes()
                        let handled = probe.press(key)
                        let after = mainThreadTimes()
                        return (handled, after.ran - before.ran, after.queued - before.queued)
                    }
                    result.append((name, TypingLatencyProbe.milliseconds(clock.now - arrived)))
                    // 処理の時間のうち，メインスレッドが何かを待って止まっていた分(計算した時間と，CPU の順番を待った時間を引いた残り)
                    result.append((name + "/止まって待った分", max(0, handled - ran - queued)))
                    if handled >= 1000 { print(String(format: "内訳 %@ %@ 処理 %.0f = 計算 %.0f + CPU の順番待ち %.0f + 止まって待つ %.0f ms", label as NSString, name as NSString, handled, ran, queued, handled - ran - queued)) }
                    result.append((name + "/処理だけ", handled))
                }
                func pause(_ milliseconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(milliseconds * slow))) }
                var due = clock.now
                for (index, key) in keys.enumerated() {
                    due += .milliseconds(Int(interval))
                    try? await Task.sleep(until: due, clock: .continuous)
                    await press(key, "文字")
                    if index == keys.count / 2 { await release() }
                }
                switch scenario {
                case "enter":
                    await press(.enter, "Enter(すぐ)")
                case "settle-enter":
                    await pause(350 + wait)
                    await press(.enter, "Enter(止まったあと)")
                case "review-cancel":
                    // 見直しが動いている途中で次のキーを打つ．何度か繰り返す
                    for _ in 0..<3 {
                        await pause(700 + wait)
                        await press(.character("a"), "文字(見直しの途中)")
                    }
                    await press(.enter, "Enter(すぐ)")
                case "review-enter":
                    progress.note(label + " 見直し")
                    // 利用者は見直しを待たない．5 秒たっても済まなければ，途中で Enter を押す
                    let review = Task { await probe.finishPause(reviews: true) }
                    _ = await Deadline.run(seconds: 5) { await review.value }
                    review.cancel()
                    await press(.enter, "Enter(止まったあと)")
                case "space-enter":
                    await pause(wait)
                    await press(.space, "Space")
                    await release()
                    await press(.space, "Space(2 回目)")
                    await press(.enter, "Enter(変換中)")
                case "space-move":
                    await press(.space, "Space")
                    await pause(wait)
                    await press(.right, "矢印")
                    await press(.down, "矢印")
                    await press(.down, "矢印")
                    await press(.enter, "Enter(変換中)")
                case "escape":
                    await pause(400 + wait)
                    await press(.escape, "Esc")
                    await press(.character("k"), "文字")
                    await press(.character("a"), "文字")
                    await press(.backspace, "Backspace")
                    await press(.escape, "Esc")
                default:
                    await pause(wait)
                    await MainActor.run { probe.leave() }
                }
                progress.note(label + " 終わり")
                return result
            }
            probe.stop()
            for (name, delay) in result { delays[name, default: []].append(delay) }
            for (name, delay) in result where delay >= 1000 { print("SLOW \(label) \(name) \(Int(delay)) ms") }
            if (round + 1).isMultiple(of: 20) { print("進み \(round + 1) \(processTimes())") }
        }
        progress.note("全部終わり")
        print("終わり \(rounds) 回")
        print("待つ時間の上限に届いた回数: \(engine.overdueCount)")
        for (name, values) in delays.sorted(by: { $0.key < $1.key }) {
            let sorted = values.sorted()
            func at(_ part: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * part))] }
            print(String(format: "待ち %@ %d 回  中央値 %.0f  95%% %.0f  最大 %.0f ms  250ms超 %d  1秒超 %d", name as NSString, sorted.count, at(0.5), at(0.95),
                         sorted.last ?? 0, sorted.filter { $0 > 250 }.count, sorted.filter { $0 > 1000 }.count))
        }
    }

    /// メインスレッドが計算した時間と，CPU の順番を待った時間(ミリ秒)
    private nonisolated static func mainThreadTimes() -> (ran: Double, queued: Double) {
        let fields = (try? String(contentsOfFile: "/proc/self/schedstat", encoding: .utf8))?.split(whereSeparator: { $0 == " " || $0 == "\n" }) ?? []
        guard fields.count >= 2 else { return (0, 0) }
        return ((Double(fields[0]) ?? 0) / 1e6, (Double(fields[1]) ?? 0) / 1e6)
    }

    /// 全スレッドの CPU の時間と順番待ちの時間の合計(混雑と本物の停止を見分ける)
    private nonisolated static func processTimes() -> String {
        var cpu = 0.0, queued = 0.0
        for thread in (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? [] {
            let fields = (try? String(contentsOfFile: "/proc/self/task/\(thread)/schedstat", encoding: .utf8))?.split(whereSeparator: { $0 == " " || $0 == "\n" }) ?? []
            guard fields.count >= 2 else { continue }
            cpu += (Double(fields[0]) ?? 0) / 1e9
            queued += (Double(fields[1]) ?? 0) / 1e9
        }
        return String(format: "CPU %.1f 秒 順番待ち %.1f 秒", cpu, queued)
    }
}
