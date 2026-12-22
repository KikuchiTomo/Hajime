import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 入力中の予測の操作の流れ．アプリと同じ入力セッションで，ローマ字を 1 キーずつ打ち，予測のウィンドウに出る予測を見て，
/// 期待する予測が出たら Tab で確定し，確定した文字を確かめる(ライブ変換のオン・オフ，入力中の予測の設定ごと)．
/// TSV は ローマ字・期待する確定の文字．出力には打った字と候補が入るので，手元にだけ置く
@MainActor
enum PredictionFlow {
    static func run(file: String, engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?, liveConversion: Bool, display: PredictionDisplay) throws {
        engine.waitForReadingIndex()
        let rows = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        var settings = DefaultSettings.settings
        settings.liveConversion = liveConversion
        settings.predictionDisplay = display
        settings.jinenModel = .off
        let spellChecker = languageEvaluationLexicon()
        var accepted = 0, offered = 0
        for row in rows where row.count >= 2 {
            let (session, _, _) = TypingEvaluation.makeSession(settings: settings, engine: engine, service: nil, terms: terms, usesFusion: false,
                                                                spellChecker: spellChecker, walksSegments: false)
            let probe = TypingLatencyProbe(session: session, service: nil, settings: settings, defers: false)
            var shown: Prediction?
            probe.observer = { actions in
                for action in actions { if case .showPrediction(let prediction) = action { shown = prediction } }
            }
            var result = "×"
            var firstShown: Int?
            var keys = 0
            for character in row[0] {
                Self.press(.character(character), on: probe)
                keys += 1
                if let shown, shown.typed + shown.completion == row[1] || shown.completion.hasSuffix(row[1]) || (shown.typed + shown.completion).hasSuffix(row[1]) {
                    firstShown = keys
                    Self.press(.tab, on: probe)
                    // 予測は読みを補って組み立て中のままにする設定があるので，Enter で確定する
                    var text = probe.takeCommitted()
                    if text.isEmpty {
                        Self.press(.enter, on: probe)
                        text = probe.takeCommitted()
                    }
                    if text.hasSuffix(row[1]) { result = "○" }
                    break
                }
            }
            probe.stop()
            offered += firstShown == nil ? 0 : 1
            accepted += result == "○" ? 1 : 0
            print("\(result)  \(row[0]) → \(row[1])  打鍵 \(firstShown.map(String.init) ?? "-")/\(row[0].count)")
        }
        print("Tab で期待どおりに確定: \(accepted) / \(rows.count)  (予測が出た: \(offered))")
    }

    /// キーを 1 つ押し，打っているあいだの続きの処理(予測を求めるなど)が落ち着くまで待つ
    private static func press(_ key: KeyEvent.Key, on probe: TypingLatencyProbe) {
        _ = waitFor { await Self.deliver(key, to: probe) }
    }

    private nonisolated static func deliver(_ key: KeyEvent.Key, to probe: TypingLatencyProbe) async -> Bool {
        _ = await MainActor.run { probe.press(key) }
        await probe.waitUntilQuiet(limit: TypingLatencyProbe.quietLimit)
        return true
    }
}
