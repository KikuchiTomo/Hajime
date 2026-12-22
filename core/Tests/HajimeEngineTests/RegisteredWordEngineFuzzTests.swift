import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import Testing

/// 登録・リンク・取り込みの語を，本物のエンジンで変換して，どの品詞でも落ちないことを確かめる
@Suite("登録した語の総当たり(実エンジン)", .serialized)
@MainActor
struct RegisteredWordEngineFuzzTests {
    private final class Source: LinkedDictionaryReading, DictionaryLookup {
        let entries: [UserDictionaryEntry]
        private let imported: [DictionaryWord]
        init(linked: [UserDictionaryEntry], imported: [DictionaryWord]) {
            entries = linked
            self.imported = imported
        }
        func words(reading: String, in dictionary: ImportedDictionary) -> [DictionaryWord] { imported.filter { $0.reading == reading } }
    }

    private enum Origin: CaseIterable { case registered, linked, imported }

    /// 読みと語とキー．読みを短くした語，語の中で切る決まりに当たる語，記号・絵文字・英数・書式つきの語
    private static let words = [
        ("よろ", "よろしくお願いします", "yoro"), ("お", "お疲れさまでした", "o"), ("おつ", "お疲れさまでした。", "otu"), ("のね", "のを願います", "none"), ("さど", "さんの動画", "sado"),
        ("こと", "ことを思い出しました", "koto"), ("もう", "もう一度お願いします", "mou"), ("てお", "てお待ちしています", "teo"), ("なひ", "な人だ", "nahi"), ("めあど", "taro@example.com", "meado"),
        ("にっぽう", "日報 {date}", "nippou"), ("えも", "😀👨‍👩‍👧よろしくお願い🍺", "emo"), ("き", "木", "ki"), ("でくだ", "でくださいませお客様", "dekuda"), ("ほげり", "ホゲリー・データ，お願い", "hogeri"),
    ]

    @Test("登録した読みを全部打って Space を押すと，どの品詞でも，登録した語がツリーでも一覧でも 1 番目に出る", arguments: WordClass.allCases)
    func registeredFirst(wordClass: WordClass) throws {
        let model = try ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"].map { try ZenzaiModel.verified(at: URL(fileURLWithPath: $0)) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-order-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "order", zenzai: model)
        let words = [("だいに", "第二会議室", "daini"), ("めあど", "taro@example.com", "meado"), ("おつ", "お疲れさまでした", "otu"), ("こうの", "河野太郎", "kouno"),
                     ("ばんけん", "番犬クラブ", "bankenn"), ("きょう", "京都支社", "kyou")]
        var settings = DefaultSettings.settings
        settings.userDictionary = words.map { UserDictionaryEntry(reading: $0.0, word: $0.1, wordClass: wordClass) }
        for presentation in [settings.candidatePresentation, .list] {
            settings.candidatePresentation = presentation
            engine.apply(settings)
            let store = FakeSettings(settings)
            for (_, word, keys) in words {
                let converter = SupplementedConverter(engine.makeSession(), settings: store, calendar: FakeCalendar())
                let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: store)
                for key in keys { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
                let actions = session.handle(KeyEvent(.space), context: InputContext()).actions
                let shown = actions.compactMap { action -> [String]? in
                    switch action {
                    case .showLattice(let panel): panel.columns.first(where: \.isFocused)?.alternatives
                    case .showCandidates(let panel): panel.entries.map(\.text)
                    default: nil
                    }
                }.last
                #expect(shown?.first == word, "\(presentation) \(keys): \(shown?.prefix(5) ?? [])")
            }
        }
    }

    @Test("どの品詞・どの登録のしかたでも，単独と文の中の変換と文節の操作で落ちない", arguments: WordClass.allCases)
    func survives(wordClass: WordClass) throws {
        // 本物の Zenzai があれば使う(Zenzai が書き換えた文は，語の並びが違う)
        let model = try ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"].map { try ZenzaiModel.verified(at: URL(fileURLWithPath: $0)) }
        // 全部の品詞は Zenzai なしの試験で毎回確かめる．Zenzai ありは 1 つの品詞に数分かかるので，語の切り方の違う 3 つだけにする
        guard model == nil || [.noun, .symbol, .abbreviation].contains(wordClass) else { return }
        for origin in Origin.allCases {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-fuzz-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "fuzz", zenzai: model)
            let entries = Self.words.map { UserDictionaryEntry(reading: $0.0, word: $0.1, wordClass: wordClass) }
            var settings = DefaultSettings.settings
            if origin == .registered { settings.userDictionary = entries }
            if origin == .imported { settings.importedDictionaries = [ImportedDictionary(id: "e", name: "社内", wordCount: entries.count)] }
            engine.apply(settings)
            if origin == .linked { engine.setLinkedDictionaryEntries(entries) }
            let source = Source(linked: origin == .linked ? entries : [],
                                imported: origin == .imported ? entries.map { DictionaryWord(reading: $0.reading, word: $0.word, wordClass: wordClass) } : [])
            let store = FakeSettings(settings)
            let converter = SupplementedConverter(engine.makeSession(), settings: store, calendar: FakeCalendar(), dictionaries: source, linkedDictionaries: source)
            let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: store)
            for (reading, word, keys) in Self.words {
                for typed in [keys, "kyouno" + keys + "wotukau"] {
                    for key in typed { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
                    _ = session.settle(context: InputContext())
                    let operations: [(KeyEvent.Key, KeyEvent.Modifiers)] = [
                        (.space, []), (.right, []), (.right, .shift), (.right, .shift), (.left, .shift), (.left, .shift), (.left, .shift), (.left, []), (.space, []), (.backspace, .shift),
                        (.character("a"), []), (.enter, []), (.enter, []),
                    ]
                    for (key, modifiers) in operations { _ = session.handle(KeyEvent(key, modifiers: modifiers), context: InputContext()) }
                }
                _ = session.reconvert(word, reading: reading, context: InputContext())
                _ = session.handle(KeyEvent(.right, modifiers: .shift), context: InputContext())
                _ = session.handle(KeyEvent(.enter), context: InputContext())
                _ = session.handle(KeyEvent(.escape), context: InputContext())
            }
        }
    }
}
