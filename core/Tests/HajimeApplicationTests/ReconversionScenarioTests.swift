import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 読みを決めて返す(OS の機能の代わり)
@MainActor
private final class FakeTranscriber: ReadingTranscribing {
    let table: [String: String]
    init(_ table: [String: String]) { self.table = table }
    func reading(of text: String) -> String? { table[text] }
}

/// 表記の読みを決めて返す(同梱の辞書の索引の代わり)
@MainActor
private final class FakeSurfaceReadings: SurfaceReadingLookup {
    let table: [String: [SurfaceReading]]
    private(set) var preceding: [String] = []
    init(_ table: [String: [SurfaceReading]]) { self.table = table }
    func readings(of text: String, after preceding: String) -> [SurfaceReading] {
        self.preceding.append(preceding)
        return table[text] ?? []
    }
}

@Suite("再変換")
@MainActor
struct ReconversionScenarioTests {
    @Test("入力文字なしで再変換のキーを押すと，入力先の選んでいる文字を求める．組み立て中は効かない")
    func requestsSelection() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.handle(KeyEvent(.henkan), context: InputContext()).actions == [.requestReconversion])
        #expect(session.handle(KeyEvent(.character("r"), modifiers: [.control, .shift]), context: InputContext()).actions == [.requestReconversion])
        _ = session.handle(KeyEvent(.character("k")), context: InputContext())
        #expect(!session.handle(KeyEvent(.henkan), context: InputContext()).actions.contains(.requestReconversion))
    }

    @Test("選んでいる文字を読みに戻して変換し，選び直して確定する．Esc で元の文字に戻す")
    func reconvert() {
        let converter = FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]])
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = Harness(converter: converter, settings: settings)
        let actions = harness.session.reconvert("変換", transcriber: FakeTranscriber(["変換": "へんかん"]), context: InputContext())
        #expect(actions.contains { if case .showCandidates = $0 { true } else { false } })
        harness.click(.entry(1))
        #expect(harness.committed == "返還")

        let other = Harness(converter: converter, settings: settings)
        _ = other.session.reconvert("変換", reading: "へんかん", context: InputContext())
        other.press(.escape)
        #expect(other.committed == "変換")
    }

    @Test("入力メニューの「再変換」は，選んでいる文字を求める．組み立て中・秘密の欄・IME を使わないアプリでは何もしない")
    func menuRequestsSelection() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.requestReconversion(context: InputContext()) == [.requestReconversion])
        #expect(session.requestReconversion(context: InputContext(profile: .direct)).isEmpty)
        #expect(!session.requestReconversion(context: InputContext(isSecure: true)).contains(.requestReconversion))
        _ = session.handle(KeyEvent(.character("k")), context: InputContext())
        #expect(session.requestReconversion(context: InputContext()).isEmpty)
        #expect(session.isComposing)
    }

    @Test("英数のときも入力メニューから再変換できる．変換し直せたときだけ日本語にする")
    func menuInDirectMode() {
        let converter = FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]])
        let harness = Harness(converter: converter)
        harness.press(.eisu)
        #expect(harness.session.requestReconversion(context: InputContext()) == [.requestReconversion])
        #expect(harness.session.reconvert("変換", reading: "", context: InputContext()).isEmpty)
        #expect(harness.session.mode == .direct)
        let actions = harness.session.reconvert("変換", reading: "へんかん", context: InputContext())
        #expect(actions.first == .selectMode(.japanese))
        #expect(harness.session.mode == .japanese && harness.session.isComposing)
        // 候補を選ぶキーが効く
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "返還")
    }

    @Test("読みを渡されないとき(Linux)は，かなだけの文字に限り，その文字を読みにする")
    func kanaWithoutReading() {
        let harness = Harness(converter: FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil)]]))
        #expect(!harness.session.reconvert("キシャ", context: InputContext()).isEmpty)
        #expect(harness.session.isComposing)
        let kanji = Harness(converter: FakeConverter())
        #expect(kanji.session.reconvert("記者", context: InputContext()).isEmpty)
    }

    @Test("読みが求められない・かなでない・長すぎる・空のときは何もしない")
    func rejects() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.reconvert("変換", transcriber: FakeTranscriber([:]), context: InputContext()).isEmpty)
        #expect(session.reconvert("abc", reading: "abc", context: InputContext()).isEmpty)
        #expect(session.reconvert("", reading: "", context: InputContext()).isEmpty)
        let long = String(repeating: "あ", count: DefaultSettings.maximumReconversionLength + 1)
        #expect(session.reconvert(long, reading: long, context: InputContext()).isEmpty)
        // かなも漢字も無い文字は，読みがあっても変換し直さない(キーをアプリに渡す)
        for text in ["Google", "let x = 1", "123", "・", "A・B"] {
            #expect(session.reconvert(text, reading: "ぐーぐる", context: InputContext()).isEmpty)
        }
        #expect(!session.isComposing)
    }

    @Test("かなか漢字が 1 字でもあれば変換し直せる", arguments: ["漢", "佐々木", "あ", "カ", "ｶﾅ", "Tシャツ", "〆"])
    func reconvertible(text: String) {
        #expect(ReconvertibleText.contains(text))
    }

    private static func word(_ text: String, _ reading: String) -> Candidate.Word {
        .init(text: text, readingCount: reading.count, startsWithNoun: true)
    }

    private func makeSession(_ converter: FakeConverter, _ surfaces: FakeSurfaceReadings, _ presentation: CandidatePresentation) -> InputSession {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = presentation
        return InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(settings), surfaceReadings: surfaces)
    }

    private static func committed(_ actions: [ClientAction]) -> String {
        actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
    }

    @Test("OS が読みを教えなければ，辞書から求めた読みで変換する．元の文字が 1 番目になり，Enter でも Esc でも元の文字のまま", arguments: [CandidatePresentation.automatic, .list])
    func readsFromDictionary(_ presentation: CandidatePresentation) {
        // エンジンの 1 番目は元の文字と違う
        let converter = FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil), ("貴社", nil)]])
        let surfaces = FakeSurfaceReadings(["貴社": [SurfaceReading(reading: "きしゃ", words: [Self.word("貴社", "きしゃ")])]])
        for (key, expected) in [(KeyEvent(.enter), "貴社"), (KeyEvent(.escape), "貴社")] {
            let session = makeSession(converter, surfaces, presentation)
            #expect(!session.reconvert("貴社", context: InputContext(precedingText: "お世話になる")).isEmpty)
            #expect(session.isComposing)
            #expect(Self.committed(session.handle(key, context: InputContext()).actions) == expected)
            #expect(!session.isComposing)
        }
        #expect(surfaces.preceding == ["お世話になる", "お世話になる"])
        // OS が読みを教えたときと，かなだけの文字では，辞書を使わない
        let session = makeSession(converter, surfaces, presentation)
        _ = session.reconvert("貴社", reading: "きしゃ", context: InputContext())
        #expect(surfaces.preceding.count == 2)
    }

    @Test("別の読みの候補も並べる(「君」の くん と きみ)", arguments: [CandidatePresentation.automatic, .list])
    func listsOtherReadings(_ presentation: CandidatePresentation) {
        let converter = FakeConverter(["くん": [("君", nil), ("訓", nil)], "きみ": [("君", nil), ("黄身", nil)]])
        let surfaces = FakeSurfaceReadings(["君": [SurfaceReading(reading: "くん", words: [Self.word("君", "くん")]), SurfaceReading(reading: "きみ")]])
        var chosen: Set<String> = []
        for index in 0..<3 {
            let session = makeSession(converter, surfaces, presentation)
            _ = session.reconvert("君", context: InputContext())
            chosen.insert(Self.committed(session.choose(.entry(index), context: InputContext()) + session.handle(KeyEvent(.enter), context: InputContext()).actions))
        }
        #expect(chosen.isSuperset(of: ["君", "訓", "黄身"]))
    }

    @Test("数字と英字の混ざった文字も変換し直せる．漢字とかなの無い文字と読めない文字では何もしない")
    func mixedText() {
        let converter = FakeConverter(["3がつ": [("3月", nil), ("三月", nil)]])
        let surfaces = FakeSurfaceReadings(["3月": [SurfaceReading(reading: "3がつ", words: [Self.word("3", "3"), Self.word("月", "がつ")])]])
        let session = makeSession(converter, surfaces, .list)
        #expect(!session.reconvert("3月", context: InputContext()).isEmpty)
        #expect(session.isComposing)
        #expect(Self.committed(session.handle(KeyEvent(.escape), context: InputContext()).actions) == "3月")
        #expect(session.reconvert("abc", context: InputContext()).isEmpty)
        #expect(session.reconvert("鱻", context: InputContext()).isEmpty)
        #expect(!session.isComposing)
    }

    @Test("再変換の途中で単語の登録を開くか，取り消して英数にしても，選んでいた元の文字は消さない",
          arguments: [KeymapCommand.registerWord, .cancelAndDirectMode])
    func keepsOriginalText(command: KeymapCommand) {
        var settings = DefaultSettings.settings
        settings.keymap.entries += [KeymapEntry(.converting, KeyStroke(.function(12)), command), KeymapEntry(.composing, KeyStroke(.function(12)), command)]
        let harness = Harness(converter: FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]]), settings: settings)
        _ = harness.session.reconvert("変換", reading: "へんかん", context: InputContext())
        harness.press(.function(12))
        #expect(harness.committed == "変換")
        #expect(!harness.session.isComposing)
        // ふつうに打っているときは，組み立て中の文字を入れずに消す
        harness.type("henkan")
        if harness.session.mode == .japanese {
            harness.press(.function(12))
            #expect(harness.committed == "変換")
        }
    }

    @Test("再変換でも，選んでいる文字の前の文字列を変換の手がかりとして渡す")
    func passesLeftContext() {
        let converter = FakeConverter(["きしゃ": [("記者", nil), ("貴社", nil)]])
        let harness = Harness(converter: converter)
        _ = harness.session.reconvert("記者", reading: "きしゃ", context: InputContext(precedingText: "お世話になる"))
        #expect(converter.leftContext == "お世話になる")
    }
}
