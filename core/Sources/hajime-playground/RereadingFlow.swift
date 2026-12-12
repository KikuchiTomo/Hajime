import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 打つ → 止まる → 示す → Tab・Esc・Space・Backspace・打ち足す → Enter の流れを本物のエンジンで動かし，
/// 見えている文と確定する文が同じかを確かめる．
///
/// 打鍵が止まったあとの処理は，待ち時間を置かずに最後まで済ませてから次のキーを打つ(マシンの負荷で結果を変えないため)．
/// 行はローマ字か，かなの読み(ローマ字に直して打つ)．「|」は打鍵の止まり，「⇥」は Tab，「⇤」は Shift+Tab，「→」「←」は矢印，「⎋」は Esc，「⌫」は Backspace，空白は Space．
/// 行の終わりで Enter を押す
@MainActor
enum RereadingFlow {
    /// 行の終わりの確定のしかた
    enum End: String {
        case enter, space, punctuation, leave
    }

    /// 今画面に出ているもの
    private final class Screen {
        var marked = MarkedText.empty
        var panel: CandidatePanel?
        var lattice: LatticePanel?

        func apply(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let value): marked = value
                case .showCandidates(let value): (panel, lattice) = (value, nil)
                case .showLattice(let value): (panel, lattice) = (nil, value)
                case .hideCandidates: (panel, lattice) = (nil, nil)
                default: break
                }
            }
        }

        /// 組み立て中の文字と，出しているウィンドウ．【】は注目している所，［］はほかの分かれた所
        var text: String {
            let body = marked.segments.map { segment in
                switch segment.style {
                case .focused: "【\(segment.text)】"
                case .correction: "［\(segment.text)］"
                case .reading, .converted: segment.text
                }
            }.joined()
            if let panel {
                let entries = panel.entries.enumerated().map { ($0.offset == panel.selectedEntry ? "*" : "") + $0.element.text }.joined(separator: " / ")
                return "\(body)   候補: \(entries)"
            }
            return lattice == nil ? body : body + "   分岐図"
        }
    }

    private enum Step {
        case pause
        /// 名前を出す操作のキー
        case operation(Character, KeyEvent)
        case key(KeyEvent)
    }

    private static func isTypable(_ character: Character) -> Bool { character.isASCII || character == "|" || keys[character] != nil }

    private static func step(_ character: Character) -> Step {
        if character == "|" { return .pause }
        return keys[character].map { .operation(character, KeyEvent($0.key, modifiers: $0.modifiers)) } ?? .key(KeyEvent(.character(character)))
    }

    private static let keys: [Character: (key: KeyEvent.Key, modifiers: KeyEvent.Modifiers)] = [
        " ": (.space, []), "⇥": (.tab, []), "⇤": (.tab, .shift), "→": (.right, []), "←": (.left, []), "⎋": (.escape, []), "⌫": (.backspace, []),
    ]

    /// - Parameters:
    ///   - suffix: どの行の終わりにも足すキー(「|⇥」なら，止まって Tab を押してから確定する)
    ///   - prints: キーごとの画面を出すか．false なら集計だけ
    ///   - interval: キーの間隔(ミリ秒)．0 なら間を置かない
    ///   - end: 行の終わりの確定のしかた
    ///   - rereads: 読み直しを使うか
    static func run(file: String, suffix: String, engine: AzooKeyConverterEngine, service: ZenzaiTypoService?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, prints: Bool, interval: Double = 0, end: End = .enter, rereads: Bool = true) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }.map { $0.split(separator: "\t").first.map(String.init) ?? "" }
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        settings.rereading = rereads
        settings.punctuationCommits = end == .punctuation
        if !usesFusion { settings.jinenModel = .off }
        let store = StaticSettings(settings)
        let spellChecker = languageEvaluationLexicon()
        var shown = 0, replaced = 0, skipped = 0
        var mismatches: [String] = []
        // 変換して見せた所が変わった文(かなで見せていた末尾だけが変換された文は含まない)
        var rewritten = 0
        for line in lines {
            guard let typed = line.allSatisfy(isTypable) ? line.map(step) : OperationEvaluation.typingKeys(for: line, nasal: "nn")?.map(Step.key) else {
                skipped += 1
                continue
            }
            let englishTerms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
            let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                    commonWords: EnglishWordFile(url: EnglishTermCheck.bundledCommonWordsURL)), terms: englishTerms)
            let engineSession = engine.makeSession()
            let converter = SupplementedConverter(engineSession, settings: store, calendar: SystemCalendar(clock: { Date() }), terms: terms,
                                                  englishTerms: englishTerms)
            let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: service,
                                       branchStations: true, groupsBranchSegments: true, scorer: engineSession, fusing: usesFusion ? engineSession : nil)
            let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: true)
            let screen = Screen()
            probe.observer = screen.apply
            if prints { print(line + suffix) }
            var sawChip = false
            var before = ""
            for item in typed + suffix.map(step) {
                if interval > 0 { RunLoop.main.run(until: Date().addingTimeInterval(interval / 1000)) }
                let name: String
                switch item {
                case .pause:
                    name = "|"
                    waitFor {
                        await probe.waitUntilQuiet(limit: 60_000)
                        await probe.finishPause(reviews: true)
                    }
                    if session.showsRereadingChip { sawChip = true }
                    before = screen.marked.text
                case .operation(let symbol, let event):
                    name = String(symbol)
                    _ = probe.press(event.key, event.modifiers)
                case .key(let event):
                    _ = probe.press(event.key, event.modifiers)
                    continue
                }
                if prints { print("  \(name)  \(screen.text)") }
            }
            if end == .space { _ = probe.press(.space) }
            var visible = screen.marked.text
            if sawChip { shown += 1 }
            if sawChip, visible != before { replaced += 1 }
            switch end {
            case .enter, .space: _ = probe.press(.enter)
            case .leave: probe.leave()
            case .punctuation:
                _ = probe.press(.character("."))
                visible += "。"
            }
            probe.stop()
            let committed = probe.takeCommitted()
            if prints { print("  確定  \(committed)") }
            if committed != visible {
                let body = end == .punctuation ? String(visible.dropLast()) : visible
                let converted = String(body.reversed().drop { $0.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) || $0.value == 0x30FC || "、。！？".unicodeScalars.contains($0) } }.reversed())
                let keeps = committed.hasPrefix(converted)
                if !keeps { rewritten += 1 }
                mismatches.append("\(keeps ? "かなだけ" : "変わった")\t\(line)\t\(visible)\t\(committed)")
            }
        }
        print("== 文 \(lines.count)，打てなかった行 \(skipped)，別の候補を示した文 \(shown)，止まったときから文が替わった文 \(replaced)，見えている文と確定した文が違う文 \(mismatches.count)(うち，変換して見せた所が変わった文 \(rewritten))")
        for line in mismatches { print("違う\t\(line)") }
    }
}
