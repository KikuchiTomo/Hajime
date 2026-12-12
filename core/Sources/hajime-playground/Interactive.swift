import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// ローマ字の行を打つと，ライブ変換・候補の一覧・分岐図の結果を出す
@MainActor
enum Interactive {
    static func run(engine: AzooKeyConverterEngine, emoji: any EmojiLooking) {
        let spellChecker = languageEvaluationLexicon()
        func session(_ presentation: CandidatePresentation) -> InputSession {
            var settings = DefaultSettings.settings
            settings.candidatePresentation = presentation
            let store = StaticSettings(settings)
            // 英語の語の辞書(R-24)は，リポジトリの頭で動かしたときに data/ から読む(make try)
            let terms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
            return InputSession(converter: SupplementedConverter(engine.makeEvaluationSession(), settings: store, calendar: SystemCalendar(clock: { Date() }), emoji: emoji,
                                                                 englishTerms: terms),
                                lexicon: EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                         commonWords: EnglishWordFile(url: EnglishTermCheck.bundledCommonWordsURL)), terms: terms), settings: store)
        }

        print("ローマ字を打って Enter．空の行で終わります．例: kyouhaiitenkidesune / pthon / konnnitiha")
        while true {
            print("hajime> ", terminator: "")
            guard let line = readLine(), !line.isEmpty else { break }
            let list = session(.list)
            let lattice = session(.automatic)
            var marked = MarkedText.empty
            // 2 つのセッションを 1 キーずつ交互に動かすと，同じエンジンの状態を行き来して実機と違う結果になるので，順に打つ
            for character in line {
                marked = markedText(in: list.handle(KeyEvent(.character(character)), context: InputContext())) ?? marked
            }
            let corrected = marked.segments.contains { $0.style == .correction }
            print("  ライブ変換: \(marked.text)\(corrected ? "  (補正しました．Space で入力のままに戻ります)" : "")")
            for action in list.handle(KeyEvent(.down), context: InputContext()).actions {
                guard case .showCandidates(let panel) = action else { continue }
                let entries = panel.entries.enumerated().map { "\($0.offset + 1) \($0.element.text)" }
                print("  一覧:       \(entries.joined(separator: "  "))")
            }
            for character in line {
                _ = lattice.handle(KeyEvent(.character(character)), context: InputContext())
            }
            for action in lattice.handle(KeyEvent(.space), context: InputContext()).actions {
                guard case .showLattice(let grid) = action else { continue }
                // 幹(文)を ─ でつなぎ，迷う文節に ⑂ を付ける．注目している文節の枝を下に並べる
                let trunk = grid.columns.map { ($0.isFocused ? "[\($0.text)]" : $0.text) + ($0.isUncertain ? "⑂" : "") }
                print("  分岐図:     \(trunk.joined(separator: " ─ "))")
                if let note = grid.note { print("    \(note.text)") }
                for column in grid.columns {
                    if column.isFocused {
                        print("    ↑ 字種: \(column.variants.joined(separator: " / "))")
                        print("    ↓ 候補: \(column.alternatives.enumerated().map { "\($0.offset + 1) \($0.element)" }.joined(separator: "  "))")
                    } else if let preview = column.preview {
                        print("    \(column.text) の次の候補: \(preview)")
                    }
                }
            }
            // 後ろの文節へ移りながら，文節ごとの候補を出す(あとから求める候補も求めてから出す)
            var shown = Set<Int>()
            for _ in 0..<line.count {
                var grid: LatticePanel?
                for action in lattice.handle(KeyEvent(.right), context: InputContext()).actions {
                    if case .showLattice(let value) = action { grid = value }
                }
                for step in lattice.followUps(context: InputContext()) {
                    for action in step() { if case .showLattice(let value) = action { grid = value } }
                }
                guard let grid, let index = grid.columns.firstIndex(where: \.isFocused), shown.insert(index).inserted else { break }
                let column = grid.columns[index]
                print("    文節 \(index + 1) [\(column.text)] の候補: \(column.alternatives.enumerated().map { "\($0.offset + 1) \($0.element)" }.joined(separator: "  "))")
            }
        }
    }

    private static func markedText(in result: KeyResult) -> MarkedText? {
        result.actions.compactMap { action -> MarkedText? in
            if case .setMarkedText(let text) = action { return text }
            return nil
        }.last
    }
}
