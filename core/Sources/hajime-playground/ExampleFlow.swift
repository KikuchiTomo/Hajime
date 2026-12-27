import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 公式サイト・使い方・初期設定に載せる例(打つもの → 出るもの)を，アプリと同じ組み立ての入力セッションで流し，載せたとおりに出るかを確かめる．
///
/// ファイルは 1 行に 1 つで，「打つもの<TAB>期待する文字<TAB>設定(任意)<TAB>載せている所(任意)」．期待する文字は，組み立て中の文字・候補・案内・予測・確定した文字のどこかに出れば合う．
/// 「&」で区切ればすべて，「|」で区切ればどれかが出れば合う．設定は既定の値から変えるものだけを JSON で書く．「# 」で始まる行は飛ばす．
/// 打つものの中の「|」は打鍵の止まり(打ち間違いの見直しまで進める)，空白は Space で，ほかの操作は keys の記号で書く．
/// 出力には打った字と候補が入るので，手元にだけ置く
@MainActor
enum ExampleFlow {
    private static let keys: [Character: (key: KeyEvent.Key, modifiers: KeyEvent.Modifiers)] = [
        " ": (.space, []), "⇥": (.tab, []), "⇤": (.tab, .shift), "→": (.right, []), "←": (.left, []), "↓": (.down, []), "↑": (.up, []),
        "⇧": (.up, .shift), "⎋": (.escape, []), "⌫": (.backspace, []), "⏎": (.enter, []),
    ]

    private final class Screen {
        var marked = MarkedText.empty
        var panel: CandidatePanel?
        var lattice: LatticePanel?
        var note: Note?
        var prediction: Prediction?
        var committed = ""

        func apply(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .commit(let value): committed += value
                case .setMarkedText(let value): marked = value
                case .showCandidates(let value): (panel, lattice) = (value, nil)
                case .showLattice(let value): (panel, lattice) = (nil, value)
                case .hideCandidates: (panel, lattice, note) = (nil, nil, nil)
                case .showNote(let value): note = value
                case .showPrediction(let value): prediction = value
                default: break
                }
            }
        }

        var text: String {
            var parts = ["文字[\(marked.segments.map(\.text).joined(separator: "｜"))]"]
            if let lattice, let column = lattice.columns.first(where: \.isFocused) {
                parts.append("ツリー[\(lattice.columns.map(\.text).joined(separator: "｜"))] 候補[\(column.alternatives.joined(separator: " / "))]")
            }
            if let panel { parts.append("一覧[\(panel.entries.map(\.text).joined(separator: " / "))]") }
            if let note { parts.append("案内[\(note.title) \(note.subject ?? "")]") }
            if let prediction { parts.append("予測[\(prediction.typed)｜\(prediction.completion)]") }
            if !committed.isEmpty { parts.append("確定[\(committed)]") }
            return parts.joined(separator: " ")
        }

        /// 今出ている文字のどれかが expected と同じか
        func shows(_ expected: String) -> Bool {
            var texts = [marked.text, committed, marked.segments.map(\.text).joined(separator: "｜")]
            texts += panel?.entries.map(\.text) ?? []
            texts += lattice?.columns.flatMap { [$0.text] + $0.alternatives } ?? []
            if let subject = note?.subject { texts.append(subject) }
            if let prediction { texts.append(prediction.typed + prediction.completion) }
            return texts.contains(expected)
        }
    }

    static func run(file: String, engine: AzooKeyConverterEngine, service: (any EvaluationTypoService)?, terms: (any TermDictionaryLookup)?,
                    emoji: any EmojiLooking, usesFusion: Bool) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("# ") }
        let spellChecker = languageEvaluationLexicon()
        let postalCodes = PostalCodeFile(url: URL(fileURLWithPath: "data/postal/postal-codes.tsv"))
        var passed = 0
        for line in lines {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 2 else { continue }
            var settings = DefaultSettings.settings
            if columns.count >= 3, !columns[2].isEmpty { settings = try overriding(settings, with: columns[2]) }
            if !usesFusion { settings.jinenModel = .off }
            let store = StaticSettings(settings)
            let englishTerms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
            let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                    frequencies: EnglishTermCheck.frequencies), terms: englishTerms)
            let calendar = SystemCalendar(clock: { Date() })
            // 前の例で学習した語を次の例に持ち込まない
            let engineSession = engine.makeEvaluationSession()
            let converter = SupplementedConverter(engineSession, settings: store, calendar: calendar, postalCodes: postalCodes, terms: terms, emoji: emoji,
                                                  lexicon: lexicon, englishTerms: englishTerms)
            let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: service, branchStations: true,
                                       groupsBranchSegments: true, calendar: calendar, scorer: engineSession, fusing: usesFusion ? engineSession : nil)
            let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: true)
            let screen = Screen()
            probe.observer = screen.apply
            var steps: [String] = []
            for character in columns[0] {
                if character == "|" {
                    waitFor {
                        await probe.waitUntilQuiet(limit: 60_000)
                        await probe.finishPause(reviews: true)
                    }
                    steps.append("|  \(screen.text)")
                } else if let operation = keys[character] {
                    _ = probe.press(operation.key, operation.modifiers)
                    waitFor { await probe.waitUntilQuiet(limit: 60_000) }
                    steps.append("\(character == " " ? "Space" : String(character))  \(screen.text)")
                } else {
                    let modifiers: KeyEvent.Modifiers = character.isUppercase ? .shift : []
                    _ = probe.press(.character(character), modifiers)
                }
            }
            waitFor { await probe.waitUntilQuiet(limit: 60_000) }
            probe.stop()
            let ok = columns[1].split(separator: "&").allSatisfy { all in all.split(separator: "|").contains { screen.shows(String($0)) } }
            if ok { passed += 1 }
            print("\(ok ? "○" : "×")\t\(columns[0])\t\(columns[1])\t\(screen.text)")
            for step in steps { print("    \(step)") }
            fflush(nil)
        }
        print("例のとおり: \(passed) / \(lines.count)")
    }

    /// 既定の設定のうち，JSON に書いた項目だけを変えたもの
    private static func overriding(_ settings: Settings, with json: String) throws -> Settings {
        var values = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any] ?? [:]
        for (key, value) in try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:] { values[key] = value }
        return try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: values))
    }
}
