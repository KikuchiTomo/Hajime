import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 再変換を確かめる(--reconversions <表記・正しい読み・前の文字のタブ区切り>)．辞書の表記の索引で求めた読みの正答率と時間，
/// 分岐図と一覧のそれぞれで，元の文字が 1 番目に出るか・Enter と Esc のどちらでも元の文字に戻るかを数える．
/// --show を付けると，文ごとに読みと候補を出す
@MainActor
enum ReconversionEvaluation {
    static func run(path: String, dictionary: String, engine: HajimeConverterEngine, lexicon: WordListLexicon, shows: Bool, readingsOnly: Bool) throws {
        let directory = URL(fileURLWithPath: dictionary, isDirectory: true)
        let clock = ContinuousClock()
        let opened = clock.now
        guard let reader = EngineAssembly.makeSurfaceReadings(engine: engine, indexFile: directory.appendingPathComponent(DefaultSettings.surfaceIndexFileName)) else {
            print("表記の索引がありません(--write-converter-surface-index で作る)")
            return
        }
        print("索引を開く時間: \(clock.now - opened)")
        let rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        var first = 0, listed = 0, extra = 0, unreadable = 0
        var times: [Duration] = []
        var broken: [String: Int] = [:]
        for row in rows {
            let (text, expected, preceding) = (row[0], row.count > 1 ? row[1] : "", row.count > 2 ? row[2] : "")
            let start = clock.now
            let readings = reader.readings(of: text, after: preceding).map(\.reading)
            times.append(clock.now - start)
            first += readings.first == expected ? 1 : 0
            listed += readings.contains(expected) ? 1 : 0
            extra += max(readings.count - 1, 0)
            unreadable += readings.isEmpty ? 1 : 0
            if shows { print("\(text)  読み: \(readings.joined(separator: " / "))") }
            guard !readingsOnly, !readings.isEmpty else { continue }
            for presentation in [CandidatePresentation.automatic, .segmentList, .list] {
                for key in [Key.enter, .escape] {
                    let result = reconvert(text, preceding: preceding, presentation: presentation, key: key, engine: engine, lexicon: lexicon, reader: reader)
                    if shows, key == .enter { print("  \(presentation.rawValue): \(result.candidates.prefix(9).joined(separator: " "))") }
                    if result.committed != text { broken["\(presentation.rawValue) \(key)", default: 0] += 1; print("× \(text) → \(result.committed)(\(presentation.rawValue)，\(key))") }
                    if !result.shown { broken["\(presentation.rawValue) 1 番目", default: 0] += 1; print("× \(text) が 1 番目に出ない(\(presentation.rawValue))") }
                }
            }
        }
        times.sort()
        func percent(_ value: Int) -> String { String(format: "%.1f%%", Double(value) / Double(max(rows.count, 1)) * 100) }
        print("\(rows.count) 件: 第 1 の読み \(percent(first))，出す読みに含む \(percent(listed))，余分な読み \(String(format: "%.2f", Double(extra) / Double(max(rows.count, 1)))) 個/件，読めない \(unreadable) 件")
        if !times.isEmpty { print("読みを求める時間: 中央値 \(times[times.count / 2])，95% \(times[times.count * 95 / 100])，最大 \(times[times.count - 1])") }
        if !readingsOnly { print("元の文字に戻らない・1 番目に出ない: \(broken.isEmpty ? "なし" : "\(broken)")") }
    }

    private enum Key { case enter, escape }

    private static func reconvert(_ text: String, preceding: String, presentation: CandidatePresentation, key: Key, engine: HajimeConverterEngine,
                                  lexicon: WordListLexicon, reader: any SurfaceReadingLookup) -> (committed: String, shown: Bool, candidates: [String]) {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = presentation
        let store = StaticSettings(settings)
        let engineSession = engine.makeEvaluationSession()
        let converter = SupplementedConverter(engineSession, settings: store, calendar: SystemCalendar(clock: { Date() }))
        let session = InputSession(converter: converter, lexicon: lexicon, settings: store, scorer: engineSession, fusing: engineSession, surfaceReadings: reader)
        let context = InputContext(precedingText: preceding.isEmpty ? nil : preceding)
        var marked = "", candidates: [String] = [], shown = true
        func apply(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let value): marked = value.text
                case .showCandidates(let panel): candidates = panel.entries.map(\.text)
                case .showLattice(let panel): candidates = panel.columns.first { $0.isFocused }?.alternatives ?? []
                default: break
                }
            }
        }
        apply(session.reconvert(text, context: context))
        shown = marked == text
        for step in session.followUps(context: context) { apply(step()) }
        shown = shown && marked == text
        let committed = session.handle(KeyEvent(key == .enter ? .enter : .escape), context: context).actions
            .compactMap { if case .commit(let value) = $0 { value } else { nil } }.joined()
        return (committed, shown, candidates)
    }
}
