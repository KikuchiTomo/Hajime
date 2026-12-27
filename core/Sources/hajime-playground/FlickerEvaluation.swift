import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 確定せずに打ち続けたあいだの，組み立て中の文字の移り変わりを書き出す(--evaluate-flicker)．
///
/// 前に出した所がかなと漢字を往復していないか，打っている途中の Enter で見えていた文がそのまま確定するか，
/// 打ち終えて止まったあとの表示・Space・Enter の結果が変更の前後で同じかを，出力どうしを比べて確かめる．文と操作ごとに 1 行の JSON を出す
@MainActor
enum FlickerEvaluation {
    struct Options {
        /// 打鍵の間隔(ミリ秒)
        var interval: Double
        /// 時間を置かず，1 キーごとに裏の変換(速い変換と AI の変換)がすべて届くのを待つ．AI の変換が必ず次のキーに間に合う PC と同じ順になり，マシンの負荷に依らない
        var stepped = false
        /// 打っている途中で Enter を押す所の数(文を等分した所)
        var commitPoints = 0
        /// 打ち終えて止まったあとに押すキー(space，enter)．打っているあいだの表示は space の行に出す
        var finishes: Set<String> = ["space", "enter"]
    }

    private struct Display: Encodable {
        var time: Double
        /// そのとき打ち終えていたキーの数
        var keys: Int
        var text: String
    }

    private struct Record: Encodable {
        var id: Int
        var kind: String
        var interval: Double
        var keys: Int
        var displays: [Display] = []
        /// キーが届いてから処理し終える(最初の表示を出す)まで(ミリ秒)
        var latencies: [Double] = []
        /// 打ち終えて止まったあとに見えていた文，または Enter の直前に見えていた文
        var shown = ""
        /// Enter で確定した文，または Space のあとの文
        var result = ""
        var candidates: [String] = []
    }

    @MainActor
    private final class Watch {
        var displays: [Display] = []
        var text = ""
        var candidates: [String] = []
        var keys = 0
        let start = ContinuousClock.now

        func observe(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let marked) where marked.text != text:
                    text = marked.text
                    displays.append(Display(time: TypingLatencyProbe.milliseconds(.now - start), keys: keys, text: text))
                case .showLattice(let panel): candidates = panel.columns.first(where: \.isFocused)?.alternatives ?? []
                case .showCandidates(let panel): candidates = panel.entries.map(\.text)
                case .hideCandidates: candidates = []
                default: break
                }
            }
        }
    }

    /// 途中で Enter を押すまでの待ち(ミリ秒)．速い変換だけが届いた所，AI の変換も届いた所などに当たるように散らす
    private static let commitDelays: [Double] = [2, 15, 30, 50, 75]

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, service: (any EvaluationTypoService)?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, options: Options) {
        let spellChecker = languageEvaluationLexicon()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            guard let keys = OperationEvaluation.typingKeys(for: item.reading, nasal: "nn")?.map(\.key) else { continue }
            /// count 個のキーを打つ．settles なら止まったあとの処理がすべて済むまで待つ
            func type(_ count: Int, kind: String, settles: Bool, delay: Double = 0, then key: KeyEvent.Key? = nil) {
                var settings = DefaultSettings.settings
                if !usesFusion { settings.jinenModel = .off }
                // 時間を置かずに打つときは，待っているあいだに「止まった」としない
                if options.stepped { settings.liveConversionDelay = 1000 }
                let made = TypingEvaluation.makeSession(settings: settings, engine: engine, service: service, terms: terms, usesFusion: usesFusion,
                                                        spellChecker: spellChecker, walksSegments: false)
                let probe = TypingLatencyProbe(session: made.session, service: service, settings: settings, defers: true)
                probe.leftContext = item.leftContext ?? ""
                let watch = Watch()
                probe.observer = { watch.observe($0) }
                var record = Record(id: index, kind: kind, interval: options.stepped ? 0 : options.interval, keys: count)
                record.latencies = waitFor { await press(Array(keys.prefix(count)), options: options, to: probe, watch: watch) }
                if settles {
                    _ = waitFor {
                        if options.stepped { await probe.finishPause(reviews: true) } else { await probe.waitUntilDone() }
                        return true
                    }
                } else if delay > 0 {
                    _ = waitFor { try? await Task.sleep(for: .milliseconds(Int(delay))); return true }
                }
                record.shown = watch.text
                if kind == "space" { record.displays = watch.displays }
                if let key {
                    _ = probe.takeCommitted()
                    _ = probe.press(key)
                    record.result = key == .enter ? probe.takeCommitted() : watch.text
                    record.candidates = Array(watch.candidates.prefix(9))
                }
                probe.stop()
                probe.observer = nil
                engine.resetLearning()
                if let line = try? encoder.encode(record) { print(String(decoding: line, as: UTF8.self)) }
                fflush(nil)
            }
            if options.finishes.contains("space") { type(keys.count, kind: "space", settles: true, then: .space) }
            if options.finishes.contains("enter") { type(keys.count, kind: "enter", settles: true, then: .enter) }
            for point in 0..<options.commitPoints {
                let count = keys.count * (point + 1) / options.commitPoints
                type(count, kind: "commit\(point)", settles: false, delay: commitDelays[(point + index) % commitDelays.count], then: .enter)
            }
        }
    }

    private nonisolated static func press(_ keys: [KeyEvent.Key], options: Options, to probe: TypingLatencyProbe, watch: Watch) async -> [Double] {
        let clock = ContinuousClock()
        var due = clock.now
        var latencies: [Double] = []
        for key in keys {
            if options.stepped {
                await probe.waitUntilRefined(limit: 5000)
            } else {
                due += .milliseconds(Int(options.interval))
                try? await Task.sleep(until: due, clock: .continuous)
            }
            let arrived = clock.now
            await MainActor.run {
                watch.keys += 1
                _ = probe.press(key)
            }
            latencies.append(TypingLatencyProbe.milliseconds(clock.now - arrived))
        }
        return latencies
    }
}
