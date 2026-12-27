import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 決まった間隔で打ち，打鍵が止まってから最後の文が決まるまでの時間と，そのとき見えている文・Space の候補・確定する文を出す(--evaluate-settling)．
///
/// 同じ文を打ち方ごとに別のセッションで打つ．時間による切り替え(--wait-for-models)の有無やコアの数を変えて流し，出力どうしを比べると，
/// 遅い環境で最後の答えが変わる割合が分かる．文ごとに 1 行の JSON を出す
@MainActor
enum SettlingEvaluation {
    /// 打ち終えたあとの操作
    enum Scenario: String, CaseIterable {
        /// 合間の処理がすべて済むまで待ち，見えている文と時間を記録してから Space(文節ごとの候補)
        case settled
        /// 同じく待ってから Space(文全体の候補の一覧)
        case settledList
        /// 合間の処理を待たずに，最後のキーから followDelay(既定は打鍵の間隔)たったら Space
        case space
        case spaceList
        /// 同じく待たずに Enter
        case enter

        var waits: Bool { self == .settled || self == .settledList }
        var presentation: CandidatePresentation { self == .settledList || self == .spaceList ? .list : .automatic }
    }

    private struct Record: Encodable {
        var id: Int
        var scenario: String
        var reading: String
        /// Enter か Space の前に見えていた文
        var shown: String
        /// 最後のキーから，見えている文が最後に替わるまで・合議を求め終えるまで・合間の処理がすべて済むまで(ミリ秒)
        var lastChange: Double?
        var fusionDone: Double?
        /// 合議で第 1 候補が決まるまで(並びを求め終える前に決まることがある)
        var firstDecided: Double?
        var allDone: Double?
        /// Space を押した直後の文，続く処理が済んだあとの文と候補(注目している文節か一覧の 1 ページ目)．Enter なら確定した文
        var first: String
        var text: String
        var candidates: [String]
        /// Space か Enter が届いてから処理し終えるまで(ミリ秒)
        var keyLatency: Double
        /// 打っているあいだの，キーが届いてから処理し終えるまでの最大(ミリ秒)
        var typingLatency: Double
    }

    /// 打っているあいだと止まったあとの記録
    @MainActor
    private final class Watch {
        var marked = MarkedText.empty
        var candidates: [String] = []
        var lastChange: ContinuousClock.Instant?
        var fusionDone: ContinuousClock.Instant?
        var firstDecided: ContinuousClock.Instant?

        func observe(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let text):
                    if text.text != marked.text { lastChange = .now }
                    marked = text
                case .showLattice(let panel): candidates = panel.columns.first(where: \.isFocused)?.alternatives ?? []
                case .showCandidates(let panel): candidates = panel.entries.map(\.text)
                case .hideCandidates: candidates = []
                default: break
                }
            }
        }
    }

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, service: (any EvaluationTypoService)?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, interval: Double, followDelay: Double, scenarios: [Scenario]) {
        let spellChecker = languageEvaluationLexicon()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        print("# 使う jinen: \(engine.resolvedJinenVariant.map { "\($0)" } ?? "なし")")
        for (index, item) in cases.enumerated() {
            guard let keys = OperationEvaluation.typingKeys(for: item.reading, nasal: "nn")?.map(\.key) else { continue }
            for scenario in scenarios {
                var settings = DefaultSettings.settings
                if !usesFusion { settings.jinenModel = .off }
                settings.candidatePresentation = scenario.presentation
                let made = TypingEvaluation.makeSession(settings: settings, engine: engine, service: service, terms: terms, usesFusion: usesFusion,
                                                        spellChecker: spellChecker, walksSegments: false)
                let probe = TypingLatencyProbe(session: made.session, service: service, settings: settings, defers: true)
                probe.leftContext = item.leftContext ?? ""
                let watch = Watch()
                probe.observer = { watch.observe($0) }
                probe.stepObserver = {
                    if watch.firstDecided == nil, made.fusing.hasDecidedFirst(for: item.reading) { watch.firstDecided = .now }
                    if watch.fusionDone == nil, made.fusing.hasFusion(for: item.reading) { watch.fusionDone = .now }
                }
                let typed = waitFor { await type(keys, every: interval, to: probe) }
                var record = Record(id: index, scenario: scenario.rawValue, reading: item.reading, shown: "", first: "", text: "", candidates: [],
                                    keyLatency: 0, typingLatency: typed.latency)
                if scenario.waits {
                    _ = waitFor { await probe.waitUntilDone(); return true }
                    record.allDone = TypingLatencyProbe.milliseconds(.now - typed.last)
                    record.fusionDone = watch.fusionDone.map { TypingLatencyProbe.milliseconds($0 - typed.last) }
                    record.firstDecided = watch.firstDecided.map { TypingLatencyProbe.milliseconds($0 - typed.last) }
                    record.lastChange = watch.lastChange.map { TypingLatencyProbe.milliseconds($0 - typed.last) }
                } else {
                    _ = waitFor { try? await Task.sleep(until: typed.last + .milliseconds(Int(followDelay)), clock: .continuous); return true }
                }
                record.shown = watch.marked.text
                _ = probe.takeCommitted()
                record.keyLatency = waitFor { await type([scenario == .enter ? .enter : .space], every: 0, to: probe).latency }
                record.first = watch.marked.text
                _ = waitFor { await probe.waitUntilDone(); return true }
                record.text = scenario == .enter ? probe.takeCommitted() : watch.marked.text
                record.candidates = watch.candidates
                probe.stop()
                probe.observer = nil
                probe.stepObserver = nil
                engine.resetLearning()
                if let line = try? encoder.encode(record) { print(String(decoding: line, as: UTF8.self)) }
                fflush(nil)
            }
        }
    }

    /// キーを決まった間隔で届ける．最後のキーが届いた時刻と，届いてから処理し終えるまでの時間の最大(ミリ秒)を返す
    private nonisolated static func type(_ keys: [KeyEvent.Key], every interval: Double, to probe: TypingLatencyProbe) async
        -> (last: ContinuousClock.Instant, latency: Double) {
        let clock = ContinuousClock()
        var due = clock.now
        var last = due
        var longest = 0.0
        for key in keys {
            due += .milliseconds(Int(interval))
            try? await Task.sleep(until: due, clock: .continuous)
            last = clock.now
            _ = await MainActor.run { probe.press(key) }
            longest = max(longest, TypingLatencyProbe.milliseconds(clock.now - last))
        }
        return (last, longest)
    }
}
