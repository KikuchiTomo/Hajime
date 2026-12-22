import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 英語の混ざる入力(R-02)とプログラミング中の決まり(R-06)．
/// 英単語は英単語の補正の受け持ちで，日本語の打ち間違いの見直しで日本語に直さない．分岐図では英単語を 1 つの文節にする
@Suite("英語の混ざる入力")
@MainActor
struct EnglishMixedScenarioTests {
    private func words(_ texts: [String], particles: Set<String> = []) -> [Candidate.Word] {
        texts.map { Candidate.Word(text: $0, readingCount: $0.count, startsWithParticle: particles.contains($0)) }
    }

    @Test("R-02: 英単語のあとの日本語を見直しても，英単語を日本語に直さない(「pythonがすごい」が「ぴょんがすごい」にならない)")
    func reviewKeepsEnglishWord() {
        let converter = FakeConverter(["pythonがすごい": [("pythonがすごい", nil)]])
        // 打ったキー全体を見直すと「ぴょん」に直してしまう訂正
        converter.corrections["pythongasugoi"] = [
            ReadingCorrection(keys: "pyongasugoi", reading: "ピョンガスゴイ", score: -1, cost: 1),
            ReadingCorrection(keys: "pythongasugoi", reading: KanaWidth.katakana(from: "pythonがすごい"), score: -20, cost: 0),
        ]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["python"]))
        harness.type("pythongasugoi")
        harness.settle()
        #expect(harness.marked.text == "pythonがすごい")
        #expect(!harness.marked.segments.contains { $0.style == .correction })
        harness.press(.enter)
        #expect(harness.committed == "pythonがすごい")
    }

    @Test("R-02: OS のスペルチェッカーだけが知る語(sri)を英字で見せても，打ち間違いの見直しでは，打ったキーの全体を日本語として読み直し，自動では直さずに示す", arguments: [true, false])
    func reviewsThroughSpellCheckerOnlyWord(isListed: Bool) {
        let converter = FakeConverter(["がくせいでした": [("学生でした", nil)], "がくsriでした": [("がくsriでした", nil)]])
        converter.scores = ["がくでーたで": -15, "がくでーたでした": -20]
        converter.corrections["gakusridesita"] = [
            ReadingCorrection(keys: "gakuseidesita", reading: "ガクセイデシタ", score: -10, cost: 1),
            ReadingCorrection(keys: "gakusridesita", reading: KanaWidth.katakana(from: "がくsりでした"), score: -40, cost: 0),
        ]
        let lexicon = FakeLexicon(words: ["sri"])
        lexicon.spellCheckerOnlyWords = isListed ? [] : ["sri"]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("gakusridesita")
        harness.settle()
        #expect(harness.marked.text == "がくsriでした")
        #expect((harness.note?.contains("もしかして") ?? false) == !isListed)
    }

    @Test("R-02: 打ったもの全体がかなとして読み切れる英単語の綴りなら，日本語にする(「mouse」→ 申せ)．日本語の書き方としてありえない読み(file)と，文の中の語，利用者が英語にした語は英単語にする", arguments: [
        ("mouse", "申せ", [String]()), ("file", "file", []), ("konomouseha", "このmouseは", []), ("mouse", "mouse", ["mouse"]),
    ])
    func wholeInputReadAsKana(keys: String, expected: String, englishWords: [String]) {
        let converter = FakeConverter(["もうせ": [("申せ", nil)]])
        converter.scores = ["もうせ": -8, "ふぃぇ": -40, "このもうせは": -60, "このでーたは": -10]
        let lexicon = FakeLexicon(words: ["mouse", "file"])
        var settings = DefaultSettings.settings
        settings.wordLanguage.englishWords = englishWords
        let harness = Harness(converter: converter, lexicon: lexicon, settings: settings)
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == expected)
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    @Test("R-02: 打ったもの全体がかなとして読み切れる綴りでも，英単語のほうがはっきりもっともらしければ，確定では英単語にする．止まったときは日本語のまま", arguments: [
        (-30.0, "data"), (-18.0, "だた"),
    ])
    func wholeInputOutweighed(score: Double, committed: String) {
        let converter = FakeConverter()
        converter.scores = ["だた": score, "でーた": -10]
        let lexicon = FakeLexicon(words: ["data"])
        lexicon.logRatios = ["data": -6]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("data")
        harness.settle()
        #expect(harness.marked.text == "だた")
        harness.press(.enter)
        #expect(harness.committed == committed)
        var settings = DefaultSettings.settings
        settings.wordLanguage.japaneseWords = ["data"]
        let chosen = Harness(converter: converter, lexicon: lexicon, settings: settings)
        chosen.type("data")
        chosen.press(.enter)
        #expect(chosen.committed == "だた")
    }

    @Test("R-02: 後ろに「する」の続く英単語は，動作の名詞を置いた文と比べる(「defuseする」．データする は不自然)．日本語の 1 語としても読める綴り(空手)では比べない", arguments: [
        ("suru", "する", false), ("wo", "を", false), ("suru", "する", true),
    ])
    func englishVerb(keys: String, following: String, isJapaneseWord: Bool) {
        let converter = FakeConverter()
        converter.words = ["でふせ": words(isJapaneseWord ? ["デフセ"] : ["で", "ふせ"])]
        converter.scores = ["かちをでふせ" + following: -40, "かちをでーた" + following: -60, "かちをこぴー" + following: -20]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["defuse"]))
        harness.type("katiwodefuse" + keys)
        harness.settle()
        #expect(harness.marked.text == "かちを" + (following == "する" && !isJapaneseWord ? "defuse" : "でふせ") + following)
    }

    @Test("R-02: 「記者でした」の「しゃでした」を，英単語(shade)に「する」が付いたものとみなさない．前が「を」なら，「でした」は続かないのでみなす", arguments: [
        ("kishadeshita", "きしゃでした"), ("woshadeshita", "をshadeした"),
    ])
    func copulaIsNotVerb(keys: String, expected: String) {
        let converter = FakeConverter()
        converter.scores = ["きしゃでした": -30, "きでーたした": -60, "きこぴーした": -10, "をしゃでした": -30, "をでーたした": -60, "をこぴーした": -10]
        converter.words = ["しゃで": words(["しゃ", "で"])]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["shade"]))
        harness.type(keys)
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    // MARK: - 英単語の綴りをそのまま打ったとき

    @Test("R-02: 子音で終わる英単語(「window」)は最後のキーが打ちかけで残るが，確定するときに英単語にする")
    func wordEndingWithConsonantOnCommit() {
        let harness = Harness(lexicon: FakeLexicon(words: ["window", "and"]))
        harness.type("window")
        #expect(harness.marked.text == "うぃんどw")
        harness.press(.enter)
        #expect(harness.committed == "window")
        // 読みの先頭から始まる語は，確定するときなら 3 文字から
        harness.type("and")
        harness.press(.enter)
        #expect(harness.committed == "windowand")
    }

    @Test("R-02: 子音で終わる英単語は，日本語の途中かもしれないので，打鍵が止まったときは日本語のまま見せ，確定では英単語にする", arguments: [
        ("hand", "はんd"), ("music", "むしc"), ("window", "うぃんどw"), ("shits", "しts"), ("meeting", "めえちんg"), ("tmux", "tmux"), ("button", "ぶっとん"),
    ])
    func wordEndingWithConsonantOnPause(keys: String, shown: String) {
        let converter = FakeConverter()
        converter.scores = ["めえちん": -40, "うぃんど": -40, "ぶっとん": -40]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: [keys]))
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == shown)
        harness.press(.enter)
        #expect(harness.committed == keys)
    }

    @Test("R-02: 1 語だけの英単語を Esc で戻すと，変換するとまた英単語になる読みでも，打ったままの読みを見せて確定する", arguments: [
        ("python", "pyてょん", "Python"),
    ])
    func escapeRestoresLoneWord(keys: String, reading: String, converted: String?) {
        let converter = FakeConverter(converted.map { [reading: [($0, nil)]] } ?? [:])
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: [keys]))
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == keys)
        harness.press(.escape)
        #expect(harness.marked.text == reading)
        harness.press(.enter)
        #expect(harness.committed == reading)
    }

    @Test("R-02: 文の途中の子音で終わる英単語(「きょうは」+「meeting」)も，変換・確定の前に英単語にする")
    func wordEndingWithConsonantInSentence() {
        let converter = FakeConverter(["きょうは": [("今日は", nil)], "おもいます": [("思います", nil)]])
        converter.scores = ["きょうはめえちん": -45, "きょうは": -10, "おもいます": -10, "おもいまs": -30, "おもい": -28]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["meeting", "mast"]))
        harness.type("kyouhameeting")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("meeting"))
        #expect(!harness.committed.contains("め"))
        // 短い語は，日本語の打ち間違い(「omoimast」)と取り違えやすいので英単語にしない
        harness.type("omoimast")
        harness.press(.enter)
        #expect(!harness.committed.hasSuffix("mast"))
    }

    @Test("R-02: Esc は読みを消さずに，英単語にした語を打ったままの読みに戻す．確定させた語も，いくつあっても．もう一度 Esc で読みを消す")
    func escapeRestoresTypedReading() {
        let converter = FakeConverter(["まけ": [("負け", nil)]])
        converter.scores = ["ふぃぇ": -34, "さゔぇ": -48, "をさゔぇした": -60, "した": -5, "を": -8, "ふぃぇをさゔぇした": -120, "さゔぇした": -60]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["file", "save"]))
        harness.type("file")
        harness.settle()
        #expect(harness.marked.text == "file")
        harness.press(.escape)
        #expect(harness.marked.text == "ふぃぇ")
        // 戻したあとは，止まっても，打ち足しても，確定しても英単語にし直さない
        harness.settle()
        #expect(harness.marked.text == "ふぃぇ")
        harness.type("wo")
        harness.settle()
        #expect(harness.marked.text == "ふぃぇを")
        harness.press(.enter)
        #expect(harness.committed == "ふぃぇを")
        // 次の読みでは，また英単語にする
        harness.type("filewosaveshita")
        harness.settle()
        #expect(harness.marked.text.hasPrefix("fileをsave"))
        harness.press(.escape)
        #expect(harness.marked.text == "ふぃぇをさゔぇした")
        // もう一度 Esc で読みを消す
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
    }

    @Test("R-02: 長い英単語の途中を別の語に直して確定させていても(「astronomy」の「stro」→ strew)，打ち終えた全体が英単語ならその英単語にする")
    func wholeTypedWordReplacesFrozenMisspelling() {
        let harness = Harness(lexicon: FakeLexicon(words: ["astronomy", "strew"], suggestions: ["stro": ["strew"]]))
        harness.type("astronomy")
        #expect(harness.marked.text != "astronomy")
        harness.press(.enter)
        #expect(harness.committed == "astronomy")
        // 変換でも同じ
        harness.type("astronomy")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "astronomyastronomy")
    }

    @Test("R-02: かなに読める長い英単語(「donation」→ どなちおん)は，1 文字あたりでは日本語に見えても，読み全体が日本語らしくなければ英単語にする")
    func longWordUnlikeJapaneseBecomesEnglish() {
        let converter = FakeConverter(["ありがと": [("ありがと", nil)]])
        converter.scores = ["どなちおん": -37, "ありがと": -9]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["donation", "arigato"]))
        harness.type("donation")
        harness.press(.enter)
        #expect(harness.committed == "donation")
        // 日本語として読める語は日本語のまま
        harness.type("arigato")
        harness.press(.enter)
        #expect(harness.committed == "donationありがと")
    }

    @Test("R-02: 綴りの誤りとして直したのが長い英単語の途中だったら(「schedu」→ schesu)，打ち終えた英単語(schedule)に替える")
    func longerWordReplacesEarlierMisspelling() {
        let harness = Harness(lexicon: FakeLexicon(words: ["schedule", "schesu"], suggestions: ["schedu": ["schesu"]]))
        harness.type("schedu")
        #expect(harness.marked.text == "schesu")
        harness.type("le")
        #expect(harness.marked.text == "schedule")
        harness.press(.enter)
        #expect(harness.committed == "schedule")
    }

    @Test("R-02: 英単語に続けて打った英字まで合わせると長い英単語になるとき(「down」+「load」)は，長い英単語にする")
    func frozenWordExtendsToLongerWord() {
        let harness = Harness(lexicon: FakeLexicon(words: ["down", "download"]))
        harness.type("download")
        harness.press(.enter)
        #expect(harness.committed == "download")
    }

    @Test("R-02: 英単語に続けた打ちかけの子音が日本語の頭だったら(「google」+「de」)，延ばした語(googled)にしない")
    func pendingConsonantAfterWordStartsJapanese() {
        let converter = FakeConverter(["きょうは": [("今日は", nil)]])
        converter.scores = ["きょうは": -10, "きょうはご": -20]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["google", "googled", "ogle"]))
        harness.type("kyouhagoogle")
        // 英単語の始まりは，前の読みがいちばん日本語らしくなるところ(きょうは + google．きょうはご + ogle にしない)
        #expect(harness.marked.text.hasSuffix("google"))
        #expect(!harness.marked.text.contains("ご"))
        harness.type("de")
        #expect(harness.marked.text.hasSuffix("googleで"))
    }

    @Test("R-02: 英単語に続けて打った「n」は助詞の打ちかけ(「windows」+「no」)．綴りの誤り(windowsn → windows)にしない")
    func nasalAfterWordIsNotMisspelling() {
        let converter = FakeConverter()
        converter.scores = ["の": -8, "うぃんどwsの": -54]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["windows"], suggestions: ["windowsn": ["windows"]]))
        harness.type("windowsno")
        #expect(harness.marked.text == "windowsの")
    }

    @Test("R-02: ローマ字として読めても日本語として読めない英単語(「file」→ ふぃぇ)は，打鍵が止まったときに英単語にする．文の途中でも，いくつあっても")
    func wordUnlikeJapaneseBecomesEnglish() {
        let converter = FakeConverter(["まけ": [("負け", nil)]])
        converter.scores = ["ふぃぇ": -34, "さゔぇ": -48, "まけ": -11, "をさゔぇした": -60, "した": -5, "を": -8, "ふぃぇをさゔぇした": -120, "さゔぇした": -60]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["file", "save", "make"]))
        harness.type("file")
        harness.settle()
        #expect(harness.marked.text == "file")
        harness.press(.enter)
        // 日本語として読める語(「make」→ まけ)は日本語のまま
        harness.type("make")
        harness.settle()
        #expect(harness.marked.text != "make")
        harness.press(.escape)
        harness.press(.escape)
        harness.type("filewosaveshita")
        harness.settle()
        #expect(harness.marked.text.hasPrefix("fileをsave"))
    }

    @Test("R-02: 読み全体が英語にも日本語にも読める語(「home」)を日本語として変換したときも，打ったままの英単語を一覧の 3 番目に出す")
    func typedEnglishWordIsListed() {
        let converter = FakeConverter(["ほめ": [("褒め", nil), ("ほめ", nil), ("誉め", nil)]])
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["home"]), settings: .listPresentation)
        harness.type("home")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["褒め", "ほめ", "home", "誉め"])
    }

    private func timeConverter() -> FakeConverter {
        let converter = FakeConverter([
            "ちめで": [("血目で", nil), ("ちめで", nil), ("地目で", nil)], "まけで": [("負けで", nil), ("まけで", nil), ("巻けで", nil)],
            "それで": [("それで", nil), ("其れで", nil)], "で": [("で", nil)], "ちめ": [("血目", nil), ("ちめ", nil)],
        ])
        // 英単語を含む文(EnglishSentence)は，前と後ろの読みの点の和に，どの語も同じ割合(-8)を足したもの
        converter.scores = ["ちめ": -15, "まけ": -11.4, "それ": -7.3, "で": -10, "ちめで": -16, "まけで": -13, "それで": -7]
        return converter
    }

    @Test("R-02: 英単語に助詞を続けた読み(「time」+「で」)は日本語を先にし，英単語にした文を，日本語の文との差が小さければ 2 番目，大きければ 3 番目に並べる．よく使う日本語(それで)には並べない")
    func englishAlternativeIsListed() {
        let lexicon = FakeLexicon(words: ["time", "make", "sore"])
        let harness = Harness(converter: timeConverter(), lexicon: lexicon, settings: .listPresentation)
        harness.type("timede")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["血目で", "timeで", "ちめで", "地目で"])
        // 2 番目を選ぶと，英単語にした文を確定する
        harness.type("2")
        #expect(harness.committed == "timeで")
        harness.type("makede")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["負けで", "まけで", "makeで", "巻けで"])
        harness.press(.escape)
        harness.press(.escape)
        harness.type("sorede")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["それで", "其れで"])
    }

    @Test("R-02: ツリー表示でも，英単語に助詞を続けた読みの文節に，英単語にした候補を並べる．第 1 候補は日本語のまま")
    func englishAlternativeIsInLattice() {
        let lexicon = FakeLexicon(words: ["time"])
        let harness = Harness(converter: timeConverter(), lexicon: lexicon)
        harness.type("timede")
        harness.press(.space)
        let column = harness.lattice?.columns.first
        #expect(column?.text.hasPrefix("血目") == true)
        #expect(column?.alternatives.dropFirst().first?.hasPrefix("time") == true)
    }

    @Test("R-02: 文の途中の英単語(「この」+「game」+「で」)も，日本語を先にして英単語にした文を並べる．日本語の語の途中(眺めを)には並べない")
    func englishAlternativeInSentence() {
        let converter = FakeConverter([
            "このがめで": [("この瓶で", nil), ("このがめで", nil)], "この": [("この", nil)], "で": [("で", nil)],
            "ながめを": [("眺めを", nil), ("ながめを", nil)], "あたらしいとけんいする": [("新しいと権威する", nil)], "あたらしい": [("新しい", nil)], "にする": [("にする", nil)],
        ])
        converter.scores = ["この": -8, "で": -10, "このがめで": -24, "な": -10, "を": -9.4, "ながめを": -12,
                            "あたらしいとけんいする": -28, "あたらしいでーたにする": -22]
        let lexicon = FakeLexicon(words: ["game", "token"])
        let harness = Harness(converter: converter, lexicon: lexicon, settings: .listPresentation)
        harness.type("konogamede")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["この瓶で", "このgameで", "このがめで"])
        harness.press(.escape)
        harness.press(.escape)
        // 英単語を含む文(な + game + を)より，全体(眺めを)の方がずっともっともらしい
        harness.type("nagamewo")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["眺めを", "ながめを"])
        harness.press(.escape)
        harness.press(.escape)
        // 英単語の終わりが次のかなの綴りにかかるもの(token + に → とけんい)にも並べる
        harness.type("atarasiitokennisuru")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["新しいと権威する", "新しいtokenにする"])
        // ツリー表示では，その語を含む文節に入れる
        let tree = Harness(converter: converter, lexicon: lexicon)
        tree.type("konogamede")
        tree.press(.space)
        #expect(tree.lattice?.columns.contains { $0.alternatives.contains { $0.contains("game") } } == true)
        #expect(tree.marked.text.contains("game") == false)
    }

    /// 文の途中の英単語を含む読みを一覧で変換したときの候補．日本語の候補は 6 つ．game は日本語の文との差が小さく(1)，senate と rune は大きい(6)
    private func innerEnglishEntries(_ keys: String, _ change: (inout Settings) -> Void) -> [String]? {
        func japanese(_ texts: [String]) -> [(text: String, readingCount: Int?)] { texts.map { (text: $0, readingCount: nil) } }
        let converter = FakeConverter([
            "このがめで": japanese(["この瓶で", "このがめで", "この亀で", "此の瓶で", "コノガメデ", "このガメで"]),
            "このせなてで": japanese(["このセナテで", "このせなてで", "此のセナテで", "コノセナテデ", "この背なてで", "この瀬なてで"]),
            "このるねで": japanese(["このルネで", "このるねで"]), "この": [("この", nil)], "で": [("で", nil)],
        ])
        converter.scores = ["このがめで": -25, "このるねで": -20, "このせなてで": -20, "このでーたで": -18]
        let lexicon = FakeLexicon(words: ["game", "rune", "senate"])
        var settings = Settings.listPresentation
        change(&settings)
        let harness = Harness(converter: converter, lexicon: lexicon, settings: settings)
        harness.type(keys)
        harness.press(.space)
        return harness.panel?.entries.map(\.text)
    }

    @Test("R-02: 文の途中の英単語を並べる位置は，既定では日本語の文との差が小さい語が 2 番目，ほかの語が 3 番目．設定で変えられる")
    func englishAlternativePositionSetting() {
        #expect(innerEnglishEntries("konogamede") { _ in }?.firstIndex(of: "このgameで") == 1)
        #expect(innerEnglishEntries("konosenatede") { _ in }?.firstIndex(of: "このsenateで") == 2)
        #expect(innerEnglishEntries("konogamede") { $0.commonEnglishWordPosition = 4 }?.firstIndex(of: "このgameで") == 3)
        #expect(innerEnglishEntries("konosenatede") { $0.otherEnglishWordPosition = 5 }?.firstIndex(of: "このsenateで") == 4)
        // 差が小さい語の位置は，ほかの語の位置を変えても変わらない(逆も)
        #expect(innerEnglishEntries("konogamede") { $0.otherEnglishWordPosition = 5 }?.firstIndex(of: "このgameで") == 1)
        #expect(innerEnglishEntries("konosenatede") { $0.commonEnglishWordPosition = 4 }?.firstIndex(of: "このsenateで") == 2)
        // 第 1 候補は日本語のまま
        #expect(innerEnglishEntries("konosenatede") { $0.otherEnglishWordPosition = DefaultSettings.otherEnglishWordPositionRange.lowerBound }?.first == "このセナテで")
    }

    @Test("R-02: そのほかの英単語を「表示しない」にすると，日本語の文との差が小さい英単語だけを並べる")
    func hiddenOtherEnglishWord() {
        let hide: (inout Settings) -> Void = { $0.otherEnglishWordPosition = DefaultSettings.hiddenEnglishWordPosition }
        #expect(innerEnglishEntries("konosenatede", hide)?.contains("このsenateで") == false)
        #expect(innerEnglishEntries("konosenatede", hide)?.count == 6)
        #expect(innerEnglishEntries("konogamede", hide)?.firstIndex(of: "このgameで") == 1)
    }

    @Test("R-02: そのほかの英単語は，設定の文字数以上の語だけを並べる(既定は 3 文字)")
    func otherEnglishWordMinimumLength() {
        #expect(innerEnglishEntries("konorunede") { _ in } == ["このルネで", "このるねで", "このruneで"])
        #expect(innerEnglishEntries("konorunede") { $0.otherEnglishWordMinimumLength = 5 } == ["このルネで", "このるねで"])
        #expect(innerEnglishEntries("konosenatede") { $0.otherEnglishWordMinimumLength = 7 }?.contains("このsenateで") == false)
        #expect(innerEnglishEntries("konosenatede") { $0.otherEnglishWordMinimumLength = 6 }?.contains("このsenateで") == true)
        // 差が小さい英単語は文字数によらない
        #expect(innerEnglishEntries("konogamede") { $0.otherEnglishWordMinimumLength = 8 }?.firstIndex(of: "このgameで") == 1)
    }

    @Test("R-02: 長い英単語の後ろの部分(「machine」の「chine」)より，長い英単語のほうがもっともらしければ，長い英単語にする")
    func tailOfLongerWord() {
        let converter = FakeConverter(["このまちねで": [("このマチネで", nil)]])
        converter.scores = ["このまちねで": -60, "このでーたで": -18, "このまでーたで": -30]
        let lexicon = FakeLexicon(words: ["chine", "machine"])
        lexicon.logRatios = ["chine": -12, "machine": -6]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("konomachinede")
        harness.press(.enter)
        #expect(harness.committed == "このmachineで")
    }

    @Test("R-02: 設定「英単語も候補に表示」をオフにすると，英単語にした候補を並べない")
    func englishAlternativeSetting() {
        var settings = Settings.listPresentation
        settings.englishWordCandidates = false
        let harness = Harness(converter: timeConverter(), lexicon: FakeLexicon(words: ["time", "home"]), settings: settings)
        harness.type("timede")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["血目で", "ちめで", "地目で"])
        #expect(Settings().englishWordCandidates)
    }

    @Test("R-02: 先頭だけを大文字にして打った英単語(「Android」)は，続きの小文字をかなにせず英単語にする．後ろの助詞は日本語にする")
    func capitalizedWord() {
        let converter = FakeConverter()
        converter.scores = ["は": -8]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["android"]))
        harness.type("Android")
        harness.press(.enter)
        #expect(harness.committed == "Android")
        harness.type("Androidha")
        #expect(harness.marked.text == "Androidは")
        harness.press(.enter)
        // 辞書に無い語(人名など)は今までどおり．綴りも直さない
        let unknown = Harness(lexicon: FakeLexicon(words: ["python"], suggestions: ["Pyhton": ["Python"]]))
        unknown.type("Pyhton")
        #expect(!unknown.marked.segments.contains { $0.style == .correction })
    }

    private func mixedCaseLexicon() -> FakeLexicon {
        let lexicon = FakeLexicon(words: ["iphone", "phon", "phoned", "github", "macos", "ios", "typescript", "type", "script", "go", "memo", "me", "aha"])
        lexicon.spellings = ["iphone": "iPhone", "github": "GitHub", "macos": "macOS", "ios": "iOS", "typescript": "TypeScript"]
        return lexicon
    }

    @Test("R-02: 大文字と小文字の混ざる辞書の語(「iPhone」)は，打ったとおりの英単語にする．後ろの日本語はかなにする", arguments: [
        ("iPhone", "iPhone"), ("iPhonedetoru", "iPhoneでとる"), ("macOSwo", "macOSを"), ("iOSno", "iOSの"),
        ("kyouhaiPhone", "きょうはiPhone"), ("TypeScriptni", "TypeScriptに"), ("GitHubnioku", "GitHubにおく"),
    ])
    func mixedCaseTerm(typed: String, expected: String) {
        let harness = Harness(lexicon: mixedCaseLexicon())
        harness.type(typed)
        #expect(harness.marked.text == expected)
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    @Test("R-02: 子音で終わる大文字の混ざる語(「GitHub」)は，打鍵が止まったときと確定の前に英単語にする．Esc で打ったままに戻せる")
    func mixedCaseTermEndingWithConsonant() {
        let harness = Harness(lexicon: mixedCaseLexicon())
        harness.type("GitHub")
        #expect(harness.marked.text == "GいtHうb")
        harness.settle()
        #expect(harness.marked.text == "GitHub")
        harness.press(.enter)
        #expect(harness.committed == "GitHub")
        harness.type("GitHub")
        harness.press(.enter)
        #expect(harness.committed == "GitHubGitHub")
        harness.type("iPhone")
        #expect(harness.marked.text == "iPhone")
        harness.press(.escape)
        #expect(harness.marked.text == "いPほね")
        // 戻したあとは英単語にし直さない．見えているとおりに確定する
        harness.press(.enter)
        #expect(harness.committed == "GitHubGitHubいPほね")
        // 打鍵が止まって英単語にした語も，読みを消さずに戻す
        harness.type("GitHub")
        harness.settle()
        harness.press(.escape)
        #expect(harness.marked.text == "GいtHうb")
        harness.press(.enter)
        #expect(harness.committed == "GitHubGitHubいPほねGいtHうb")
    }

    @Test("R-02: 先頭だけが大文字の 2 文字の辞書の語(「Go」)は，助詞が続いたときと確定の前に英単語にする")
    func capitalizedShortWord() {
        let harness = Harness(lexicon: mixedCaseLexicon())
        harness.type("Go")
        #expect(harness.marked.text == "Gお")
        harness.type("wokaku")
        #expect(harness.marked.text == "Goをかく")
        harness.press(.enter)
        harness.type("Go")
        harness.press(.enter)
        #expect(harness.committed == "GoをかくGo")
        // もっと長い英単語の頭(「Memo」の Me)は，その語のままにする
        let longer = Harness(lexicon: mixedCaseLexicon())
        longer.type("Memowo")
        #expect(longer.marked.text == "Memoを")
    }

    @Test("R-02: 大文字 1 つで周りを英単語にしない(「A は」「A と B」)．辞書の書き方と違う並びも打ったまま", arguments: [
        ("Aha", "Aは"), ("AtoB", "AとB"), ("Tsyatu", "Tしゃつ"), ("Tsyatuwo", "Tしゃつを"), ("atarasiiOS", "あたらしいOS"), ("konoIMEha", "このIMEは"), ("IPhone", "IPほね"),
    ])
    func uppercaseAmongJapaneseStays(typed: String, expected: String) {
        let lexicon = mixedCaseLexicon()
        lexicon.words.formUnion(["atob", "ime", "ts"])
        // 語の頭の小文字が前の日本語の続きに読めるとき(「あたらしい」+ OS)は，日本語のまま
        let converter = FakeConverter()
        converter.scores = ["あたらし": -12.4, "あたらしい": -11]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type(typed)
        harness.settle()
        #expect(harness.marked.text == expected)
    }

    @Test("R-02: 読みが短くても，日本語として読めない英単語(「midi」→ みぢ)は英単語にする．1 文字の読み(「chi」→ ち)は日本語のまま")
    func shortWordUnlikeJapanese() {
        let converter = FakeConverter(["いちにち": [("一日", nil)]])
        converter.scores = ["みぢ": -24, "を": -8, "みぢを": -40, "ち": -11, "にち": -9, "いちにち": -12]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["midi", "chi"]))
        // 1 語だけなら，日本語の書き方としてありうる読み(みぢか の途中)なので，止まったときは日本語のまま見せる
        harness.type("midi")
        harness.settle()
        #expect(harness.marked.text == "みぢ")
        harness.press(.enter)
        harness.type("midiwo")
        harness.settle()
        #expect(harness.marked.text == "midiを")
        harness.press(.enter)
        harness.type("ichinichi")
        harness.settle()
        harness.press(.enter)
        #expect(harness.committed == "midimidiを一日")
    }

    @Test("R-02: 日本語の語の途中(「ganbatte」の「nba」)を英単語にしない")
    func wordInsideJapaneseStaysJapanese() {
        let converter = FakeConverter(["がんばって": [("頑張って", nil)]])
        converter.scores = ["んば": -30, "って": -6, "んばって": -40, "がんばって": -10]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["nba"]))
        harness.type("ganbatte")
        harness.settle()
        harness.press(.enter)
        #expect(harness.committed == "頑張って")
    }

    @Test("R-02: 英単語に続けた打ちかけの子音が，続く語の頭(「する」の「す」)になったら，延ばした語(googles)にしない")
    func pendingConsonantStartsFollowingWord() {
        let harness = Harness(lexicon: FakeLexicon(words: ["google", "googles"]))
        harness.type("googlesuru")
        #expect(harness.marked.text == "googleする")
    }

    @Test("R-02: 綴りの誤りとして直した語(「crusa」→ cruse)のあとが助詞のように読めても(「de」)，打ち終えた英単語(crusade)を先にする")
    func exactWordBeatsMisspellingBeforeParticle() {
        let harness = Harness(lexicon: FakeLexicon(words: ["crusade", "cruse"], suggestions: ["crusa": ["cruse"]]))
        harness.type("crusa")
        #expect(harness.marked.text == "cruse")
        harness.type("de")
        #expect(harness.marked.text == "crusade")
    }

    /// 大文字と小文字を区別する英単語の辞書(スペルチェッカーと同じ．FakeLexicon は区別しない)
    private final class CaseSensitiveLexicon: EnglishLexicon {
        let words: Set<String>
        init(_ words: Set<String>) { self.words = words }
        func isWord(_ text: String) -> Bool { words.contains(text) }
        func suggestions(for text: String) -> [String] { [] }
    }

    @Test("R-02: 小文字で打った固有名詞(「microsoft」)は，先頭を大文字にした形が辞書にあればその形にする．ローマ字として読める語(「osaka」)はしない")
    func lowercaseProperNoun() {
        let converter = FakeConverter(["おさか": [("大阪", nil)]])
        let session = InputSession(converter: converter, lexicon: CaseSensitiveLexicon(["Microsoft", "Osaka"]), settings: FakeSettings())
        func commit(_ text: String) -> String {
            for character in text { _ = session.handle(KeyEvent(.character(character)), context: InputContext()) }
            return session.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { action -> String? in
                if case .commit(let value) = action { return value }
                return nil
            }.joined()
        }
        #expect(commit("microsoft") == "Microsoft")
        #expect(commit("osaka") == "大阪")
    }

    private func demoConverter() -> FakeConverter {
        FakeConverter(["でも": [("でも", nil), ("デモ", nil), ("手も", nil)], "demo": [("demo", nil)]])
    }

    @Test("R-02: 前が英語で英単語にした語(「demo」)も，一覧でローマ字として読んだ日本語(でも・手も)を選べる")
    func frozenWordKeepsJapaneseInList() {
        let harness = Harness(converter: demoConverter(), lexicon: FakeLexicon(words: ["demo"]), settings: .listPresentation)
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("demo")
        harness.settle()
        #expect(harness.marked.text == "demo")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["demo", "でも", "デモ", "手も"])
        harness.type("4")
        #expect(harness.committed == "手も")
    }

    @Test("R-02: 前が英語で英単語にした語(「demo」)も，分岐図でローマ字として読んだ日本語を選べる．かなは上の枝に出す")
    func frozenWordKeepsJapaneseInLattice() {
        let harness = Harness(converter: demoConverter(), lexicon: FakeLexicon(words: ["demo"]))
        harness.context = InputContext(precedingText: "Let's ")
        harness.type("demo")
        harness.settle()
        harness.press(.space)
        let column = harness.lattice?.columns.first
        #expect(column?.text == "demo")
        #expect(column?.alternatives == ["demo", "手も"])
        #expect(column?.variants == ["でも", "デモ", "ﾃﾞﾓ"])
    }

    /// 「めちゃくちゃ」を語の途中(metyaku)で止まると，「met」+「やく」に取り違える読みの点数
    private func mechakuchaConverter() -> FakeConverter {
        let converter = FakeConverter([
            "めちゃくちゃ": [("めちゃくちゃ", nil), ("滅茶苦茶", nil)],
            "めちゃく": [("目着", nil)],
            "めちゃ": [("目茶", nil)],
        ])
        converter.scores = ["めちゃく": -27, "やく": -10, "めちゃくちゃ": -10, "やくちゃ": -22, "めちゃ": -11]
        return converter
    }

    @Test("R-02: 語の途中で打鍵が止まって英単語にした語は，続きを打ったあとに見分け直して日本語に戻す(metyaku + tya → めちゃくちゃ)",
          arguments: [true, false])
    func tentativeWordIsReconsidered(settles: Bool) {
        let harness = Harness(converter: mechakuchaConverter(), lexicon: FakeLexicon(words: ["met"]))
        harness.type("metyaku")
        harness.settle()
        #expect(harness.marked.text == "metやく")
        harness.type("tya")
        #expect(harness.marked.text == "metやくちゃ")
        // 打鍵が止まったときも，止まる前に確定したときも見分け直す
        if settles {
            harness.settle()
            #expect(harness.marked.text == "めちゃくちゃ")
        }
        harness.press(.enter)
        #expect(harness.committed == "めちゃくちゃ")
    }

    @Test("R-02: 打鍵が止まって英単語にした語は，続きを打ったあとも英単語と見分ければ英単語のまま(gitwo + tukau → gitを使う)")
    func tentativeWordStaysEnglish() {
        let converter = FakeConverter(["gitをつかう": [("gitを使う", nil)]])
        converter.scores = ["ぎとぉ": -35, "を": -9, "ぎとぉつかう": -52, "をつかう": -16]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["git"]))
        harness.type("gitwo")
        harness.settle()
        #expect(harness.marked.text == "gitを")
        harness.type("tukau")
        #expect(harness.marked.text == "gitを使う")
        harness.settle()
        #expect(harness.marked.text == "gitを使う")
        harness.press(.enter)
        #expect(harness.committed == "gitを使う")
    }

    @Test("R-02: 綴りの途中で終わる英単語にした文節にも，打ったキーをローマ字として読んだ日本語の候補を出す．かなは上の枝に出す")
    func wordEndingInsideSpellingKeepsJapaneseInLattice() {
        let harness = Harness(converter: mechakuchaConverter(), lexicon: FakeLexicon(words: ["met"]))
        harness.type("metyaku")
        harness.settle()
        harness.press(.space)
        let column = harness.lattice?.columns.first
        #expect(column?.text == "metやく")
        #expect(column?.alternatives == ["metやく", "目着"])
        #expect(column?.variants == ["めちゃく", "メチャク", "ﾒﾁｬｸ"])
    }

    @Test("R-02: 英単語にした文節の区切りを変えても，新しい区切りの読みで日本語の候補を出す")
    func resizedSegmentKeepsJapanese() {
        let harness = Harness(converter: mechakuchaConverter(), lexicon: FakeLexicon(words: ["met"]))
        harness.type("metyaku")
        harness.settle()
        harness.press(.space)
        // 「metや」｜「く」
        harness.press(.left, .shift)
        var column = harness.lattice?.columns.first
        #expect(column?.text == "metや")
        #expect(column?.alternatives == ["metや", "目茶"])
        #expect(column?.variants == ["めちゃ", "メチャ", "ﾒﾁｬ"])
        // 「met」だけではローマ字として読めないので，日本語の候補は無い
        harness.press(.left, .shift)
        column = harness.lattice?.columns.first
        #expect(column?.text == "met")
        #expect(column?.alternatives == ["met"])
        // 「me」は「め」
        harness.press(.left, .shift)
        column = harness.lattice?.columns.first
        #expect(column?.text == "me")
        #expect(column?.variants == ["め", "メ", "ﾒ"])
        // 元の長さに戻しても候補は残る
        for _ in 0..<3 { harness.press(.right, .shift) }
        #expect(harness.lattice?.columns.first?.alternatives == ["metやく", "目着"])
    }

    @Test("R-02: 綴りの途中で終わる英単語にした語も，一覧でローマ字として読んだ日本語を第 1 候補のすぐ後ろから選べる")
    func wordEndingInsideSpellingKeepsJapaneseInList() {
        let harness = Harness(converter: mechakuchaConverter(), lexicon: FakeLexicon(words: ["met"]), settings: .listPresentation)
        harness.type("metyaku")
        harness.settle()
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["metやく", "目着"])
        harness.type("2")
        #expect(harness.committed == "目着")
    }

    @Test("R-02: 日本語として読めない読み(「git」+「を」→ ぎとぉ)の候補は，英単語の候補の後ろに並べる")
    func implausibleJapaneseGoesLast() {
        let converter = FakeConverter(["gitを": [("gitを", nil), ("GITを", nil)], "ぎとぉ": [("義とぉ", nil)]])
        converter.scores = ["ぎとぉ": -35, "を": -9]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["git"]))
        harness.type("gitwo")
        harness.press(.space)
        let column = harness.lattice?.columns.first
        #expect(column?.text == "gitを")
        #expect(column?.alternatives == ["gitを", "GITを", "義とぉ"])
    }

    @Test("R-02: 英単語より後ろの日本語の打ち間違いは直し，Esc で打ったままに戻せる")
    func reviewsJapaneseAfterEnglish() {
        let converter = FakeConverter()
        converter.corrections["noyoudesu"] = [
            ReadingCorrection(keys: "noyoidesu", reading: "ノヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "noyoudesu", reading: "ノヨウデス", score: -40, cost: 0),
        ]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["python"]))
        harness.type("pythonnoyoudesu")
        harness.settle()
        #expect(harness.marked.text == "pythonのよいです")
        #expect(harness.marked.segments.contains { $0.style == .correction })
        harness.press(.escape)
        #expect(harness.marked.text == "pythonのようです")
    }

    @Test("R-02: Shift で打った英字(「IME」)のあとも，英字は見直しに含めない")
    func reviewSkipsShiftedLetters() {
        let converter = FakeConverter()
        converter.corrections["hayoudesu"] = [
            ReadingCorrection(keys: "hayoidesu", reading: "ハヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "hayoudesu", reading: "ハヨウデス", score: -40, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("konoIMEhayoudesu")
        harness.settle()
        #expect(harness.marked.text == "このIMEはよいです")
    }

    @Test("R-02: ローマ字として読めてしまう英単語も，助詞が続いて日本語より確からしければ英単語にする(「gitwotukau」→「gitを使う」)")
    func wordReadAsRomaji() {
        let converter = FakeConverter(["gitをつかう": [("gitを使う", nil)]])
        converter.scores = ["ぎとぉつかう": -52, "をつかう": -16]
        // 打ったキー全体を見直すと「必要」にしてしまう訂正
        converter.corrections["gitwotukau"] = [
            ReadingCorrection(keys: "hituyou", reading: "ヒツヨウ", score: -1, cost: 3),
            ReadingCorrection(keys: "gitwotukau", reading: "ギトォツカウ", score: -30, cost: 0),
        ]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["git"]))
        harness.type("gitwotukau")
        harness.settle()
        #expect(harness.marked.text == "gitを使う")
        harness.press(.enter)
        #expect(harness.committed == "gitを使う")
    }

    @Test("R-02: 打鍵が止まる前に Enter を押しても，ローマ字として読めてしまう英単語を英単語にして確定する")
    func wordReadAsRomajiOnEnter() {
        let converter = FakeConverter(["gitをつかう": [("gitを使う", nil)]])
        converter.scores = ["ぎとぉつかう": -52, "をつかう": -16]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["git"]))
        harness.type("gitwotukau")
        harness.press(.enter)
        #expect(harness.committed == "gitを使う")
    }

    @Test("R-02: 日本語の語の途中を英単語にしない．すぐ Enter を押しても，打鍵が止まっても，Space でも同じ", arguments: [
        // 前と後ろを別々に見ると「さか」「にく」は自然でも，名詞をはさんだ文(さか + 名詞 + にく)は不自然
        ("sakanatoniku", "さかなとにく", "nato", ["さかなとにく": -31.7, "さかでーたにく": -42.0], -3.4),
        ("konotaiposite", "このたいぽして", "ipo", ["このたいぽして": -31.0, "このたでーたして": -30.0], -3.7),
        // つながりは自然でも，日本語の文にめったに出ない語
        ("jikantootto", "じかんとおっと", "toot", ["じかんとおっと": -28.0, "じかんでーたと": -21.0], -8.5),
    ], ["", "settle", "space"])
    func keepsJapaneseWordWhole(row: (keys: String, reading: String, english: String, scores: [String: Double], ratio: Double), step: String) {
        let converter = FakeConverter([row.reading: [("日本語", nil)]])
        converter.scores = row.scores
        let lexicon = FakeLexicon(words: [row.english])
        lexicon.logRatios = [row.english: row.ratio]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type(row.keys)
        if step == "settle" { harness.settle() }
        if step == "space" { harness.press(.space) }
        harness.press(.enter)
        #expect(harness.committed == "日本語")
    }

    @Test("R-02: 辞書の点では英単語のほうがよくても，文字のつながりの言語モデルが日本語をはっきり選ぶなら日本語のままにする(「ふねがみなとに」の nato)", arguments: [
        (["船が港に": -30.0, "舟上データに": -50.0], false), (["船が港に": -40.0, "舟上データに": -20.0], true),
    ])
    func confirmsWithLanguageModel(sentences: [String: Double], isEnglish: Bool) {
        let converter = FakeConverter()
        converter.scores = ["ふねがみなとに": -57, "ふねがみでーたに": -52, "なと": -16]
        converter.words = ["ふねがみなとに": words(["船が", "港に"]), "ふねがみでーたに": words(["舟上", "データに"])]
        converter.sentenceScoreTable = sentences
        let lexicon = FakeLexicon(words: ["nato"])
        lexicon.logRatios = ["nato": -3.4]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("hunegaminatoni")
        harness.press(.enter)
        #expect(harness.committed.contains("nato") == isEnglish)
    }

    @Test("R-02: 辞書のカタカナの語の途中を英単語にしない．辞書の点でも言語モデルでも英単語のほうがよくても，すぐ Enter・止まって Enter・Space で同じ", arguments: [
        ("machigaetetaiposite", "まちがえてたいぽして", ["まちがえて", "タイポ", "して"], "ipo", "まちがえてたでーたして"),
        ("raibutaiposita", "らいぶたいぽした", ["ライブ", "タイポ", "した"], "ipo", "らいぶたでーたした"),
        ("taiposite", "たいぽして", ["タイポ", "して"], "ipo", "たでーたして"),
        ("konotaiposite", "このたいぽして", ["この", "タイポ", "して"], "ipo", "このたでーたして"),
        // 打っている途中(語の終わりで止まったところ)
        ("machigaetetaipo", "まちがえてたいぽ", ["まちがえて", "タイポ"], "ipo", "まちがえてたでーた"),
        ("kinounoagitosite", "きのうのあぎとして", ["きのう", "の", "アギト", "して"], "agi", "きのうのでーたとして"),
        // 英単語の始まりは語の切れ目でも，終わりがカタカナの語の途中
        ("sugoivienowa-zudesu", "すごいゔぃえのわーずです", ["すごい", "ヴィエノワーズ", "です"], "vie", "すごいでーたのわーずです"),
    ], ["", "settle", "space"])
    func keepsLoanwordWhole(row: (keys: String, reading: String, words: [String], english: String, sentence: String), step: String) {
        let converter = FakeConverter([row.reading: [("日本語", nil)]])
        converter.scores = [row.reading: -55, row.sentence: -44, "いぽ": -25, "あぎ": -20, "ゔぃえ": -30]
        converter.words = [row.reading: words(row.words), row.sentence: words([String(row.sentence)])]
        converter.sentenceScoreTable = [row.words.joined(): -52, row.sentence: -40]
        let lexicon = FakeLexicon(words: [row.english])
        lexicon.logRatios = [row.english: -3.7]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type(row.keys)
        if step == "settle" {
            harness.settle()
            #expect(harness.marked.text == "日本語")
        }
        if step == "space" { harness.press(.space) }
        harness.press(.enter)
        #expect(harness.committed == "日本語")
    }

    @Test("R-02: 同じ綴りの日本語の書き方のほうが多く使われる語(川崎・日立・侍・野手)は，点が高くても英単語にしない．Space の候補には英単語にした文も並べる．「いつも英語」にした語は英単語にする", arguments: [
        ("watasinokawasakidesu", "わたしのかわさきです", "kawasaki"), ("watasinohitachidesu", "わたしのひたちです", "hitachi"),
        ("watasinosamuraidesu", "わたしのさむらいです", "samurai"), ("watasinonotedesu", "わたしののてです", "note"),
    ])
    func keepsJapaneseSpelling(keys: String, reading: String, english: String) {
        func harness(japanese: Bool, alwaysEnglish: Bool = false) -> Harness {
            let converter = FakeConverter([reading: [("日本語", nil), ("ほか", nil)], "わたしの": [("私の", nil)], "です": [("です", nil)]])
            converter.scores = [reading: -41, "わたしのでーたです": -27, "のて": -16]
            let lexicon = FakeLexicon(words: [english])
            lexicon.logRatios = [english: -6.7]
            lexicon.japaneseWords = japanese ? [english] : []
            var settings = Settings.listPresentation
            if alwaysEnglish { settings.wordLanguage.englishWords = [english] }
            let harness = Harness(converter: converter, lexicon: lexicon, settings: settings)
            harness.type(keys)
            return harness
        }
        for step in ["", "settle"] {
            let harness = harness(japanese: true)
            if step == "settle" { harness.settle() }
            harness.press(.enter)
            #expect(harness.committed == "日本語")
        }
        let listed = harness(japanese: true)
        listed.press(.space)
        #expect(listed.panel?.entries.first?.text == "日本語")
        #expect(listed.panel?.entries.map(\.text).contains("私の\(english)です") == true)
        let always = harness(japanese: true, alwaysEnglish: true)
        always.press(.enter)
        #expect(always.committed.contains(english))
        let common = harness(japanese: false)
        common.press(.enter)
        #expect(common.committed.contains(english))
    }

    /// 「このseoは」を打つ入力．reading は日本語として読んだ文の候補，japanese は日本語の書き方のほうが多い綴りか
    private func spellingHarness(japanese: Bool, change: (inout Settings) -> Void = { _ in }) -> Harness {
        let converter = FakeConverter(["このせおは": [("この瀬尾は", nil), ("このせおは", nil)], "この": [("この", nil)], "は": [("は", nil)], "このseoは": [("このseoは", nil)]])
        converter.scores = ["このせおは": -29, "このでーたは": -19, "せお": -16]
        let lexicon = FakeLexicon(words: ["seo"])
        lexicon.logRatios = ["seo": -2.7]
        lexicon.japaneseWords = japanese ? ["seo"] : []
        var settings = Settings.listPresentation
        change(&settings)
        return Harness(converter: converter, lexicon: lexicon, settings: settings, remembersRejections: true, calendar: FakeCalendar())
    }

    @Test("R-02: 英単語にした語を，日本語の候補に選び直して確定したら，次から日本語を先に出す．Esc で戻して確定したときも同じ", arguments: ["select", "escape"])
    func remembersJapaneseSpelling(way: String) throws {
        let harness = spellingHarness(japanese: false)
        harness.type("konoseoha")
        if way == "escape" {
            harness.settle()
            harness.press(.escape)
        } else {
            harness.press(.space)
            let index = try #require(harness.panel?.entries.firstIndex { $0.text == "この瀬尾は" })
            for _ in 0..<index { harness.press(.down) }
        }
        harness.press(.enter)
        #expect(harness.committed == "この瀬尾は")
        harness.type("konoseoha")
        harness.press(.enter)
        #expect(harness.committed == "この瀬尾はこの瀬尾は")
    }

    @Test("R-02: 英単語にした語を日本語に選び直したら，直した変換の記録は，打ったキーを日本語として読んだ読みで，次に出る表記からの直しとして残す．辞書だけの変換がもう選んだ表記を出すなら，英単語からの直しとして残す",
          arguments: [("セオ", "セオ"), ("瀬尾", "seo")])
    func recordsDeclinedEnglishInKana(japanese: String, rejected: String) throws {
        let harness = spellingHarness(japanese: false)
        harness.converter.words = ["このせおは": ["この", japanese, "は"].map { Candidate.Word(text: $0, readingCount: $0 == "は" ? 1 : 2) }]
        harness.type("konoseoha")
        harness.press(.space)
        let index = try #require(harness.panel?.entries.firstIndex { $0.text == "この瀬尾は" })
        for _ in 0..<index { harness.press(.down) }
        harness.press(.enter)
        let records = harness.corrections.ledger.records
        #expect(records.map(\.reading) == ["せお"])
        #expect(records.map(\.rejected) == [rejected])
        #expect(records.map(\.chosen) == ["瀬尾"])
    }

    @Test("R-02: 日本語にした語を英単語に選び直したら，日本語の読みの記録は残さない")
    func keepsNoKanaRecordForChosenEnglish() throws {
        let harness = spellingHarness(japanese: true)
        harness.type("konoseoha")
        harness.press(.space)
        let index = try #require(harness.panel?.entries.firstIndex { $0.text == "このseoは" })
        for _ in 0..<index { harness.press(.down) }
        harness.press(.enter)
        #expect(harness.committed == "このseoは")
        #expect(harness.corrections.ledger.records.isEmpty)
    }

    @Test("R-02: 日本語にした語を，英単語の候補に選び直して確定したら，次から英単語を先に出す")
    func remembersEnglishSpelling() throws {
        let harness = spellingHarness(japanese: true)
        harness.type("konoseoha")
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == "この瀬尾は")
        let index = try #require(harness.panel?.entries.firstIndex { $0.text == "このseoは" })
        for _ in 0..<index { harness.press(.down) }
        harness.press(.enter)
        harness.type("konoseoha")
        harness.press(.enter)
        #expect(harness.committed == "このseoはこのseoは")
    }

    @Test("R-02: 選び直さずに確定したときと，学習を止めているときは，綴りを覚えない")
    func keepsSpellingWithoutChoice() throws {
        let harness = spellingHarness(japanese: false)
        for step in ["enter", "space"] {
            harness.type("konoseoha")
            if step == "space" { harness.press(.space) }
            harness.press(.enter)
        }
        #expect(harness.committed == "このseoはこのseoは")
        let paused = spellingHarness(japanese: false) { $0.learningPaused = true }
        for _ in 0..<2 {
            paused.type("konoseoha")
            paused.settle()
            paused.press(.escape)
            paused.press(.enter)
        }
        paused.type("konoseoha")
        paused.press(.enter)
        #expect(paused.committed.hasSuffix("このseoは"))
    }

    @Test("R-02: ユーザー辞書に日本語の語として登録した読みは，同じ綴りの英単語より先に出す")
    func prefersRegisteredReading() {
        let harness = spellingHarness(japanese: false) { $0.userDictionary = [UserDictionaryEntry(reading: "せお", word: "瀬尾")] }
        harness.type("konoseoha")
        harness.press(.enter)
        #expect(harness.committed == "この瀬尾は")
    }

    @Test("R-02: 変換した文では別の語に分かれるカタカナの語(「このセアトして」→ この背後して)も，辞書に 1 語としてあれば，途中を英単語にしない", arguments: [(["セアト"], false), ([], true)])
    func keepsLoanwordMissedByConversion(listed: [String], isEnglish: Bool) {
        let converter = FakeConverter()
        converter.scores = ["このせあとして": -55, "このでーたとして": -44, "せあ": -20]
        converter.words = ["このせあとして": words(["この", "背", "後", "して"])]
        converter.listedWords = Set(listed)
        let lexicon = FakeLexicon(words: ["sea"])
        lexicon.logRatios = ["sea": -3.7]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("konoseatosite")
        harness.press(.enter)
        #expect(harness.committed == (isEnglish ? "このseaとして" : "このせあとして"))
    }

    @Test("R-02: カタカナの語を割っても，英単語を含む文のほうがはっきりもっともらしければ英単語にする(「このnativeが」)")
    func splitsLoanwordForClearEnglish() {
        let converter = FakeConverter()
        converter.scores = ["このなちゔぇが": -60, "このでーたが": -20]
        converter.words = ["このなちゔぇが": words(["この", "ナチ", "ヴェガ"])]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["native"]))
        harness.type("kononativega")
        harness.press(.enter)
        #expect(harness.committed == "このnativeが")
    }

    @Test("R-02: 同じ綴りでも，日本語の文によく出る語なら英単語にし，めったに出ない語なら日本語のままにする", arguments: [(-3.0, true), (-12.0, false)])
    func weighsWordFrequency(ratio: Double, isEnglish: Bool) {
        let converter = FakeConverter()
        converter.scores = ["ほくとらがはっくつ": -36, "ほくとでーたはっくつ": -26, "らが": -17]
        let lexicon = FakeLexicon(words: ["raga"])
        lexicon.logRatios = ["raga": ratio]
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("hokutoragahakkutu")
        harness.press(.enter)
        #expect(harness.committed == (isEnglish ? "ほくとragaはっくつ" : "ほくとらがはっくつ"))
    }

    @Test("R-02: 日本語の途中の，子音を打ったところで止まっても，打ったところまでを英単語にしない(「たしかめt」の met)")
    func keepsJapaneseBeforePendingConsonant() {
        let converter = FakeConverter()
        converter.scores = ["たしかめ": -12, "たしかでーた": -20]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["met"]))
        harness.type("tasikamet")
        harness.settle()
        #expect(!harness.marked.text.contains("met"))
        harness.press(.enter)
        #expect(!harness.committed.contains("met"))
    }

    @Test("R-02: 日本語として確からしい読みは英単語にしない(「kitto」の「kit」)", arguments: [
        ("kitto", "きっと", ["kit"], ["きっと": -8.0, "と": -9.0]),
        // 区切りに合う語(「kite」→ きて)は調べない
        ("kitewo", "きてを", ["kite"], ["きてを": -40.0, "を": -5.0]),
        // 助詞などが続かないものは調べない(打ち間違いのある日本語の一部を英単語と取り違えない)
        ("arigatoou", "ありがとおう", ["gat"], ["がとおう": -40.0, "おう": -5.0]),
    ])
    func keepsJapanese(keys: String, reading: String, english: [String], scores: [String: Double]) {
        let converter = FakeConverter([reading: [(reading, nil)]])
        converter.scores = scores
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: Set(english)))
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == reading)
    }

    @Test("R-02: 英単語の終わりが次の日本語の綴りにかかっても(「react」+「wo」)，打っているあいだに英単語にする")
    func unreadableWordBeforeParticle() {
        let converter = FakeConverter(["reactを": [("reactを", nil)]])
        converter.scores = ["をつかう": -16, "を": -5]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["react"]))
        harness.type("reactwo")
        #expect(harness.marked.text.hasPrefix("react"))
        harness.press(.enter)
        #expect(harness.committed == "reactを")
    }

    /// macOS の綴りの候補(NSSpellChecker)と同じ結果を返す辞書．macOS で確かめた値
    private func macLexicon() -> FakeLexicon {
        FakeLexicon(words: ["javascript", "script", "scrip", "python"], suggestions: [
            "jvascript": ["javascript"], "scri": ["sari", "seri", "scry", "scar", "scare", "score"],
            "script": ["scrips", "scrip", "scripts"], "scrip": ["scrim", "scrap", "strip", "scrimp", "scrips", "script"],
            "scriptde": ["scripted"], "pthon": ["python"], "pyhton": ["python"], "ctwo": ["two"], "reactwo": ["react", "reacts"],
            "tkito": ["tike", "trite", "twit"],
        ])
    }

    @Test("R-02: 英単語の頭がかなになった綴りの誤りも，英字の打ち始めから英単語全体で直す(「jvascript」→ javascript)", arguments: [
        ("jvascript", "javascript"), ("jvascriptdekaku", "javascriptでかく"), ("pthonga", "pythonが"),
        ("konojvascript", "このjavascript"), ("konojvascriptga", "このjavascriptが"), ("javascriptwo", "javascriptを"),
    ])
    func wholeWordMisspelling(keys: String, expected: String) {
        let converter = FakeConverter(["この": [("この", nil)]])
        let harness = Harness(converter: converter, lexicon: macLexicon())
        harness.type(keys)
        harness.settle()
        #expect(harness.marked.text == expected)
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    @Test("R-02: 英単語全体で直すのは英字の打ち始めからで，前の日本語や Shift で打った英字を英単語に飲み込まない", arguments: [
        ("konoAPIhabenridesu", "このAPIはべんりです"), ("konopthon", "この"), ("reactwo", "れあ"),
    ])
    func wholeWordMisspellingKeepsJapanese(keys: String, kept: String) {
        // macOS より緩く，どの部分にも 1 字違いの英単語を返す
        let tails = (1...keys.count).map { String(keys.suffix($0)) }
        let lexicon = FakeLexicon(suggestions: Dictionary(uniqueKeysWithValues: tails.map { ($0, ["b" + $0.dropFirst()]) }))
        let harness = Harness(lexicon: lexicon)
        harness.type(keys)
        #expect(harness.marked.text.hasPrefix(kept), "\(keys) → \(harness.marked.text)")
    }

    @Test("R-02: 後ろの「script」と「で」を英単語と助詞に分けられても，英字の打ち始めからの綴りの誤り(jvascript)を先に直す")
    func wholeWordMisspellingOverTailWord() {
        let converter = FakeConverter()
        converter.scores = ["jゔぁ": -30, "で": -5, "scりptで": -90, "jゔぁscりptで": -120]
        let harness = Harness(converter: converter, lexicon: macLexicon())
        harness.type("jvascriptde")
        #expect(harness.marked.text == "javascriptで")
    }

    @Test("R-06: 識別子の続き(「my_」のあと)は，英単語全体でも直さない")
    func wholeWordMisspellingSkipsIdentifier() {
        let harness = Harness(lexicon: macLexicon())
        harness.context = InputContext(precedingText: "my_")
        harness.type("jvascript")
        #expect(!harness.marked.text.contains("javascript"))
    }

    // MARK: - 分岐図

    @Test("分岐図では英単語を 1 つの文節にする", arguments: [
        ("pythongasugoi", "pythonがすごい", ["p", "y", "t", "h", "o", "n", "がすごい"], ["python"], ["pythonが", "すごい"]),
        ("konoIMEha", "このIMEは", ["この", "I", "M", "E", "は"], [], ["この", "IMEは"]),
        ("AAAmade", "AAAまで", ["A", "A", "A", "まで"], [], ["AAAまで"]),
    ])
    func latticeKeepsEnglishTogether(keys: String, reading: String, segmentation: [String], english: [String], expected: [String]) throws {
        let converter = FakeConverter([reading: [(reading, nil)]])
        converter.words[reading] = words(segmentation, particles: ["がすごい", "は", "まで"])
        // エンジンの最初の文節は英字 1 文字のことがある
        converter.clauseTable[reading] = [(String(reading.prefix(1)), 1)]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: Set(english)))
        harness.type(keys)
        harness.press(.space)
        let columns = try #require(harness.lattice?.columns)
        #expect(columns.map(\.text) == expected)
        harness.press(.enter)
        #expect(harness.committed == reading)
    }

    // MARK: - プログラミング中(R-06)

    @Test("R-06: エディタでは，日本語の文の中にない英単語の綴りを直さない")
    func noCorrectionOutsideJapaneseInEditor() {
        let lexicon = FakeLexicon(words: ["python"], suggestions: ["pthon": ["python"]])
        let editor = Harness(lexicon: lexicon)
        editor.context = InputContext(profile: .programming)
        editor.type("pthon")
        #expect(!editor.marked.text.contains("python"))

        let sentence = Harness(lexicon: lexicon)
        sentence.context = InputContext(profile: .programming)
        sentence.type("konopthon")
        #expect(sentence.marked.text.contains("python"))

        let standard = Harness(lexicon: lexicon)
        standard.type("pthon")
        #expect(standard.marked.text.contains("python"))
    }

    @Test("R-06: 識別子の続き(大文字・数字・_)を打ったら，直した英単語を打ったとおりに戻す", arguments: ["N", "2", "_"])
    func identifierKeepsTyped(next: String) {
        let lexicon = FakeLexicon(words: ["python"], suggestions: ["pthon": ["python"]])
        let harness = Harness(lexicon: lexicon)
        harness.context = InputContext(profile: .programming)
        harness.type("konopthon")
        #expect(harness.marked.text.contains("python"))
        harness.type(next)
        #expect(harness.marked.text.hasSuffix("pthon" + next))
    }

    @Test("R-06: 識別子の続き(「user_」「a.」のあと)の英字は直さない")
    func noCorrectionAfterIdentifier() {
        let lexicon = FakeLexicon(words: ["python"], suggestions: ["pthon": ["python"]])
        let harness = Harness(lexicon: lexicon)
        harness.context = InputContext(precedingText: "my_")
        harness.type("pthon")
        #expect(!harness.marked.text.contains("python"))
    }

    @Test("R-06: エディタでは打鍵が止まるまで読みのまま見せ，英数字を打っているあいだは止まっても変換しない")
    func restrainedLiveConversion() {
        let converter = FakeConverter(["きょうは": [("今日は", nil)], "きょうはID": [("今日はID", nil)]])
        let harness = Harness(converter: converter)
        harness.context = InputContext(profile: .programming)
        harness.type("kyouha")
        #expect(harness.marked.text == "きょうは")
        harness.settle()
        #expect(harness.marked.text == "今日は")
        harness.type("ID")
        harness.settle()
        #expect(harness.marked.text == "きょうはID")
        harness.press(.enter)
        #expect(harness.committed == "きょうはID")
    }

    @Test("R-06: 設定で控えめにしなければ，エディタでもふつうのライブ変換にする")
    func restraintCanBeTurnedOff() {
        var settings = DefaultSettings.settings
        settings.restrainsLiveConversionInCode = false
        let converter = FakeConverter(["きょうはID": [("今日はID", nil)]])
        let harness = Harness(converter: converter, settings: settings)
        harness.context = InputContext(profile: .terminal)
        harness.type("kyouhaID")
        harness.settle()
        #expect(harness.marked.text == "今日はID")
    }

    @Test("R-02: 英字の略語に続けて打った助詞は，英単語に飲み込んで直さない(「pcから」が「pickら」にならない)",
          arguments: ["pckara", "pcdemo", "snswo", "okdesu"])
    func lettersBeforeParticle(typed: String) {
        let lexicon = FakeLexicon(suggestions: ["pcka": ["pick"], "pcde": ["pace"], "snswo": ["senso"], "okde": ["okee"], "kde": ["kde"]])
        let harness = Harness(lexicon: lexicon)
        harness.type(typed)
        #expect(!harness.marked.segments.contains { $0.style == .correction })
    }

    // MARK: - 記号のあと

    @Test("R-02: 記号のあとに打った英単語も英単語にする(「今日は、python」「「git」」)")
    func englishWordAfterSymbol() {
        let converter = FakeConverter(["きょうは、": [("今日は、", nil)], "pythonは": [("pythonは", nil)]])
        converter.scores = ["ぎとぉつかう": -52, "をつかう": -16, "ぎとぉ": -40, "を": -8, "つかう": -9]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["python", "git", "window"]))
        harness.type("kyouha,pythonha")
        #expect(harness.marked.text.contains("pythonは"))
        harness.press(.enter)
        #expect(harness.committed == "きょうは、pythonは")
        // かなに読めてしまう英単語は，打鍵が止まったときと確定の前に見分ける
        harness.type("kyouha.gitwotukau")
        harness.settle()
        #expect(harness.marked.text == "きょうは。gitをつかう")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("きょうは。gitをつかう"))
    }

    @Test("R-02: 記号の前に打ち終えた英単語も英単語にする．子音で終わる語は記号を打ったとき，かなに読める語は止まったときか確定の前")
    func englishWordBeforeSymbol() {
        let converter = FakeConverter()
        converter.scores = ["ぎとぉつかう": -52, "をつかう": -16, "でも": -8]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["git", "window", "demo"]))
        harness.type("window,")
        #expect(harness.marked.text == "window、")
        harness.type("gitwotukau.demo")
        #expect(harness.marked.text == "window、ぎとぉつかう。でも")
        harness.settle()
        #expect(harness.marked.text == "window、gitをつかう。でも")
        harness.press(.enter)
        #expect(harness.committed == "window、gitをつかう。でも")
        // 止まらずに打って確定しても同じ
        harness.type("gitwotukau.demo")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("gitをつかう。でも"))
    }

    @Test("R-02: 記号の混ざる読みでも，Esc で英単語にした語だけを打ったままの読みに戻す")
    func escapeRestoresTypedReadingWithSymbols() {
        let harness = Harness(lexicon: FakeLexicon(words: ["python"]))
        harness.type("python,pythonha")
        #expect(harness.marked.text == "python、pythonは")
        harness.press(.escape)
        #expect(harness.marked.text == "pyてょん、pyてょんは")
        harness.press(.enter)
        #expect(harness.committed == "pyてょん、pyてょんは")
    }

    @Test("R-02: 止まったときに英単語にした語は，続きを打って記号まで打ったら見分け直す(「metyaku」+「tya,」→ めちゃくちゃ、)")
    func tentativeWordIsReconsideredAtSymbol() {
        let converter = FakeConverter()
        converter.scores = ["めちゃく": -40, "やく": -9, "めちゃくちゃ": -10, "やくちゃ": -40]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["met"]))
        harness.type("metyaku")
        harness.settle()
        #expect(harness.marked.text == "metやく")
        harness.type("tya,")
        #expect(harness.marked.text == "めちゃくちゃ、")
    }

    @Test("R-06: エディタでは，記号のあとの英単語も，日本語の文の中にあるときだけ直す")
    func englishWordAfterSymbolInEditor() {
        let harness = Harness(lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]))
        harness.context = InputContext(profile: .programming)
        harness.type("kyouha,pthon")
        #expect(harness.marked.text.contains("python"))
        harness.press(.escape)
        harness.press(.escape)
        harness.type("A(pthon")
        #expect(!harness.marked.text.contains("python"))
    }

    // MARK: - 英字の名前の中の記号

    @Test("R-02: 英字にはさまれた「/」は「/」にする．日本語にはさまれたものと，片側だけが英字のものは中黒のまま")
    func slashBetweenEnglish() {
        let converter = FakeConverter()
        converter.scores = ["うぃんど": -40]
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["python", "rust", "window"]))
        harness.type("A/B")
        #expect(harness.marked.text == "A/B")
        harness.press(.enter)
        harness.type("python/rust")
        harness.press(.enter)
        #expect(harness.committed == "A/Bpython/rust")
        harness.type("yama/kawa")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("やま・かわ"))
        harness.type("PC/sumaho")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("PC・すまほ"))
        // 英字と「/」で並べた短い英単語は，かなに読めても英単語にする
        let short = Harness(converter: converter, lexicon: FakeLexicon(words: ["off", "or", "and", "bin", "usr", "php"]))
        short.type("and/or")
        short.press(.enter)
        #expect(short.committed == "and/or")
        short.type("/usr/bin/php")
        short.press(.enter)
        #expect(short.committed == "and/or/usr/bin/php")
        // 辞書に無い「usr」も，ローマ字として読めず，隣が英単語なら，打ったままにする
        let path = Harness(converter: converter, lexicon: FakeLexicon(words: ["bin", "php", "local"]))
        path.type("/usr/local/bin")
        path.press(.enter)
        #expect(path.committed == "/usr/local/bin")
        // 書き方の決まった語(PHP)も，パスの中では打ったとおりにする．打鍵が止まって先頭の「/」を替えたあとも同じ
        let spelled = FakeLexicon(words: ["bin", "php"])
        spelled.spellings = ["php": "PHP"]
        let settled = Harness(converter: converter, lexicon: spelled)
        settled.type("/usr/bin/php")
        settled.settle()
        settled.press(.enter)
        #expect(settled.committed == "/usr/bin/php")
        // 打ったままに戻すと中黒に戻る
        harness.type("python/rust")
        harness.settle()
        #expect(harness.marked.text == "python/rust")
        harness.press(.escape)
        #expect(harness.marked.text.contains("・"))
    }

    @Test("R-02: ファイル名とドメインの「.」は句点にせず，前後の語を打ったままの英字にする")
    func fileNames() {
        let converter = FakeConverter()
        converter.scores = ["じそん": -40, "を": -8]
        converter.words = ["せってい": [.init(text: "設定", readingCount: 4, startsWithNoun: true)],
                           "とせってい": [.init(text: "と", readingCount: 1, startsWithParticle: true, endsWithParticle: true, isFunctionWord: true),
                                     .init(text: "設定", readingCount: 4, startsWithNoun: true)],
                           "ぎじろく": [.init(text: "議事録", readingCount: 4, startsWithNoun: true)]]
        func commit(_ keys: String) -> String {
            let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["index"]))
            harness.type(keys)
            harness.press(.enter)
            return harness.committed
        }
        #expect(commit("settei.jsonwo") == "settei.jsonを")
        #expect(commit("README.md") == "README.md")
        #expect(commit("READMEtosettei.json") == "READMEとsettei.json")
        #expect(commit("index.html") == "index.html")
        #expect(commit(".gitignore") == ".gitignore")
        #expect(commit("gijiroku.pdf") == "ぎじろく.pdf")
    }

    @Test("R-02: 文の終わりの「.」は，拡張子と同じ綴りが続いても句点のまま")
    func periodBeforeSentence() {
        let converter = FakeConverter()
        converter.scores = ["ごはん": -9, "はん": -9, "こむぎこ": -9]
        converter.words = ["おわりです": [.init(text: "終わり", readingCount: 3, startsWithNoun: true), .init(text: "です", readingCount: 2, isFunctionWord: true)]]
        func commit(_ keys: String) -> String {
            let harness = Harness(converter: converter)
            harness.type(keys)
            harness.press(.enter)
            return harness.committed
        }
        #expect(commit("owaridesu.gohann") == "おわりです。ごはん")
        #expect(commit("owaridesu.comugiko") == "おわりです。こむぎこ")
        #expect(commit("owaridesu.jsonwo").hasPrefix("おわりです。"))
    }

    @Test("R-02: 記号のあとの，日本語にも英語にも読める語にも，英単語のままの候補を並べる(「今日は、timeで」)")
    func englishAlternativeAfterSymbol() {
        let converter = FakeConverter(["きょうは、": [("今日は、", nil)], "きょうは、ちめで": [("今日は、地目で", nil)], "で": [("で", nil)]])
        converter.scores = ["ちめで": -16, "で": -10]
        let lexicon = FakeLexicon(words: ["time"])
        let harness = Harness(converter: converter, lexicon: lexicon, settings: .listPresentation)
        harness.type("kyouha,timede")
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == "今日は、地目で")
        #expect(harness.panel?.entries.map(\.text).contains("今日は、timeで") == true)
    }
}
