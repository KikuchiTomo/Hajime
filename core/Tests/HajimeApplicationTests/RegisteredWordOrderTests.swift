import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 登録した読みを全部打ったときの候補の順．変換器で足した順は，分岐図と一覧を作るときの並べ替えでも変わらない
@Suite("登録した語の順番")
@MainActor
struct RegisteredWordOrderTests {
    private final class Lookup: DictionaryLookup {
        let words: [DictionaryWord]
        init(_ words: [DictionaryWord]) { self.words = words }
        func words(reading: String, in dictionary: ImportedDictionary) -> [DictionaryWord] { words.filter { $0.reading == reading } }
    }

    private final class Linked: LinkedDictionaryReading {
        let entries: [UserDictionaryEntry]
        init(_ entries: [UserDictionaryEntry]) { self.entries = entries }
    }

    /// エンジンは登録した語を知っているが，5 番目に並べる．先頭の語を選び直した候補(台に・大に)もある
    private func converter() -> FakeConverter {
        let converter = FakeConverter([
            "だいに": [("第二", nil), ("大二", nil), ("台二", nil), ("代に", nil), ("第二会議室", nil), ("第二倉庫", nil)],
            "だいにで": [("第二で", nil)], "で": [("で", nil)],
        ])
        converter.words["だいに"] = [Candidate.Word(text: "第", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "二", readingCount: 1, startsWithNoun: true)]
        converter.dictionaryTable["だい"] = ["台", "大", "題", "代"]
        return converter
    }

    private struct Shown {
        var live: String
        var tree: [String]
        var list: [String]
    }

    private func shown(_ settings: Settings, imported: [DictionaryWord] = [], linked: [UserDictionaryEntry] = [], keys: String = "daini",
                       converter: FakeConverter? = nil) -> Shown {
        func harness(_ presentation: CandidatePresentation) -> Harness {
            var settings = settings
            settings.candidatePresentation = presentation
            settings.liveConversionSkipLength = 0
            return Harness(converter: converter ?? self.converter(), settings: settings, wrap: {
                SupplementedConverter($0, settings: $1, calendar: FakeCalendar(), dictionaries: Lookup(imported), linkedDictionaries: Linked(linked))
            })
        }
        let tree = harness(DefaultSettings.settings.candidatePresentation), list = harness(.list)
        tree.type(keys)
        tree.settle()
        let live = tree.marked.text
        tree.press(.space)
        list.type(keys)
        list.press(.space)
        return Shown(live: live, tree: tree.lattice?.columns.first(where: \.isFocused)?.alternatives ?? [], list: list.panel?.entries.map(\.text) ?? [])
    }

    private func check(_ shown: Shown, startsWith expected: [String]) {
        #expect(Array(shown.tree.prefix(expected.count)) == expected, "ツリー \(shown.tree)")
        #expect(Array(shown.list.prefix(expected.count)) == expected, "一覧 \(shown.list)")
    }

    @Test("登録した読みを全部打つと，エンジンが後ろに並べる語でも，登録した語が 1 番目に出る．どの品詞でも，リンクした辞書でも同じ", arguments: WordClass.allCases)
    func registeredFirst(wordClass: WordClass) {
        let entry = UserDictionaryEntry(reading: "だいに", word: "第二会議室", wordClass: wordClass)
        var settings = DefaultSettings.settings
        settings.userDictionary = [entry]
        let registered = shown(settings)
        // 打っているあいだの表示は，エンジンの順のまま
        #expect(registered.live == "第二")
        check(registered, startsWith: ["第二会議室", "第二"])
        check(shown(DefaultSettings.settings, linked: [entry]), startsWith: ["第二会議室", "第二"])
        // 登録していなければ，エンジンの順のまま
        #expect(shown(DefaultSettings.settings).tree.first == "第二")
    }

    @Test("同じ読みの登録が複数あれば，登録の順に並べる．前に選んで学習した語があれば，それを先にする")
    func severalWords() {
        var settings = DefaultSettings.settings
        settings.userDictionary = [UserDictionaryEntry(reading: "だいに", word: "第二会議室"), UserDictionaryEntry(reading: "だいに", word: "第二倉庫"),
                                   UserDictionaryEntry(reading: "だいに", word: "第二 {date}")]
        check(shown(settings), startsWith: ["第二会議室", "第二倉庫", "第二 2026/10/26", "第二"])
        let learned = converter()
        learned.learnedTexts = ["第二倉庫"]
        check(shown(settings, converter: learned), startsWith: ["第二倉庫", "第二会議室"])
    }

