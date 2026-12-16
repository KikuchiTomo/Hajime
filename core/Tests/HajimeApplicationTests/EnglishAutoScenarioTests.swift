import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 英字入力のライブ変換と英字入力(自動)(R-05)，英語にも日本語にも読める語の見分け(R-02)
@Suite("英字入力(自動)と英字入力のライブ変換")
@MainActor
struct EnglishAutoScenarioTests {
    private func harness(_ style: InputStyle, liveConversion: Bool = false, converter: FakeConverter = FakeConverter(),
                         lexicon: Set<String> = ["hello", "world", "make", "shine", "sense"], change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.inputStyle = style
        settings.englishInputLiveConversion = liveConversion
        change(&settings)
        return Harness(converter: converter, lexicon: FakeLexicon(words: lexicon), settings: settings)
    }

    private var converter: FakeConverter {
        FakeConverter([
            "きょうはいいてんき": [("今日はいい天気", nil)],
            "まけ": [("負け", nil)],
            "しね": [("死ね", nil), ("市ね", nil)],
        ])
    }

    // MARK: - 英字入力のライブ変換

    @Test("R-05: 英字入力のライブ変換がオフなら，英字のまま見せて日本語は候補に添えるだけ")
    func manualWithoutLiveConversion() {
        let harness = harness(.english, converter: converter)
        harness.type("kyouhaiitenki")
        #expect(harness.marked.text == "kyouhaiitenki")
        #expect(harness.panel?.entries.map(\.text) == ["今日はいい天気"])
        harness.press(.space)
        #expect(harness.committed == "kyouhaiitenki")
        #expect(!harness.lastResult.handled)
    }

    @Test("英字入力: 組み立てている途中の数字・記号は，確定する文字列に含める(確定のあとにキーが届かないアプリでも消えない)")
    func digitsAndSymbolsJoinTheCommit() {
        for style in [InputStyle.english, .englishAuto] {
            let harness = harness(style, converter: converter)
            harness.type("hello")
            harness.type("1")
            #expect(harness.committed == "hello1")
            #expect(harness.lastResult.handled)
            #expect(harness.marked.text.isEmpty)
            harness.type("world")
            harness.type("!")
            #expect(harness.committed == "hello1world!")
            #expect(harness.lastResult.handled)
        }
    }

    @Test("英字入力: 組み立てていないときの数字・記号はアプリに渡す")
    func digitsPassThroughWhenIdle() {
        let harness = harness(.english, converter: converter)
        harness.type("1")
        #expect(harness.committed.isEmpty)
        #expect(!harness.lastResult.handled)
    }

    @Test("英字入力: 組み立てている途中の Enter は，確定してから Enter をアプリに渡す(改行はアプリが入れる)")
    func enterCommitsThenPasses() {
        for style in [InputStyle.english, .englishAuto] {
            let harness = harness(style, converter: converter)
            harness.type("hello")
            harness.press(.enter)
            #expect(harness.committed == "hello")
            #expect(!harness.lastResult.handled)
        }
    }

    @Test("英字入力: Ctrl を押した数字は確定してアプリに渡す(文字に含めない)")
    func controlDigitPassesThrough() {
        let harness = harness(.english, converter: converter)
        harness.type("hello")
        harness.press(.character("1"), [.control])
        #expect(harness.committed == "hello")
        #expect(!harness.lastResult.handled)
    }

    @Test("R-05: 英字入力のライブ変換がオンなら，ローマ字として読める語を日本語にして見せ，Space で日本語を確定する(空白は入れない)")
    func manualWithLiveConversion() {
        let harness = harness(.english, liveConversion: true, converter: converter)
        harness.type("kyouhaiitenki")
        #expect(harness.marked.text == "今日はいい天気")
        #expect(harness.panel?.entries.map(\.text) == ["kyouhaiitenki"])
        harness.press(.space)
        #expect(harness.committed == "今日はいい天気")
        #expect(harness.lastResult.handled)
        // 読めない語は英字のまま
        harness.type("hello")
        #expect(harness.marked.text == "hello")
    }

