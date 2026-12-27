import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 初期設定ウィザードの見本の場面を本物のエンジンで動かし，キーを打つたびに画面に出ているものを出す(--onboarding <筋書き>)．
///
/// 筋書きは tools/onboarding/scenes.py が design/onboarding/pages.json から作り，出たものを見本と比べるか，見本に書き込む．ここは場面の書き方を知らず，打つだけにする．
/// 組み立ては hajime-engine-host と同じで，学習は空のまま変えない．日付は筋書きの今の時刻にする
@MainActor
enum OnboardingReplay {
    private struct Script: Decodable {
        struct Run: Decodable {
            let id: String
            /// 既定の設定に重ねる値
            let settings: [String: JSONValue]
            /// 利用者がファイルから取り込んだ語
            let imports: [ImportedEntry]?
            let steps: [Step]
        }

        struct ImportedEntry: Decodable {
            let reading: String
            let word: String
            /// 品詞．書かなければ名詞
            let wordClass: WordClass?
        }

        struct Step: Decodable {
            /// 新しい入力欄で打ち始める
            let fresh: Bool?
            /// 1 字ずつ打つ文字
            let text: String?
            /// 押すキー(修飾キーは前に並べる)
            let keys: [String]?
            /// 選んで変換し直す，確定済みの文字と，その読み
            let reconvert: ImportedEntry?
        }

        /// 今の時刻(1970 年からの秒)
        let now: Double
        let runs: [Run]
    }

    private enum ScriptError: Error {
        case unknownKey(String)
        case noSearchTables
    }

