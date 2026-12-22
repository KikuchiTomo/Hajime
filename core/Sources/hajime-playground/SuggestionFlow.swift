import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 入力中の候補のウィンドウの操作の流れ．アプリと同じ入力セッションで，筋書きを 1 打ずつ流し，打つたびに
/// 入力中の候補のウィンドウ・予測のウィンドウ・組み立て中の文字・確定した文字を出す．
/// 筋書きは 1 行に 1 つ．空白で区切った語で，<tab> <down> <up> <enter> <esc> <space> <bs> は特別なキー，ほかは 1 文字ずつ打つ(数字も 1 文字ずつ打つ)．
/// 出力には打った字と候補が入るので，手元にだけ置く
@MainActor
enum SuggestionFlow {
    static func run(file: String, engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?, liveConversion: Bool) throws {
        engine.waitForReadingIndex()
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        var settings = DefaultSettings.settings
        settings.liveConversion = liveConversion
        settings.suggestionDisplay = .always
        settings.jinenModel = .off
        let spellChecker = languageEvaluationLexicon()
        for line in lines {
            let (session, _, _) = TypingEvaluation.makeSession(settings: settings, engine: engine, service: nil, terms: terms, usesFusion: false,
                                                                spellChecker: spellChecker, walksSegments: false)
            let probe = TypingLatencyProbe(session: session, service: nil, settings: settings, defers: false)
            var marked = ""
            var panel: CandidatePanel?
            var shownPanels: [CandidatePanel] = []
            var prediction: Prediction?
            var actionCount = 0
            probe.observer = { actions in
                for action in actions {
                    switch action {
                    case .setMarkedText(let value): marked = value.text
                    case .showCandidates(let value): panel = value; shownPanels.append(value)
                    case .hideCandidates: panel = nil
                    case .showPrediction(let value): prediction = value
                    default: break
                    }
                    actionCount += 1
                }
            }
            print("== \(line)")
            var all = ""
            for word in line.split(separator: " ").map(String.init) {
                let keys: [(String, KeyEvent.Key)]
                switch word {
                case "<tab>": keys = [(word, .tab)]
                case "<down>": keys = [(word, .down)]
                case "<up>": keys = [(word, .up)]
                case "<enter>": keys = [(word, .enter)]
                case "<esc>": keys = [(word, .escape)]
                case "<space>": keys = [(word, .space)]
                case "<bs>": keys = [(word, .backspace)]
                default: keys = word.map { (String($0), .character($0)) }
                }
                for (name, key) in keys {
                    let before = panel
                    let beforeCount = shownPanels.count
                    _ = waitFor { await deliver(key, to: probe) }
                    let committed = probe.takeCommitted()
                    all += committed
                    let change: String
                    switch (before, panel) {
                    case (nil, nil): change = "窓なし"
                    case (nil, _?): change = "窓が出た"
                    case (_?, nil): change = "窓が消えた"
                    case (let a?, let b?): change = a == b ? "窓は同じ" : "窓が変わった"
                    }
                    let entries = panel.map { value in
                        value.entries.enumerated().map { ($0.offset == value.selectedEntry ? "▶" : "") + $0.element.text }.joined(separator: " ")
                    } ?? "-"
                    let sent = shownPanels.count - beforeCount
                    print("  \(name.padding(toLength: 7, withPad: " ", startingAt: 0)) 表示[\(marked)] \(change)(送った表示 \(sent) 回) 窓[\(entries)]"
                          + (prediction.map { " 予測[\($0.typed)|\($0.completion)]" } ?? "") + (committed.isEmpty ? "" : " 確定[\(committed)]"))
                }
            }
            print("   → 確定した文字合計[\(all)] 残っている表示[\(marked)]")
            probe.stop()
        }
    }

    private nonisolated static func deliver(_ key: KeyEvent.Key, to probe: TypingLatencyProbe) async -> Bool {
        _ = await MainActor.run { probe.press(key) }
        await probe.waitUntilQuiet(limit: TypingLatencyProbe.quietLimit)
        return true
    }
}