    @Test("R-05: 日本語にして見せている語は Esc で英字に戻し，Enter で英字を確定する")
    func escapeBackToLetters() {
        let harness = harness(.english, liveConversion: true, converter: converter)
        harness.type("kyouhaiitenki")
        harness.press(.escape)
        #expect(harness.marked.text == "kyouhaiitenki")
        #expect(harness.committed.isEmpty)
        harness.press(.enter)
        #expect(harness.committed == "kyouhaiitenki")
        #expect(!harness.lastResult.handled)
    }

    // MARK: - 英字入力(自動)

    @Test("R-05: 英字入力(自動)は，日本語にできる語を日本語にし，英語の語は英語のまま")
    func automatic() {
        let harness = harness(.englishAuto, converter: converter)
        harness.type("hello")
        #expect(harness.marked.text == "hello")
        harness.press(.space)
        #expect(harness.committed == "hello")
        harness.type("kyouhaiitenki")
        #expect(harness.marked.text == "今日はいい天気")
        harness.press(.enter)
        #expect(harness.committed == "hello今日はいい天気")
    }

    @Test("R-05: 英字入力(自動)で日本語らしくない読みは英語のまま(英語の辞書にない語でも)")
    func automaticKeepsImplausible() {
        let converter = converter
        converter.table["かてぃお"] = [("かてぃお", nil)]
        converter.scores["かてぃお"] = -40
        let harness = harness(.englishAuto, converter: converter)
        harness.type("kathio")
        #expect(harness.marked.text == "kathio")
    }

    @Test("R-05: 英字入力(自動)で空白を挟まずに英単語を打っても，英単語の後ろの日本語は日本語に戻す")
    func automaticRecoversAfterEnglishWord() {
        let converter = FakeConverter([
            "きょうは": [("今日は", nil)],
            "でかいぎ": [("で会議", nil)],
            "に": [("に", nil)],
        ])
        let harness = harness(.englishAuto, converter: converter, lexicon: ["zoom", "github", "push", "notification"])
        harness.type("kyouhazoom")
        harness.settle()
        #expect(harness.marked.text == "今日はzoom")
        harness.type("dekaigi")
        harness.settle()
        #expect(harness.marked.text == "今日はzoomで会議")
        harness.press(.enter)
        #expect(harness.committed == "今日はzoomで会議")
        #expect(harness.lastResult.handled)
        // 確定したあとも英語のままにならない．打鍵が止まらないまま確定しても，確定するときに分ける
        harness.type("githubni")
        harness.press(.space)
        #expect(harness.committed == "今日はzoomで会議githubに")
        // 英単語だけを続けた並びは英語のまま
        harness.type("pushnotification")
        harness.settle()
        #expect(harness.marked.text == "pushnotification")
    }

    @Test("R-05: 英語と日本語に分けるのは打鍵が止まったときで，打っているあいだは前に分けた結果に打ち足した英字をつなぐ")
    func automaticSplitsWhenSettled() {
        let converter = FakeConverter([
            "でかいぎ": [("で会議", nil)],
            "でかいぎを": [("で会議を", nil)],
        ])
        let harness = harness(.englishAuto, converter: converter, lexicon: ["zoom"])
        harness.type("zoomdekaigi")
        // 打鍵では分けない(打鍵を待たせない)．打鍵の合間に 1 歩ずつ分け，表示は変えない
        #expect(harness.marked.text == "zoomdekaigi")
        #expect(harness.session.awaitsSettle)
        #expect(harness.session.awaitsDeferredConversion)
        var steps = 0
        while harness.session.awaitsDeferredConversion, steps < 10 {
            harness.session.performDeferredConversion()
            steps += 1
        }
        #expect(steps == 2)
        #expect(harness.marked.text == "zoomdekaigi")
        // 打鍵が止まったら分けた結果を見せる
        harness.settle()
        #expect(harness.marked.text == "zoomで会議")
        #expect(!harness.session.awaitsSettle)
        harness.type("wo")
        #expect(harness.marked.text == "zoomで会議wo")
        harness.settle()
        #expect(harness.marked.text == "zoomで会議を")
    }