    /// 探索のデータを読んだ結果を，読んだスレッドから受け取る
    private final class LoadResult: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Result<Void, SearchTables.LoadError>?
        var result: Result<Void, SearchTables.LoadError>? { lock.withLock { stored } }
        func finish(_ result: Result<Void, SearchTables.LoadError>) { lock.withLock { stored = result } }
    }

    /// 場面に書いた，取り込んだ辞書の語
    private final class ImportedWords: DictionaryLookup {
        private let words: [String: [DictionaryWord]]

        init(_ entries: [Script.ImportedEntry]) {
            words = Dictionary(grouping: entries.map { DictionaryWord(reading: $0.reading, word: $0.word, wordClass: $0.wordClass ?? .noun) }, by: \.reading)
        }

        func words(reading: String, in dictionary: ImportedDictionary) -> [DictionaryWord] { words[reading] ?? [] }
    }

    /// 画面に出ているもの
    private final class Screen {
        var marked = MarkedText.empty
        var list: CandidatePanel?
        var lattice: LatticePanel?
        var note: Note?
        var prediction: Prediction?

        func apply(_ actions: [ClientAction]) {
            for action in actions {
                switch action {
                case .setMarkedText(let value): marked = value
                case .commit: marked = .empty
                case .showCandidates(let value): (list, lattice, note) = (value, nil, nil)
                case .showLattice(let value): (list, lattice, note) = (nil, value, nil)
                case .showNote(let value): (list, lattice, note) = (nil, nil, value)
                case .hideCandidates: (list, lattice, note) = (nil, nil, nil)
                case .showPrediction(let value): prediction = value
                default: break
                }
            }
        }

        var json: [String: Any] {
            var json: [String: Any] = ["marked": marked.segments.map { [$0.text, "\($0.style)"] }]
            if let lattice, let index = lattice.columns.firstIndex(where: \.isFocused) { json["tree"] = tree(lattice, focus: index) }
            if let list {
                var panel: [String: Any] = ["entries": list.entries.map(\.text), "total": list.total, "position": list.position]
                panel["selected"] = list.selectedEntry
                panel["notes"] = list.entries.map { $0.annotation ?? "" }
                panel["details"] = list.entries.map { $0.detail ?? "" }
                panel["commands"] = list.entries.map { $0.command?.rawValue ?? "" }
                panel["meaning"] = list.homophone.map(meaning)
                json["list"] = panel
            }
            // 見出しの無い知らせは，キーの案内
            if let note = note ?? lattice?.note ?? list?.note, !note.title.isEmpty {
                json["note"] = ["tone": note.tone.rawValue, "title": note.title, "text": note.subject ?? "", "key": note.key ?? "", "action": note.keyAction ?? ""]
            }
            if let prediction { json["prediction"] = ["typed": prediction.typed, "completion": prediction.completion] }
            return json
        }

        private func tree(_ lattice: LatticePanel, focus: Int) -> [String: Any] {
            let column = lattice.columns[focus]
            var tree: [String: Any] = [
                "segments": lattice.columns.map(\.text), "focus": focus, "candidates": column.alternatives, "variants": column.variants,
                "total": lattice.total, "position": lattice.position, "trunk": lattice.trunkFocused,
                "uncertain": lattice.columns.indices.filter { lattice.columns[$0].isUncertain },
                "notes": column.alternativeNotes.map { $0 ?? "" }, "details": column.alternativeDetails.map { $0 ?? "" },
                "commands": column.alternativeCommands.map { $0?.rawValue ?? "" },
            ]
            if let group = lattice.group { tree["group"] = [group.lowerBound, group.upperBound] }
            tree["selected"] = column.selectedAlternative
            tree["selectedVariant"] = column.selectedVariant
            tree["usage"] = column.usageNote
            tree["editing"] = column.isEditing
            tree["meaning"] = column.homophone.map(meaning)
            if let detail = lattice.detail {
                var branch: [String: Any] = ["stations": detail.stations.map(\.title), "items": detail.items, "label": detail.label,
                                             "group": detail.group, "groups": detail.groupCount, "total": detail.total]
                branch["current"] = detail.current
                branch["selected"] = detail.selectedItem
                tree["detail"] = branch
            }
            return tree
        }

        private func meaning(_ note: HomophoneNote) -> [String: Any] {
            ["word": note.word, "part": note.partOfSpeech?.name ?? "", "senses": note.senses.map { [$0.meaning, $0.example ?? ""] }, "others": note.others]
        }
    }

    private static let named: [String: KeyEvent.Key] = [
        "Space": .space, "Enter": .enter, "Backspace": .backspace, "Delete": .delete, "Esc": .escape, "Tab": .tab, "Up": .up, "Down": .down,
        "Left": .left, "Right": .right, "Home": .home, "End": .end, "変換": .henkan,
    ]

    private static func event(_ names: [String]) throws -> (KeyEvent.Key, KeyEvent.Modifiers) {
        var modifiers: KeyEvent.Modifiers = []
        for name in names.dropLast() {
            switch name {
            case "Ctrl": modifiers.insert(.control)
            case "Shift": modifiers.insert(.shift)
            case "Opt": modifiers.insert(.option)
            default: throw ScriptError.unknownKey(name)
            }
        }
        guard let name = names.last else { throw ScriptError.unknownKey("") }
        if let key = named[name] { return (key, modifiers) }
        if name.hasPrefix("F"), let number = Int(name.dropFirst()) { return (.function(number), modifiers) }
        guard name.count == 1 else { throw ScriptError.unknownKey(name) }
        return (.character(modifiers.contains(.shift) ? Character(name) : Character(name.lowercased())), modifiers)
    }

    static func run(file: String, playground: PlaygroundEngine) throws {
        let script = try JSONDecoder().decode(Script.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        let engine = playground.engine
        // 製品と同じく，探索のデータを使う変換に切り替える．無いまま比べると，製品と違う結果になる
        guard let tables = Arguments().value(of: "--search-tables") else { throw ScriptError.noSearchTables }
        let loading = LoadResult()
        DispatchQueue.global().async {
            let result = StartupResources.verifiedSearchTables(at: URL(fileURLWithPath: tables, isDirectory: true))
            if case .success(let loaded) = result { engine.useSearchTables(loaded) }
            loading.finish(result.map { _ in })
        }
        while loading.result == nil { RunLoop.main.run(until: Date().addingTimeInterval(DefaultSettings.idlePreparationPollInterval)) }
        try loading.result?.get()
        let data = URL(fileURLWithPath: "data", isDirectory: true)
        let now = Date(timeIntervalSince1970: script.now)
        let calendar = SystemCalendar(clock: { now })
        let postalCodes = PostalCodeFile(url: data.appendingPathComponent("postal/postal-codes.tsv"))
        let usage = UsageDictionaryFile(urls: ["usage_dict.txt", "usage_dict_extra.tsv", "usage_dict_words.tsv"].map { data.appendingPathComponent("usage/\($0)") })
        waitFor { _ = await usage.waitForLoad() }
        let catalog = PaletteCatalogFile(url: PlaygroundEmoji.paletteURL, maximumVersion: DefaultSettings.linuxEmojiVersion)
        catalog.preload()
        let associations = AssociationDictionaryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-onboarding-associations"),
                                                      bundledSource: data.appendingPathComponent("thesaurus/\(DefaultSettings.bundledAssociationFileName)"))
        waitFor { await associations.waitForBundled() }
        let spellChecker = languageEvaluationLexicon()

        for run in script.runs {
            let base = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(DefaultSettings.settings))
            var settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(base.merging(run.settings) { $1 }))
            // 前の場面で確定した語を，次の場面の候補に出さない
            settings.learning = .disabled
            // 大きさを速さで決めると，動かす機械で結果が変わる．場面が選んだモードは，そのまま使う
            if settings.jinenModel == .automatic { settings.jinenModel = .small }
            let imports = run.imports ?? []
            if !imports.isEmpty {
                settings.importedDictionaries = [ImportedDictionary(id: UUID().uuidString, name: run.id, wordCount: imports.count)]
            }
            engine.apply(settings.usingPassedModels())
            let importedWords = ImportedWords(imports)
            let store = StaticSettings(settings)
            let englishTerms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
            let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                    frequencies: EnglishTermCheck.frequencies), terms: englishTerms)
            let paletteUsage = MemoryPaletteUsage()
            func make() -> (TypingLatencyProbe, Screen) {
                let engineSession = engine.makeSession()
                let converter = SupplementedConverter(engineSession, settings: store, calendar: calendar, postalCodes: postalCodes, dictionaries: importedWords, terms: playground.terms,
                                                      emoji: PaletteEmojiLookup(catalog: catalog, usage: paletteUsage, settings: store, now: { now }),
                                                      lexicon: lexicon, englishTerms: englishTerms)
                let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: playground.typoService,
                                           associations: associations, keyNames: .windows, branchStations: true, groupsBranchSegments: true,
                                           usageDictionary: usage,
                                           palette: PaletteServices(catalog: catalog, usage: paletteUsage, now: { now }, showsSelectionInClient: false),
                                           calendar: calendar, scorer: engineSession, fusing: engineSession)
                let probe = TypingLatencyProbe(session: session, service: playground.typoService, settings: settings, defers: true)
                let screen = Screen()
                probe.observer = screen.apply
                return (probe, screen)
            }
            var (probe, screen) = make()
            var frames: [[String: Any]] = []
            for step in run.steps {
                if step.fresh == true {
                    probe.stop()
                    (probe, screen) = make()
                }
                for character in step.text ?? "" { _ = probe.press(character == " " ? .space : .character(character)) }
                if let keys = step.keys {
                    let (key, modifiers) = try event(keys)
                    // 候補を出した直後の番号は，並べ替える前の並びで選ぶ．見本の人は，見てから押す
                    RunLoop.main.run(until: Date().addingTimeInterval(Double(DefaultSettings.numberKeyReactionMilliseconds) / 1000))
                    _ = probe.press(key, modifiers)
                }
                if let selected = step.reconvert { probe.reconvert(selected.word, reading: selected.reading) }
                let current = probe
                // 時間で打ち切らない．途中で止めると，動かす機械の混み具合で結果が変わる
                waitFor {
                    await current.waitUntilQuiet(limit: 600_000)
                    await current.finishPause(reviews: true)
                    await current.waitUntilQuiet(limit: 600_000)
                }
                var frame = screen.json
                frame["committed"] = probe.takeCommitted()
                frames.append(frame)
            }
            probe.stop()
            let line = try JSONSerialization.data(withJSONObject: ["id": run.id, "frames": frames], options: [.sortedKeys, .withoutEscapingSlashes])
            FileHandle.standardOutput.write(Data("onboarding\t".utf8) + line + Data("\n".utf8))
        }
    }
}
