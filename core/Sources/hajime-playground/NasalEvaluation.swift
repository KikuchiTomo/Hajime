import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 「nn」のあとの母音・y を な行のつもりで打った入力に，補正の提案が出るかを測る(--evaluate-nasal)．
///
/// 1 行は「打ったキー<TAB>標準の綴り(打ったとおりが正しければ =)<TAB>期待する文<TAB>種別」．
/// アプリと同じ道筋(英語の語の辞書・候補を足す変換器・訂正を別の変換器で求める)で，行ごとに 2 通りに流す．
/// - 打って止まる: 打鍵が止まって見直したあとに「もしかして」が出たか．出たら Tab で採用し，読みが標準の綴りの読みと同じかを見る
/// - 打って Space: 文節の候補に「修正」の印の付いた候補が何番目に出るか．その候補が標準の綴りの読みのものかを見る
/// どちらも，1 番目(止まったあとの表示と Space の直後の文)が，提案を採用する前は打ったとおりの読みから作られていることも数える
@MainActor
enum NasalEvaluation {
    private struct Row {
        var keys: String
        /// 標準の綴り．打ったとおりが正しい行は nil
        var standardKeys: String?
        var expected: [String]
        var kind: String
    }

    /// 1 行を流した結果
    private struct Outcome {
        /// 止まったあとの表示(提案を採用する前)
        var shown = ""
        /// 「もしかして」が出たか
        var suggested = false
        /// 採用したあとの読みが標準の綴りの読みか
        var suggestionCorrect = false
        /// 採用して Enter で確定した文
        var accepted = ""
        /// 見直しの時間
        var reviewTime = Duration.zero
        /// Space の直後の文
        var converted = ""
        /// 「修正」の印の候補が文節の何番目か(1 から)．無ければ nil
        var rank: Int?
        /// その候補が標準の綴りの読みのものか
        var candidateCorrect = false
        /// その候補を選んで Enter で確定した文
        var chosen = ""
    }