    @Test("R-05: 英語と日本語に分けて見せた並びも，Esc で英字に戻す")
    func automaticMixedEscape() {
        let converter = FakeConverter(["でかいぎ": [("で会議", nil)]])
        let harness = harness(.englishAuto, converter: converter, lexicon: ["zoom"])
        harness.type("zoomdekaigi")
        harness.settle()
        #expect(harness.marked.text == "zoomで会議")
        harness.press(.escape)
        #expect(harness.marked.text == "zoomdekaigi")
        harness.press(.enter)
        #expect(harness.committed == "zoomdekaigi")
    }

    @Test("R-02: 英語にも日本語にも読める語(「make」)は，前が英語なら英語，前が日本語なら日本語", arguments: [
        ("Let's ", "make"),
        ("試合に", "負け"),
        (nil, "make"),
    ] as [(String?, String)])
    func ambiguousByContext(preceding: String?, expected: String) {
        // 読みの長さでは見分けない(英単語にしない文字数を 0 にする)
        let harness = harness(.englishAuto, converter: converter) { $0.englishSkipLength = 0 }
        harness.context = InputContext(precedingText: preceding)
        harness.type("make")
        #expect(harness.marked.text == expected)
    }

    @Test("R-02: ローマ字入力で英語と見分けて英字のまま入れた語(「make」)も，分岐図の上の枝でかなに直せる")
    func englishWordHasKanaVariants() {
        let harness = harness(.romaji, converter: converter)
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("make")
        harness.settle()
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.text == "make")
        #expect(column?.variants == ["まけ", "マケ", "ﾏｹ"])
    }

    @Test("R-02: ローマ字入力では，短い語(「no」)は前が英語でも日本語にする")
    func shortWordStaysJapanese() {
        let converter = FakeConverter(["の": [("の", nil), ("野", nil)]])
        let harness = harness(.romaji, converter: converter, lexicon: ["no"])
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("no")
        harness.settle()
        #expect(harness.marked.text == "の")
    }

    @Test("R-02: 前の手がかりで見分けない設定なら，英字入力(自動)では英語にする")
    func ambiguousWithoutContext() {
        let harness = harness(.englishAuto, converter: converter) {
            $0.wordLanguage.usesContext = false
            $0.englishSkipLength = 0
        }
        harness.context = InputContext(precedingText: "試合に")
        harness.type("make")
        #expect(harness.marked.text == "make")
    }

    @Test("R-02: 不適切な語(「shine」→ しね)は，前が日本語でなければ日本語にしない")
    func offensiveStaysEnglish() {
        let harness = harness(.englishAuto, converter: converter)
        harness.type("shine")
        #expect(harness.marked.text == "shine")
    }

    @Test("R-02: 利用者が決めた「いつも英語」「いつも日本語」の語と，見分け方の決まりを先に使う")
    func userWords() {
        let japanese = harness(.englishAuto, converter: converter) { $0.wordLanguage.japaneseWords = ["make"] }
        japanese.type("make")
        #expect(japanese.marked.text == "負け")

        let english = harness(.englishAuto, converter: converter) { $0.wordLanguage.englishWords = ["kyouhaiitenki"] }
        english.type("kyouhaiitenki")
        #expect(english.marked.text == "kyouhaiitenki")

        let rule = harness(.englishAuto, converter: converter) {
            $0.wordLanguage.rules = [WordLanguageRule(word: "make", context: .afterJapanese, language: .english)]
        }
        rule.context = InputContext(precedingText: "試合に")
        rule.type("make")
        #expect(rule.marked.text == "make")
    }

    @Test("R-05: 英字入力(自動)でも Tab で分岐図を開き，Esc で英字に戻す")
    func automaticTab() {
        let converter = converter
        let harness = harness(.englishAuto, converter: converter)
        harness.type("kyouhaiitenki")
        harness.press(.tab)
        #expect(harness.lattice != nil)
        harness.press(.escape)
        #expect(harness.marked.text == "kyouhaiitenki")
    }

    @Test("R-05: 入力方式の切り替えはローマ字 → かな → 英字 → 英字(自動)の順")
    func cycle() {
        #expect(InputStyle.cycled == [.romaji, .kana, .english, .englishAuto])
        #expect(InputStyle.englishAuto.typesLetters)
        #expect(!InputStyle.romaji.typesLetters)
    }

    @Test("R-17: キー設定の表で，入力方式を決めて切り替えるコマンドを割り当てられる(英数のときは日本語にしてから)")
    func styleCommand() {
        var settings = DefaultSettings.settings
        // どの状態にも割り当てていないキー(F12)に入力方式のコマンドを置く
        settings.keymap.entries.append(KeymapEntry(.anywhere, KeyStroke(.function(12)), .englishAutoStyle))
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        #expect(session.handle(KeyEvent(.function(12)), context: InputContext()).actions.contains(.selectInputStyle(.englishAuto)))
        _ = session.setMode(.direct)
        let actions = session.handle(KeyEvent(.function(12)), context: InputContext()).actions
        #expect(actions.contains(.selectMode(.japanese)))
        #expect(actions.contains(.selectInputStyle(.englishAuto)))
        #expect(KeymapCommand.allCases.compactMap(\.inputStyle) == InputStyle.allCases)
    }

    // MARK: - ローマ字入力の英単語

    @Test("R-02: ローマ字入力で，前が英語の「make」は英語にし，そうでなければ日本語のまま", arguments: [
        ("Let's ", "make"),
        (nil, "負け"),
        ("試合に", "負け"),
    ] as [(String?, String)])
    func romajiAmbiguous(preceding: String?, expected: String) {
        let harness = harness(.romaji, converter: converter)
        harness.context = InputContext(precedingText: preceding)
        // 短い読みもライブ変換して確かめる(ライブ変換しない文字数を 0 にする)
        harness.settings.current.liveConversionSkipLength = 0
        harness.type("make")
        harness.settle()
        #expect(harness.marked.text == expected)
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    @Test("R-02: ローマ字入力で，英字の語に空白を挟まずに続けた語は，日本語の文の語として見分ける", arguments: [
        "PC", "これはPC",
    ])
    func romajiAfterEnglishTerm(preceding: String) {
        let harness = harness(.romaji, converter: converter)
        harness.context = InputContext(precedingText: preceding)
        harness.settings.current.liveConversionSkipLength = 0
        harness.type("make")
        harness.settle()
        #expect(harness.marked.text == "負け")
        harness.press(.enter)
        #expect(harness.committed == "負け")
    }

    @Test("R-02: ローマ字入力で，英字の語のあとによく続く語(「kara」→ から)は前が英語でも英単語にしない", arguments: [
        "PC ", "Let's ",
    ])
    func romajiParticleAfterEnglish(preceding: String) {
        let converter = FakeConverter(["から": [("から", nil), ("空", nil)]])
        let harness = harness(.romaji, converter: converter, lexicon: ["kara"])
        harness.context = InputContext(precedingText: preceding)
        harness.settings.current.liveConversionSkipLength = 0
        harness.type("kara")
        harness.settle()
        #expect(harness.marked.text == "から")
        harness.press(.enter)
        #expect(harness.committed == "から")
    }

    @Test("R-02: 打鍵が止まって英単語にした読みも，続けてローマ字を打てば語の途中だったので打ったままに戻して続ける")
    func romajiContinuesAfterPause() {
        let converter = FakeConverter(["さんたんし": [("三端子", nil)]])
        let harness = harness(.romaji, converter: converter, lexicon: ["san"])
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("san")
        harness.settle()
        #expect(harness.marked.text == "san")
        harness.type("ntannsi")
        harness.settle()
        #expect(harness.marked.text == "三端子")
        harness.press(.enter)
        #expect(harness.committed == "三端子")
    }

    @Test("R-02: 打鍵が止まって英単語にした読みは，Enter・Space・記号で語を終えればそのまま英単語にする")
    func romajiKeepsWordEndedAfterPause() {
        let harness = harness(.romaji, converter: converter)
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("make")
        harness.settle()
        harness.type(",")
        harness.press(.enter)
        #expect(harness.committed.hasPrefix("make"))
    }

    @Test("R-02: ローマ字入力でも，利用者が「いつも英語」にした語は英語にする")
    func romajiUserEnglish() {
        let harness = harness(.romaji, converter: converter) { $0.wordLanguage.englishWords = ["make"] }
        harness.type("make")
        harness.settle()
        #expect(harness.marked.text == "make")
    }

    @Test("設定の画面の「試す」は，入力と同じ見分け方で語ごとの結果を出し，前の語を次の語の手がかりにする")
    func preview() {
        var settings = DefaultSettings.settings
        // 読みの長さでは見分けない(英単語にしない文字数を 0 にする)
        settings.englishSkipLength = 0
        let preview = WordLanguagePreview(converter: converter, lexicon: FakeLexicon(words: ["make", "sense"]), settings: FakeSettings(settings))
        #expect(preview.preview("make sense").map(\.shown) == ["make", "sense"])
        #expect(preview.preview("make", precedingText: "試合に").map(\.shown) == ["負け"])
        let words = preview.preview("kyouhaiitenki make")
        #expect(words.map(\.language) == [.japanese, .japanese])
        #expect(words.map(\.shown) == ["今日はいい天気", "負け"])
    }

    @Test("かなで打った読みの英字の表記は，日本語の候補があればそれを，無ければ読みのカタカナを先に出す(「北斗raga発掘」「Maryより」)")
    func prefersJapaneseOverLatin() {
        let base = FakeConverter([
            "ほくとらがはっくつ": [("北斗raga発掘", nil), ("北斗ら蛾発掘す", nil), ("北斗らが発掘", nil)],
            "めありーより": [("Maryより", nil), ("目アリーの夜", nil)],
            "あいふぉんを": [("iPhoneを", nil), ("愛本を", nil)],
            "えすきゅーえるで": [("SQLで", nil), ("SQ選で", nil)],
        ])
        base.candidateWords["Maryより"] = [.init(text: "Mary", readingCount: 4), .init(text: "より", readingCount: 2)]
        let terms = EnglishTerms(bundled: FakeEnglishTermProvider(["iPhone"]), settings: FakeSettings(DefaultSettings.settings))
        let converter = SupplementedConverter(base, settings: FakeSettings(DefaultSettings.settings), calendar: FakeCalendar(), englishTerms: terms)
        #expect(converter.candidates(for: "ほくとらがはっくつ").first?.text == "北斗らが発掘")
        #expect(converter.candidates(for: "めありーより").prefix(2).map(\.text) == ["メアリーより", "Maryより"])
        // 英語の語の辞書の語と略語は，英字のまま
        #expect(converter.candidates(for: "あいふぉんを").first?.text == "iPhoneを")
        #expect(converter.candidates(for: "えすきゅーえるで").first?.text == "SQLで")
        // 英語の語を候補に足さない設定でも，変換器が出した英語の語は日本語に替えない
        var settings = DefaultSettings.settings
        settings.englishTermCandidates = false
        let off = FakeSettings(settings)
        let plain = SupplementedConverter(base, settings: off, calendar: FakeCalendar(), englishTerms: EnglishTerms(bundled: FakeEnglishTermProvider(["iPhone"]), settings: off))
        #expect(plain.candidates(for: "あいふぉんを").first?.text == "iPhoneを")
    }

    @Test("ユーザー辞書に英字で登録した語は，文の中でも英字のまま出す(「Hogeflareで」)．登録していない語は日本語を先に出す")
    func keepsRegisteredLatinWords() {
        let reading = "ほげふれあで"
        let base = FakeConverter([reading: [("Hogeflareで", nil), ("保下触れ阿で", nil), ("ホゲフレアで", nil)]])
        base.candidateWords["Hogeflareで"] = [.init(text: "Hogeflare", readingCount: 5), .init(text: "で", readingCount: 1)]
        func first(_ dictionary: [UserDictionaryEntry]) -> String? {
            var settings = DefaultSettings.settings
            settings.userDictionary = dictionary
            return SupplementedConverter(base, settings: FakeSettings(settings), calendar: FakeCalendar()).candidates(for: reading).first?.text
        }
        #expect(first([UserDictionaryEntry(reading: "ほげふれあ", word: "Hogeflare")]) == "Hogeflareで")
        #expect(first([UserDictionaryEntry(reading: "ほげふれあ", word: "Hogeflare Workers")]) == "Hogeflareで")
        #expect(first([]) == "ホゲフレアで")
        // 登録した語の読みを打っていなければ，登録していないのと同じ
        #expect(first([UserDictionaryEntry(reading: "べつのよみ", word: "Hogeflare")]) == "ホゲフレアで")
    }

    @Test("英字で登録した語だけを打っても，同じ読みのカタカナより英字を先に出す")
    func keepsRegisteredLatinWordAlone() {
        let base = FakeConverter(["ほげふれあ": [("Hogeflare", nil), ("ホゲフレア", nil)]])
        var settings = DefaultSettings.settings
        settings.userDictionary = [UserDictionaryEntry(reading: "ほげふれあ", word: "Hogeflare")]
        let converter = SupplementedConverter(base, settings: FakeSettings(settings), calendar: FakeCalendar())
        #expect(converter.candidates(for: "ほげふれあ").first?.text == "Hogeflare")
    }

    @Test("かなで打った外来語は，英語のつづりよりカタカナを先に出す(設定)")
    func prefersKatakana() {
        let base = FakeConverter([
            "らいぶへんかん": [("Live変換", nil), ("LIVE変換", nil), ("ライブ変換", nil)],
            "ぱそこんでめーるをおくる": [("PCでmailを送る", nil), ("パソコンでメールを送る", nil)],
            "あいでぃー": [("ID", nil)],
        ])
        let converter = SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar())
        #expect(converter.candidates(for: "らいぶへんかん").first?.text == "ライブ変換")
        #expect(converter.candidates(for: "らいぶへんかん").contains { $0.text == "Live変換" })
        #expect(converter.candidates(for: "ぱそこんでめーるをおくる").first?.text == "パソコンでメールを送る")
        // カタカナの候補が無ければ英語のつづりのまま
        #expect(converter.candidates(for: "あいでぃー").first?.text == "ID")
        var off = DefaultSettings.settings
        off.prefersKatakana = false
        #expect(SupplementedConverter(base, settings: FakeSettings(off), calendar: FakeCalendar()).candidates(for: "らいぶへんかん").first?.text == "Live変換")
    }

    @Test("R-02: 不適切な語を第 1 候補に出さない(設定)")
    func demotesOffensive() {
        let base = FakeConverter(["しね": [("死ね", nil), ("市ね", nil)], "ころす": [("殺す", nil)]])
        let converter = SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar())
        #expect(converter.candidates(for: "しね").first?.text == "市ね")
        #expect(converter.candidates(for: "ころす").first?.text == "ころす")
        var off = DefaultSettings.settings
        off.wordLanguage.avoidsOffensive = false
        #expect(SupplementedConverter(base, settings: FakeSettings(off), calendar: FakeCalendar()).candidates(for: "しね").first?.text == "死ね")
    }
}