    @Test("短い読みやふつうの語と同じ読みで登録しても，文を打っている途中の表示は，どの打鍵でも登録する前と同じ．Enter は見えている文を確定する", arguments: WordClass.allCases)
    func liveDisplayUnchanged(wordClass: WordClass) {
        func displays(_ settings: Settings, pausing: Bool, engineKnowsWords: Bool = true) -> (shown: [String], committed: String) {
            let converter = FakeConverter([
                "き": [("木", nil), ("木村太郎", nil)], "きょ": [("巨", nil)], "きょう": [("今日", nil), ("京都支社", nil)], "きょうは": [("今日は", nil)],
                "きょうはめ": [("今日は目", nil)], "きょうはめが": [("今日は目が", nil)], "め": [("目", nil), ("メール", nil)],
            ])
            if !engineKnowsWords { for reading in ["き", "め"] { converter.table[reading]?.removeLast() } }
            let harness = Harness(converter: converter, settings: settings, wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
            var shown: [String] = []
            for key in "kyouhamega" {
                harness.type(String(key))
                shown.append(harness.marked.text)
                if pausing {
                    harness.settle()
                    shown.append(harness.marked.text)
                }
            }
            harness.press(.enter)
            return (shown, harness.committed)
        }
        for skip in [DefaultSettings.liveConversionSkipLength, 0] {
            var plain = DefaultSettings.settings
            plain.liveConversionSkipLength = skip
            var registered = plain
            registered.userDictionary = [("き", "木村太郎"), ("め", "メール"), ("きょう", "京都支社")].map { UserDictionaryEntry(reading: $0.0, word: $0.1, wordClass: wordClass) }
            for pausing in [false, true] {
                let before = displays(plain, pausing: pausing), after = displays(registered, pausing: pausing)
                #expect(after.shown == before.shown)
                #expect(after.committed == before.committed)
            }
        }
        // エンジンに渡さない語(短縮よみ・書式つきの語)でも，1〜2 字の読みは既定ではかなのまま見せるので変わらない
        var short = DefaultSettings.settings
        short.userDictionary = [UserDictionaryEntry(reading: "き", word: "木村太郎", wordClass: wordClass), UserDictionaryEntry(reading: "め", word: "メール {date}", wordClass: wordClass)]
        for pausing in [false, true] {
            #expect(displays(short, pausing: pausing, engineKnowsWords: false).shown
                == displays(DefaultSettings.settings, pausing: pausing, engineKnowsWords: false).shown)
        }
    }

    @Test("文の中では，見えている文を変えない")
    func insideSentence() {
        var settings = DefaultSettings.settings
        settings.userDictionary = [UserDictionaryEntry(reading: "だいに", word: "第二会議室")]
        #expect(shown(settings, keys: "dainide").live == "第二で")
    }

    @Test("取り込んだ辞書の語は 1 番目にしない．短縮よみだけは 2 番目に置き，ほかの品詞はエンジンの順のままにする")
    func importedWords() {
        var settings = DefaultSettings.settings
        settings.importedDictionaries = [ImportedDictionary(id: "e", name: "社内", wordCount: 1)]
        check(shown(settings, imported: [DictionaryWord(reading: "だいに", word: "第二会議室", wordClass: .abbreviation)]), startsWith: ["第二", "第二会議室"])
        let noun = shown(settings, imported: [DictionaryWord(reading: "だいに", word: "第二会議室", wordClass: .noun)])
        #expect(noun.tree.first == "第二")
        #expect(noun.tree.dropFirst().first != "第二会議室")
    }

    @Test("コマンドは 2 番目に出る．登録した語があれば，そのあとに出る")
    func commands() {
        var settings = DefaultSettings.settings
        settings.launcherCommands = true
        let command = LauncherCommand(reading: "だいに", title: "予約を開く", kind: .openURL, target: "https://example.com")
        settings.commands = [command]
        let alone = shown(settings)
        #expect(alone.tree.first == "第二")
        #expect(alone.tree.dropFirst().first?.contains("予約を開く") == true, "\(alone.tree)")
        #expect(alone.list.dropFirst().first?.contains("予約を開く") == true, "\(alone.list)")
        settings.userDictionary = [UserDictionaryEntry(reading: "だいに", word: "第二会議室")]
        let both = shown(settings)
        #expect(both.tree.first == "第二会議室")
        #expect(both.tree.dropFirst().first?.contains("予約を開く") == true, "\(both.tree)")
    }
}