    static func run(file: String, engine: AzooKeyConverterEngine, service: ZenzaiTypoService?, hidesSuggestions: Bool) throws {
        let rows = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
            .compactMap { line -> Row? in
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard columns.count >= 4 else { return nil }
                return Row(keys: columns[0], standardKeys: columns[1] == "=" ? nil : columns[1],
                           expected: columns[2].split(separator: "|").map(String.init), kind: columns[3])
            }
        var settings = DefaultSettings.settings
        settings.inputStyle = .romaji
        if hidesSuggestions { settings.showsSuggestions = false }
        let store = StaticSettings(settings)
        let terms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
        let lexicon = EnglishTermLexicon(EnglishWordListLexicon(languageEvaluationLexicon(), words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                commonWords: EnglishWordFile(url: EnglishTermCheck.bundledCommonWordsURL)), terms: terms)
        func makeSession() -> InputSession {
            let converter = SupplementedConverter(engine.makeEvaluationSession(), settings: store, calendar: SystemCalendar(clock: { Date() }), englishTerms: terms)
            return InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: service)
        }
        var results: [(row: Row, outcome: Outcome)] = []
        for row in rows {
            var outcome = Outcome()
            pauseFlow(row, session: makeSession(), service: service, into: &outcome)
            engine.resetLearning()
            spaceFlow(row, session: makeSession(), service: service, into: &outcome)
            engine.resetLearning()
            results.append((row, outcome))
            let rank = outcome.rank.map(String.init) ?? "-"
            let suggestion = outcome.suggested ? (outcome.suggestionCorrect ? "示した(正)" : "示した(違)") : "示さない"
            let candidate = outcome.rank == nil ? "" : (outcome.candidateCorrect ? "(正)" : "(違)")
            print("\(row.kind)\t\(row.keys)\t\(outcome.shown)\t\(suggestion)\t\(outcome.accepted)\tSpace: \(outcome.converted)\t候補 \(rank)\(candidate)\t\(outcome.chosen)")
        }
        summarize(results)
    }

    /// 打って止まり，見直す．「もしかして」が出たら Tab で採用して確定する
    private static func pauseFlow(_ row: Row, session: InputSession, service: ZenzaiTypoService?, into outcome: inout Outcome) {
        var marked = ""
        var note: String?
        var committed = ""
        func apply(_ actions: [ClientAction]) {
            for action in actions {
                if case .setMarkedText(let value) = action { marked = value.text }
                if case .showNote(let shown) = action { note = shown.text }
                if case .commit(let value) = action { committed += value }
            }
        }
        for key in row.keys { apply(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) }
        var steps = 0
        while session.awaitsDeferredConversion, steps < DefaultSettings.maximumMixedWordKeys * 2 {
            session.performDeferredConversion()
            steps += 1
        }
        apply(session.settle(context: InputContext()))
        let clock = ContinuousClock()
        let start = clock.now
        if let service, let request = session.correctionRequest {
            session.provideCorrections(waitFor { await service.corrections(forKeys: request.keys, leftContext: request.leftContext) })
        }
        apply(session.review(context: InputContext()))
        outcome.reviewTime = clock.now - start
        outcome.shown = marked
        outcome.suggested = note?.hasPrefix("もしかして") == true
        guard outcome.suggested else { return }
        apply(session.handle(KeyEvent(.tab), context: InputContext()).actions)
        let accepted = marked
        // 採用したあとの読みは，字種をひらがなにして見る
        apply(session.handle(KeyEvent(.function(6)), context: InputContext()).actions)
        outcome.suggestionCorrect = row.standardKeys.map { KeyEditSearch.rawReading(of: $0) == marked } ?? false
        apply(session.handle(KeyEvent(.escape), context: InputContext()).actions)
        outcome.accepted = accepted
    }

    /// 打ってすぐ Space を押し，文節の候補から「修正」の印の候補を探して選ぶ
    private static func spaceFlow(_ row: Row, session: InputSession, service: ZenzaiTypoService?, into outcome: inout Outcome) {
        var marked = ""
        var committed = ""
        var panel: LatticePanel?
        var list: CandidatePanel?
        var awaits = false
        func apply(_ actions: [ClientAction]) {
            for action in actions {
                if case .setMarkedText(let value) = action { marked = value.text }
                if case .commit(let value) = action { committed += value }
                if case .showLattice(let value) = action { panel = value }
                if case .showCandidates(let value) = action { list = value }
                if case .awaitCorrections = action { awaits = true }
            }
        }
        func press(_ key: KeyEvent.Key) {
            apply(session.handle(KeyEvent(key), context: InputContext()).actions)
            for step in session.followUps(context: InputContext()) { apply(step()) }
        }
        for key in row.keys { apply(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) }
        press(.space)
        if awaits, let service, let request = session.lateCorrectionRequest {
            let corrections = waitFor { await service.corrections(forKeys: request.keys, leftContext: request.leftContext) }
            apply(session.applyLateCorrections(corrections, context: InputContext()))
            for step in session.followUps(context: InputContext()) { apply(step()) }
        }
        outcome.converted = marked
        let typedReading = KeyEditSearch.rawReading(of: row.keys)
        let standardReading = row.standardKeys.map { KeyEditSearch.rawReading(of: $0) }
        /// 「修正」の印の候補のうち，かなだけのもの(読み替えた文節の読み)が，標準の綴りの読みにあって打ったとおりの読みに無いか
        func isCorrect(_ texts: [String]) -> Bool {
            guard let standardReading else { return false }
            return texts.contains { standardReading.contains($0) && !typedReading.contains($0) }
        }
        // 文節ごとの一覧・文全体の一覧(分岐図を使わない設定)
        if panel == nil, let list {
            let marks = list.entries.enumerated().filter { $0.element.annotation == CandidatePanel.correctedAnnotation }
            guard let first = marks.first else { return }
            outcome.rank = first.offset + 1
            outcome.candidateCorrect = standardReading.map { reading in row.expected.contains(first.element.text) || first.element.text == reading } ?? false
            for _ in 0..<first.offset { press(.down) }
            press(.enter)
            outcome.chosen = committed
            return
        }
        // 分岐図: 文節を順に移り，注目している文節の候補から探す
        var visited: Set<Int> = []
        while let columns = panel?.columns, let index = columns.firstIndex(where: \.isFocused), visited.insert(index).inserted {
            let column = columns[index]
            if CommandLine.arguments.contains("--shows-candidates") {
                print("    文節 \(index + 1): " + column.alternatives.enumerated().map { offset, text in
                    text + (column.alternativeNotes.indices.contains(offset) ? column.alternativeNotes[offset].map { "[\($0)]" } ?? "" : "")
                }.joined(separator: " / "))
            }
            let marks = column.alternativeNotes.enumerated().filter { $0.element == CandidatePanel.correctedAnnotation }.map(\.offset)
            if let first = marks.first {
                outcome.rank = first + 1
                outcome.candidateCorrect = isCorrect(marks.map { column.alternatives[$0] })
                var presses = 0
                while panel?.columns.first(where: \.isFocused)?.selectedAlternative != first, presses < column.alternatives.count {
                    press(.down)
                    presses += 1
                }
                press(.enter)
                outcome.chosen = committed
                // 読み替えた文節のかなが候補に無いとき(漢字の候補と重なる字だけが出たとき)は，選んだ文で確かめる
                if !outcome.candidateCorrect, standardReading != nil, row.expected.contains(committed) { outcome.candidateCorrect = true }
                return
            }
            press(.right)
        }
    }

    private static func summarize(_ results: [(row: Row, outcome: Outcome)]) {
        func percent(_ count: Int, _ total: Int) -> String { total == 0 ? "-" : String(format: "%d / %d (%.1f%%)", count, total, Double(count) / Double(total) * 100) }
        var kinds: [String] = []
        for result in results where !kinds.contains(result.row.kind) { kinds.append(result.row.kind) }
        for kind in kinds {
            let group = results.filter { $0.row.kind == kind }
            let total = group.count
            let suggested = group.filter(\.outcome.suggested)
            let ranked = group.filter { $0.outcome.rank != nil }
            print("== 種別 \(kind): \(total) 行")
            if group.contains(where: { $0.row.standardKeys != nil }) {
                print("  「もしかして」が出た: \(percent(suggested.count, total))  そのうち読みが正しい: \(percent(suggested.filter(\.outcome.suggestionCorrect).count, suggested.count))")
                print("  採用して期待する文になった: \(percent(suggested.filter { $0.row.expected.contains($0.outcome.accepted) }.count, total))")
                print("  Space の候補に出た: \(percent(ranked.count, total))  そのうち読みが正しい: \(percent(ranked.filter(\.outcome.candidateCorrect).count, ranked.count))")
                print("  Space の候補を選んで期待する文になった: \(percent(ranked.filter { $0.row.expected.contains($0.outcome.chosen) }.count, total))")
            } else {
                print("  余計な「もしかして」: \(percent(suggested.count, total))")
                print("  余計な Space の候補: \(percent(ranked.count, total))")
                print("  止まったあとの表示が期待する文: \(percent(group.filter { $0.row.expected.contains($0.outcome.shown) }.count, total))")
            }
            let ranks = Dictionary(grouping: ranked.compactMap(\.outcome.rank), by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key }
            print("  Space の候補の順位: " + (ranks.isEmpty ? "-" : ranks.map { "\($0.key) 番目 \($0.value) 行" }.joined(separator: "  ")))
        }
        let times = results.map(\.outcome.reviewTime).sorted()
        if !times.isEmpty {
            print("見直しの時間 中央値: \(times[times.count / 2])  95%: \(times[min(times.count - 1, times.count * 95 / 100)])  最大: \(times[times.count - 1])")
        }
    }
}
