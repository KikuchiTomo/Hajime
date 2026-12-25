import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// キーの列を流し込み，画面への操作を確かめる．要件(R-xx)の受け入れ条件はここで確かめる
extension Settings {
    /// 候補を一覧で出す設定．一覧の動きを確かめるテストで使う
    static var listPresentation: Settings {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        return settings
    }
}

@MainActor
final class Harness {
    let converter: FakeConverter
    let lexicon: FakeLexicon
    let settings: FakeSettings
    /// 直した変換の記録(R-33)．calendar を渡したときだけ書かれる
    let corrections: FakeCorrectionLedgerStore
    let session: InputSession
    var context = InputContext()
    private(set) var committed = ""
    private(set) var marked = MarkedText.empty
    private(set) var panel: CandidatePanel?
    private(set) var lattice: LatticePanel?
    private(set) var note: String?
    /// 出しているパレット．閉じていれば nil
    private(set) var palette: PalettePanel?
    /// 予測のウィンドウに出している予測．候補のウィンドウを消しても消えず，showPrediction(nil) で消える
    private(set) var prediction: Prediction?
    /// 読みのウィンドウに出している読み(R-31)．showReading(nil) で消える
    private(set) var reading: String?
    private(set) var lastResult = KeyResult.passThrough
    /// キーのあとで，あとから求めて足す処理(InputSession.followUps)を動かすか．アプリは次のキーが来るまで動かす．
    /// false にすると，キーに反応してすぐ出した画面を確かめられる
    var runsFollowUps = true
    /// 動かすよう頼まれたコマンド(R-22)
    private(set) var ranCommands: [LauncherCommand] = []
    /// 頼まれた単語の登録(語と読み)と，入力メニューを出した回数
    private(set) var registrations: [(word: String?, reading: String?)] = []
    private(set) var openedMenus = 0

    /// learnsContext なら，直した変換の記録を変換に使う(SupplementedConverter に記録を渡す)．
    /// wrap は変換器を包むもの(SupplementedConverter を通して確かめるとき)．wrapLexicon は英単語の辞書を包むもの(EnglishTermLexicon)
    init(converter: FakeConverter = FakeConverter(), lexicon: FakeLexicon = FakeLexicon(), settings: Settings = DefaultSettings.settings,
         associations: (any AssociationLookup)? = nil, keyNames: KeyNameStyle = .mac, branchStations: Bool = false,
         groupsBranchSegments: Bool? = nil,
         remembersRejections: Bool = false, hidesPredictions: Bool = true,
         wrap: ((FakeConverter, FakeSettings) -> any KanaKanjiConverting)? = nil,
         wrapLexicon: ((FakeLexicon, FakeSettings) -> any EnglishLexicon)? = nil, usageDictionary: UsageDictionary? = nil,
         palette: ((FakeSettings) -> PaletteServices)? = nil, calendar: (any CalendarReading)? = nil,
         scorer: (any CandidateScoring)? = nil, fusing: (any CandidateFusing)? = nil, usage: (any UsageRecording)? = nil, learnsContext: Bool = false,
         takesToolKeysInDirectMode: Bool = DefaultSettings.takesToolKeysInDirectMode,
         now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.converter = converter
        self.lexicon = lexicon
        let store = FakeSettings(settings)
        self.settings = store
        let corrections = FakeCorrectionLedgerStore(settings: store)
        self.corrections = corrections
        let learning: (any KanaKanjiConverting)? = learnsContext ? SupplementedConverter(converter, settings: store, calendar: FakeCalendar(), corrections: corrections) : nil
        self.session = InputSession(converter: learning ?? wrap?(converter, store) ?? converter, lexicon: wrapLexicon?(lexicon, store) ?? lexicon, settings: store, usage: usage,
                                    associations: associations, keyNames: keyNames, branchStations: branchStations,
                                    // 指定しなければ，先の枝の丸と同じ(macOS はどちらも true)
                                    groupsBranchSegments: groupsBranchSegments ?? branchStations,
                                    rejections: remembersRejections ? SettingsCorrectionRejections(settings: store) : nil,
                                    predictionHiding: hidesPredictions ? SettingsPredictionHiding(settings: store) : nil,
                                    usageDictionary: usageDictionary.map(FakeUsageDictionaryProvider.init), palette: palette?(store),
                                    calendar: calendar, scorer: scorer, fusing: fusing, corrections: corrections,
                                    takesToolKeysInDirectMode: takesToolKeysInDirectMode, now: now)
    }

    func type(_ text: String) {
        for character in text { press(.character(character)) }
    }

    /// 打っているあいだの変換を裏で求める作りにする(アプリと同じ)．求めた変換は deliverConversions を呼ぶまで届かない
    func deferConversions() {
        converter.supportsDeferring = true
        session.setConversionArrivalHandler { [weak self] in
            guard let self else { return }
            self.apply(self.session.conversionDidArrive(context: self.context))
        }
    }

    /// 表示を出し直すよう頼まれたら出し直す作りにする(アプリと同じ)．変換は待って求める
    func rerenderOnArrival() {
        session.setConversionArrivalHandler { [weak self] in
            guard let self else { return }
            self.apply(self.session.conversionDidArrive(context: self.context))
        }
    }

    /// 裏で求めていた変換を届ける
    func deliverConversions() {
        converter.deliverDeferred()
    }

    /// 打鍵が止まり，さらに長く止まったときの処理(ライブ変換の表示と打ち間違いの見直し)
    func settle() {
        for action in session.settle(context: context) + session.review(context: context) {
            switch action {
            case .setMarkedText(let text): marked = text
            case .showNote(let shown): note = shown.text
            case .showPrediction(let shown): prediction = shown
            case .showReading(let shown): reading = shown
            case .hideCandidates: note = nil
            default: break
            }
        }
    }

    /// 打鍵が止まったあとの合間の手順(合議と分岐図の先読み)を，アプリと同じく 1 つずつ動かす
    func warm() {
        for step in session.latticeWarmingSteps { step() }
    }

    /// 打鍵が止まったあとの読み直しを，アプリと同じく 1 歩ずつ最後まで進める．出し直した回数を返す
    @discardableResult
    func reread() -> Int {
        var shown = 0
        while session.awaitsRereading {
            if case .finished(let actions) = session.advanceRereading(context: context) {
                if !actions.isEmpty { shown += 1 }
                apply(actions)
            }
        }
        return shown
    }

    /// 打鍵が止まってから読み直しまで(合議と先読みも)済ませる
    func pause() {
        settle()
        warm()
        reread()
    }

    func press(_ key: KeyEvent.Key, _ modifiers: KeyEvent.Modifiers = [], keyLabel: String? = nil, isKeypad: Bool = false) {
        lastResult = session.handle(KeyEvent(key, modifiers: modifiers, keyLabel: keyLabel, isKeypad: isKeypad), context: context)
        apply(lastResult.actions)
        if runsFollowUps { followUp() }
    }

    /// 注目している文節の下の枝の候補．分岐図なら枝，文節ごとの一覧なら一覧の候補(今のページ)
    var focusedAlternatives: [String]? {
        if let column = lattice?.columns.first(where: \.isFocused) { return [column.text] + column.alternatives.filter { $0 != column.text } }
        return panel?.entries.map(\.text)
    }

    /// 候補のウィンドウをマウスで押す
    func click(_ target: PointerTarget) {
        apply(session.choose(target, context: context))
        if runsFollowUps { followUp() }
    }

    /// パレットのウィンドウをマウスで押す
    func click(_ target: PaletteTarget) {
        apply(session.palette(target, context: context))
    }

    /// あとから求めて足す処理を，アプリと同じく 1 つずつ動かして出す
    func followUp() {
        for step in session.followUps(context: context) { apply(step()) }
    }

    private func apply(_ actions: [ClientAction]) {
        for action in actions {
            switch action {
            case .commit(let text): committed += text
            case .setMarkedText(let text): marked = text
            case .showCandidates(let value): panel = value
            case .showLattice(let value): lattice = value
            case .showNote(let shown): note = shown.text
            case .showPrediction(let shown): prediction = shown
            case .showReading(let shown): reading = shown
            case .hideCandidates:
                panel = nil
                lattice = nil
                note = nil
            case .runCommand(let command): ranCommands.append(command)
            case .showPalette(let value): palette = value
            case .hidePalette: palette = nil
            case .replacePrecedingText(let length):
                // アプリと同じく，入力位置の前の確定した文字を消す(このあとの組み立て中の文字で置き換える)
                committed = String(decoding: Array(committed.utf16.dropLast(length)), as: UTF16.self)
            case .openWordRegistration(let word, let reading): registrations.append((word, reading))
            case .openMenu: openedMenus += 1
            case .showModeIndicator, .selectMode, .selectInputStyle, .openSettings, .openUserDictionary, .toggleLiveConversion, .showHandwriting,
                 .awaitCorrections, .requestReconversion: break
            }
        }
    }
}

@Suite("入力の流れ")
@MainActor
struct InputSessionScenarioTests {
    @Test("打っている途中の ⌥Space で区切りを入れると，その位置で文節を分ける")
    func insertBoundaryWhileTyping() {
        let converter = FakeConverter(["きょうは": [("京は", nil)], "きょう": [("今日", nil)], "は": [("は", nil)]])
        let harness = Harness(converter: converter)
        harness.type("kyou")
        harness.press(.space, .option)
        harness.type("ha")
        harness.settle()
        #expect(harness.marked.segments.map(\.text).prefix(2) == ["今日", "は"])
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["今日", "は"])
        harness.press(.enter)
        #expect(harness.committed == "今日は")
    }

    @Test("入力中の候補のウィンドウを出す設定でも，Space で出した分岐図と文節ごとの一覧には続く語句の予測を入れない(変換の候補だけ)",
          arguments: [CandidatePresentation.automatic, .segmentList])
    func noPredictionsInLattice(presentation: CandidatePresentation) {
        let converter = FakeConverter(["きょうあめ": [("今日雨", nil)], "きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil), ("飴", nil), ("アメ", nil), ("天", nil)]])
        converter.predictionTexts["きょう"] = ["今日は"]
        converter.predictionTexts["あめ"] = ["雨具", "アメ", "飴玉", "雨"]
        var settings = DefaultSettings.settings
        settings.candidatePresentation = presentation
        settings.suggestionDisplay = .always
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyou")
        harness.press(.space, .option)
        harness.type("ame")
        harness.press(.space)
        #expect(harness.focusedAlternatives == ["今日", "京"])
        harness.press(.right)
        #expect(harness.focusedAlternatives == ["雨", "飴", "天"])
    }

    @Test("見えている文の語の並びが語の途中で切れているとき(Zenzai が書き換えた文の「天｜気ですね」)は，その区切りを使わない")
    func ignoresClauseInsideWord() {
        let converter = FakeConverter(["てんきですね": [("天気ですね", nil)], "てん": [("天", nil)], "きですね": [("気ですね", nil)]])
        // Zenzai が書き換えた文の語の並びは「天｜気｜です｜ね」．Zenzai を使わない変換の語の並びは「天気｜です｜ね」
        converter.candidateWords["天気ですね"] = [
            Candidate.Word(text: "天", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "気", readingCount: 1, startsWithNoun: true),
            Candidate.Word(text: "です", readingCount: 2), Candidate.Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        converter.words["てんきですね"] = [
            Candidate.Word(text: "天気", readingCount: 3, startsWithNoun: true), Candidate.Word(text: "です", readingCount: 2),
            Candidate.Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("tenkidesune")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["天気ですね"])
    }

    @Test("1 字の漢字どうしの区切りでも，Zenzai を使わない変換の語の切れ目と同じ位置なら，見えている文の区切りを使う(家｜出るから)")
    func keepsClauseAtPlainWordBoundary() {
        let converter = FakeConverter([
            "にはいえでるから": [("には家出るから", nil)], "には": [("には", nil)], "いえで": [("家出", nil)], "るから": [("るから", nil)],
            "いえ": [("家", nil)], "でるから": [("出るから", nil)],
        ])
        // Zenzai が書き換えた文の語の並びは「に｜は家｜出るから」(辞書の句の語)．Zenzai を使わない変換は何も変換せず，
        // 「に｜はいえ｜でるから」で「でるから」は助詞の「で」で始まる．その長さで分けると「には｜家出｜るから」になっていた
        converter.candidateWords["には家出るから"] = [
            Candidate.Word(text: "に", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "は家", readingCount: 3, startsWithParticle: true), Candidate.Word(text: "出るから", readingCount: 4, startsWithPredicate: true),
        ]
        converter.words["にはいえでるから"] = [
            Candidate.Word(text: "に", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "はいえ", readingCount: 3, startsWithParticle: true),
            Candidate.Word(text: "でるから", readingCount: 4, startsWithParticle: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("nihaiederukara")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["には", "家", "出るから"])
    }

    /// 「あすはやくおきる」を「明日早く起きる」にし，Zenzai を使わない変換の語の並びを「明日は｜約｜起きる」にした変換器．
    /// Zenzai を使わない変換の文節(あすは・やく)の候補に，見えている文の字「明日早く」は無い
    private func earlyRiserConverter() -> FakeConverter {
        let converter = FakeConverter([
            "あすはやくおきる": [("明日早く起きる", nil)], "あすは": [("明日は", nil)], "やく": [("約", nil)], "おきる": [("起きる", nil)],
        ])
        converter.words["あすはやくおきる"] = [
            Candidate.Word(text: "明日は", readingCount: 3, startsWithNoun: true), Candidate.Word(text: "約", readingCount: 2, startsWithNoun: true),
            Candidate.Word(text: "起きる", readingCount: 3, startsWithPredicate: true),
        ]
        return converter
    }

    @Test("R-01: 見えている文の語の切れ目が Zenzai を使わない変換と違っても(言語モデルで並べ直した「明日｜早く」と「明日は｜約」)，Space で見えている字を変えず，文節もまとめない")
    func latticeKeepsShownSentence() {
        let converter = earlyRiserConverter()
        // 1 字の漢字どうしの区切り「明日｜早く」は Zenzai を使わない変換の語の切れ目に無いので，語の途中とみて，Zenzai を使わない変換の区切りを試す．
        // その区切りにも字が合わないので，文節ごとの第 1 候補「明日は｜約」になっていた．見えている文の語の並びの区切りで分ける
        converter.candidateWords["明日早く起きる"] = [
            Candidate.Word(text: "明日", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "早く", readingCount: 3, startsWithPredicate: true),
            Candidate.Word(text: "起きる", readingCount: 3, startsWithPredicate: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("asuhayakuokiru")
        #expect(harness.marked.text == "明日早く起きる")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["明日", "早く", "起きる"])
        #expect(harness.marked.text == "明日早く起きる")
        harness.press(.enter)
        #expect(harness.committed == "明日早く起きる")
    }

    @Test("R-01: 見えている文の語の並びで分けるとき，辞書に 1 語としてある並びの途中(公会｜堂で)では分けない")
    func latticeKeepsDictionaryWord() {
        // Zenzai を使わない変換の語の並びは「航｜海道｜で｜歌う」で，見えている文の字が合わない．
        // 見えている文の語の並びは「公会｜堂｜で｜歌う」．「公会堂」は辞書に 1 語としてある
        let converter = FakeConverter([
            "こうかいどうでうたう": [("公会堂で歌う", nil)], "こう": [("航", nil)], "かいどうで": [("海道で", nil)], "うたう": [("歌う", nil)],
            "こうかいどう": [("公会堂", nil)],
        ])
        let particle = Candidate.Word(text: "で", readingCount: 1, startsWithParticle: true, endsWithParticle: true)
        let sing = Candidate.Word(text: "歌う", readingCount: 3, startsWithPredicate: true)
        converter.candidateWords["公会堂で歌う"] = [
            Candidate.Word(text: "公会", readingCount: 4, startsWithNoun: true), Candidate.Word(text: "堂", readingCount: 2, startsWithNoun: true), particle, sing,
        ]
        converter.candidateWords["公会堂"] = [Candidate.Word(text: "公会堂", readingCount: 6, startsWithNoun: true)]
        converter.words["こうかいどうでうたう"] = [
            Candidate.Word(text: "航", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "海道", readingCount: 4, startsWithNoun: true), particle, sing,
        ]
        let harness = Harness(converter: converter)
        harness.type("koukaidoudeutau")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["公会堂で", "歌う"])
        #expect(harness.marked.text == "公会堂で歌う")
    }

    @Test("R-01: 見えている文が語の並びを持たず，Zenzai を使わない変換の区切りに字が合わない文節が続くときは，続く所だけを 1 つの文節にまとめて，見えている字を変えない")
    func latticeKeepsShownSentenceWithoutWords() {
        let harness = Harness(converter: earlyRiserConverter())
        harness.type("asuhayakuokiru")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["明日早く", "起きる"])
        harness.press(.enter)
        #expect(harness.committed == "明日早く起きる")
    }

    @Test("R-01: 見えている文の字が合わない文節が離れて 2 つあっても，文節の数は変えず，合わない文節には見えている文のその範囲の字を入れる")
    func latticeKeepsClauseCount() {
        // Zenzai を使わない変換の語の並びは「夜は｜箸が｜遠くに｜蜘蛛が｜見える」．「はしが」「くもが」の候補に，見えている文の字「橋が」「雲が」は無い．
        // 合わない文節から後ろを文節ごとの第 1 候補にすると「箸が」「蜘蛛が」に変わり，あいだを 1 つにまとめると文節ごとに選び直せない
        let converter = FakeConverter([
            "よるははしがとおくにくもがみえる": [("夜は橋が遠くに雲が見える", nil)], "よるは": [("夜は", nil)], "はしが": [("箸が", nil)],
            "とおくに": [("遠くに", nil)], "くもが": [("蜘蛛が", nil)], "みえる": [("見える", nil)],
        ])
        let particle = { (text: String) in Candidate.Word(text: text, readingCount: 1, startsWithParticle: true, endsWithParticle: true) }
        converter.words["よるははしがとおくにくもがみえる"] = [
            Candidate.Word(text: "夜", readingCount: 2, startsWithNoun: true), particle("は"),
            Candidate.Word(text: "箸", readingCount: 2, startsWithNoun: true), particle("が"),
            Candidate.Word(text: "遠くに", readingCount: 4, startsWithPredicate: true),
            Candidate.Word(text: "蜘蛛", readingCount: 2, startsWithNoun: true), particle("が"),
            Candidate.Word(text: "見える", readingCount: 3, startsWithPredicate: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("yoruhahashigatookunikumogamieru")
        #expect(harness.marked.text == "夜は橋が遠くに雲が見える")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["夜は", "橋が", "遠くに", "雲が", "見える"])
        #expect(harness.marked.text == "夜は橋が遠くに雲が見える")
        // 文節ごとに選び直せる(「はしが」の候補に「箸が」が残る)
        harness.press(.right)
        #expect(harness.focusedAlternatives?.contains("箸が") == true)
        #expect(harness.marked.text == "夜は橋が遠くに雲が見える")
    }

    @Test("R-01: 見えている文の字が合わない文節が 1 つだけなら，その文節に前後の文節のあいだの字を入れる(会社｜員が)")
    func latticeFillsUnmatchedClause() {
        // Zenzai を使わない変換の語の並びは「会社｜因果｜増える」．「会社」は見えている文の頭に合うが，続く「員が」は「いんが」の候補に無い．
        // 文節ごとの第 1 候補「因果」に変えず，文節の数も変えない
        let converter = FakeConverter([
            "かいしゃいんがふえる": [("会社員が増える", nil)], "かいしゃ": [("会社", nil)], "いんが": [("因果", nil)], "ふえる": [("増える", nil)],
        ])
        converter.words["かいしゃいんがふえる"] = [
            Candidate.Word(text: "会社", readingCount: 4, startsWithNoun: true), Candidate.Word(text: "因果", readingCount: 3, startsWithNoun: true),
            Candidate.Word(text: "増える", readingCount: 3, startsWithPredicate: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("kaishaingafueru")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["会社", "員が", "増える"])
        harness.press(.right)
        #expect(harness.focusedAlternatives?.contains("因果") == true)
    }

    @Test("R-01: 名詞のあとの漢字 1 字の名詞は複合名詞の内側とみて文節を切らない(会社｜因｜が)．見えている字は変えない")
    func latticeJoinsCompoundNoun() {
        let converter = FakeConverter([
            "かいしゃいんがふえる": [("会社員が増える", nil)], "かいしゃいんが": [("会社員が", nil)], "ふえる": [("増える", nil)],
        ])
        converter.words["かいしゃいんがふえる"] = [
            Candidate.Word(text: "会社", readingCount: 4, startsWithNoun: true), Candidate.Word(text: "因", readingCount: 2, startsWithNoun: true),
            Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "増える", readingCount: 3, startsWithPredicate: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("kaishaingafueru")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["会社員が", "増える"])
        #expect(harness.marked.text == "会社員が増える")
    }

    @Test("R-01: 別の読みの候補を入れるために文節をまとめても(「nn」を な行に読み替えた「こんにちは」)，Space で見えている字を変えない")
    func latticeKeepsShownSentenceWhenMergingSegments() {
        // 「こんいちは」だけを変換すると「紺位置は」，文の中では「今イチは」
        let converter = FakeConverter([
            "こんいちはげんき": [("今イチは元気", nil)], "こんにちはげんき": [("こんにちは元気", nil)],
            "こんいちは": [("紺位置は", nil)], "こんにちは": [("こんにちは", nil)],
        ])
        converter.scores = ["こんいちはげんき": -40, "こんにちはげんき": -20]
        let particle = Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true)
        let fine = Candidate.Word(text: "元気", readingCount: 3, startsWithNoun: true)
        converter.candidateWords["今イチは元気"] = [
            Candidate.Word(text: "今", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "イチ", readingCount: 2, startsWithNoun: true), particle, fine,
        ]
        converter.words["こんにちはげんき"] = [Candidate.Word(text: "こんにちは", readingCount: 5), fine]
        let harness = Harness(converter: converter)
        harness.type("konnichihagenki")
        harness.settle()
        #expect(harness.marked.text == "今イチは元気")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["今イチは", "元気"])
        #expect(harness.lattice?.columns.first?.alternatives.contains("こんにちは") == true)
        #expect(harness.marked.text == "今イチは元気")
    }

    @Test("区切りを入れたあと Backspace でその位置より前に戻ると，区切りも消える")
    func boundaryRemovedByBackspace() {
        let converter = FakeConverter(["きょうは": [("京は", nil)], "きょう": [("今日", nil)], "きょ": [("巨", nil)]])
        let harness = Harness(converter: converter)
        harness.type("kyou")
        harness.press(.space, .option)
        harness.press(.backspace)
        harness.type("uha")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["京は"])
    }

    /// 「もんだいがある」を 1 つの文節にし，語の並びを「問題｜が｜ある」にした変換器
    private func problemConverter() -> FakeConverter {
        let converter = FakeConverter(["もんだいがある": [("問題がある", nil), ("問題が或る", nil)], "もんだい": [("問題", nil)],
                                       "がある": [("がある", nil), ("が或る", nil)], "もんだいが": [("問題が", nil)], "ある": [("ある", nil), ("或る", nil)]])
        converter.words["もんだいがある"] = [
            Candidate.Word(text: "問題", readingCount: 4), Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "ある", readingCount: 2),
        ]
        // 区切れる位置を決めるのに，前後の読みを別々に変換した語の並びも使う
        let particle = Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true)
        let exist = Candidate.Word(text: "ある", readingCount: 2, startsWithPredicate: true)
        converter.words["がある"] = [particle, exist]
        converter.words["ある"] = [exist]
        converter.words["もんだいが"] = [Candidate.Word(text: "問題", readingCount: 4), particle]
        converter.words["もんだい"] = [Candidate.Word(text: "問題", readingCount: 4)]
        return converter
    }

    @Test("分岐図の ⇧↓ で注目している文節を語の切れ目で分けて見せ，数字で選んだ切れ目で区切る")
    func splitInLattice() {
        let harness = Harness(converter: problemConverter())
        harness.type("mondaigaaru")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["問題がある"])
        harness.press(.down, .shift)
        let column = harness.lattice?.columns.first
        // 1 文字ごとではなく，語の切れ目(問題｜が｜ある)の 2 か所だけ
        #expect(column?.split == LatticePanel.Column.Split(pieces: ["問題", "が", "ある"]))
        // 番号キーは区切る位置を選ぶので，番号の付いた候補と字種の枝は出さない．足元の知らせにも出さない
        #expect(column?.alternatives.isEmpty == true)
        #expect(column?.variants.isEmpty == true)
        #expect(harness.lattice?.note == nil)
        harness.press(.character("1"))
        #expect(harness.lattice?.columns.map(\.text) == ["問題", "がある"])
        #expect(harness.lattice?.columns.allSatisfy { $0.split == nil } == true)
    }

    @Test("区切る状態は Esc でやめ，候補の枝に戻る")
    func cancelSplitInLattice() {
        let harness = Harness(converter: problemConverter())
        harness.type("mondaigaaru")
        harness.press(.space)
        harness.press(.down, .shift)
        #expect(harness.lattice?.columns.first?.split != nil)
        harness.press(.escape)
        #expect(harness.lattice?.columns.first?.split == nil)
        #expect(harness.lattice?.columns.first?.alternatives.isEmpty == false)
        #expect(harness.lattice?.columns.map(\.text) == ["問題がある"])
    }

    @Test("切れ目の無い文節では区切る状態に入らない(1 文字ずつは ⇧←→)")
    func splitNeedsWordBoundary() {
        let converter = FakeConverter(["きょう": [("今日", nil)]])
        converter.words["きょう"] = [Candidate.Word(text: "今日", readingCount: 3)]
        let harness = Harness(converter: converter)
        harness.type("kyou")
        harness.press(.space)
        harness.press(.down, .shift)
        #expect(harness.lattice?.columns.first?.split == nil)
    }

    @Test("⇧⌃→ で文節の終わりを次の語の切れ目まで延ばし，⇧⌃← で前の語の切れ目まで縮める")
    func resizeToWord() {
        let converter = FakeConverter(["きょうはいい": [("今日はいい", nil)], "きょうは": [("今日は", nil)], "きょう": [("今日", nil)],
                                       "いい": [("良い", nil)], "は": [("は", nil)], "はいい": [("はいい", nil)]])
        converter.words["きょうはいい"] = [
            Candidate.Word(text: "今日", readingCount: 3), Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "いい", readingCount: 2),
        ]
        var settings = DefaultSettings.settings
        settings.initialFocus = .start
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyouhaii")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["今日はいい"])
        // 語の切れ目(きょう|は|いい)ごとに縮め，延ばす
        harness.press(.left, [.shift, .control])
        #expect(harness.lattice?.columns.first?.text == "今日は")
        harness.press(.left, [.shift, .control])
        #expect(harness.lattice?.columns.first?.text == "今日")
        harness.press(.right, [.shift, .control])
        harness.press(.right, [.shift, .control])
        #expect(harness.lattice?.columns.first?.text == "今日はいい")
    }

    @Test("区切るときは選んでいる候補の字で切れ目を見せる")
    func splitPiecesUseSelectedCandidate() {
        let harness = Harness(converter: problemConverter())
        harness.type("mondaigaaru")
        harness.press(.space)
        // 2 番目の候補(問題が或る)を選んでいれば，その字で見せる
        for _ in 0..<3 where harness.lattice?.columns.first?.text != "問題が或る" {
            harness.press(.down)
        }
        #expect(harness.lattice?.columns.first?.text == "問題が或る")
        harness.press(.down, .shift)
        #expect(harness.lattice?.columns.first?.split == LatticePanel.Column.Split(pieces: ["問題", "が", "或る"]))
    }

    @Test("ライブ変換がオフのときは，打っているあいだに変換の候補のウィンドウと，続く語句の予測のウィンドウを別に出す．↓ で変換の候補を選び，Tab で予測を確定する")
    func suggestionWindow() {
        let converter = FakeConverter(["きょう": [("今日", nil), ("京", nil)]])
        converter.predictionTexts["きょう"] = ["今日は", "教室"]
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyou")
        // 予測は変換の候補のウィンドウに混ぜない
        #expect(harness.panel?.entries.map(\.text) == ["今日", "京"])
        #expect(harness.panel?.selectedEntry == nil)
        #expect(harness.marked.text == "きょう")
        // 見えている字はかなでも，変換の候補(今日)と頭が重なる部分を打った部分にする
        #expect(harness.prediction == Prediction(typed: "今日", completion: "は", key: "Tab"))
        // 予測のウィンドウを出しているあいだは Tab が予測の確定になるので，変換の候補のウィンドウには ↓ だけを案内する
        #expect(harness.panel?.note?.key == "↓")
        harness.press(.down)
        harness.press(.down)
        // 変換の候補を選び始めたら予測のウィンドウは消す
        #expect(harness.prediction == nil)
        harness.press(.enter)
        #expect(harness.committed == "京")
        let predicted = Harness(converter: converter, settings: settings)
        predicted.type("kyou")
        predicted.press(.tab)
        #expect(predicted.committed == "今日は")
        #expect(predicted.prediction == nil)
        #expect(predicted.panel == nil)
    }

    @Test("ライブ変換しない文字数(既定 2)以下の読みは，打鍵が止まってもかなのまま見せ，Enter でかなのまま確定する")
    func liveConversionSkipLength() {
        let converter = FakeConverter(["はし": [("箸", nil)], "はしる": [("走る", nil)]])
        let harness = Harness(converter: converter)
        harness.type("hasi")
        harness.settle()
        #expect(harness.marked.text == "はし")
        harness.type("ru")
        harness.settle()
        #expect(harness.marked.text == "走る")
        harness.press(.enter)
        #expect(harness.committed == "走る")
        harness.type("hasi")
        harness.settle()
        harness.press(.enter)
        #expect(harness.committed == "走るはし")
    }

    @Test("かなのまま見せている読みの末尾の打ちかけの n は，Enter で見えているとおり n のまま確定する．nn と打てば ん")
    func commitsPendingNasalAsShown() {
        let harness = Harness()
        harness.type("n")
        #expect(harness.marked.text == "n")
        harness.press(.enter)
        #expect(harness.committed == "n")
        harness.type("kan")
        #expect(harness.marked.text == "かn")
        harness.press(.enter)
        #expect(harness.committed == "nかn")
        harness.type("kann")
        #expect(harness.marked.text == "かん")
        harness.press(.enter)
        #expect(harness.committed == "nかnかん")
    }

    @Test("ライブ変換するかを決める読みの長さに，末尾の打ちかけの n も数える．nihon は 3 文字なので，止まらずに Enter を押しても変換して確定する")
    func pendingNasalCountsTowardLiveLength() {
        let converter = FakeConverter(["にほん": [("日本", nil)], "にほ": [("二歩", nil)], "ほん": [("本", nil)]])
        let harness = Harness(converter: converter)
        harness.type("nihon")
        // 打っているあいだは続きで読みが変わるので，n のまま見せる
        #expect(harness.marked.text == "にほn")
        harness.press(.enter)
        #expect(harness.committed == "日本")
        // 「ん」にしても 2 文字の読みは，ライブ変換しない長さのまま．見えているとおり n のまま確定する
        harness.type("hon")
        harness.settle()
        #expect(harness.marked.text == "ほn")
        harness.press(.enter)
        #expect(harness.committed == "日本ほn")
    }

    @Test("打鍵が止まったら，末尾の打ちかけの n も「ん」として変換して見せる．Enter で確定する文と同じになる")
    func settledDisplayConvertsPendingNasal() {
        let converter = FakeConverter([
            "にほん": [("日本", nil)], "にほ": [("二歩", nil)], "にほんご": [("日本語", nil)], "にほな": [("二穂菜", nil)],
            "しんかんせん": [("新幹線", nil)], "しんかんせ": [("新幹背", nil)],
        ])
        let harness = Harness(converter: converter)
        harness.type("nihon")
        harness.settle()
        #expect(harness.marked.segments == [.init("日本", style: .converted)])
        // 続きを打てば，打ったとおりの読みに戻る
        harness.type("go")
        harness.settle()
        #expect(harness.marked.text == "日本語")
        harness.press(.enter)
        #expect(harness.committed == "日本語")
        harness.type("nihon")
        harness.settle()
        harness.type("a")
        harness.settle()
        #expect(harness.marked.text == "二穂菜")
        harness.press(.escape)
        harness.press(.escape)
        // 長い読みも同じ．止まる前は n のまま，止まると変換して見せる
        harness.type("sinkansen")
        #expect(harness.marked.text.hasSuffix("n"))
        harness.settle()
        #expect(harness.marked.text == "新幹線")
        harness.press(.enter)
        #expect(harness.committed == "日本語新幹線")
    }

    @Test("エディタでも，末尾の打ちかけの n を数える．打っているあいだは読みのまま見せ，止まると変換して見せる(R-06)")
    func pendingNasalInEditor() {
        let harness = Harness(converter: FakeConverter(["にほん": [("日本", nil)], "にほ": [("二歩", nil)]]))
        harness.context = InputContext(profile: .programming)
        harness.type("nihon")
        #expect(harness.marked.text == "にほn")
        harness.settle()
        #expect(harness.marked.text == "日本")
        harness.press(.backspace)
        #expect(harness.marked.text == "にほ")
        harness.type("n")
        harness.press(.enter)
        #expect(harness.committed == "日本")
    }

    @Test("ライブ変換がオフなら，末尾の打ちかけの n は止まっても Enter でも n のまま")
    func pendingNasalStaysWithoutLiveConversion() {
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = Harness(converter: FakeConverter(["にほん": [("日本", nil)]]), settings: settings)
        harness.type("nihon")
        harness.settle()
        #expect(harness.marked.text == "にほn")
        harness.press(.enter)
        #expect(harness.committed == "にほn")
    }

    @Test("打ちかけの子音が残っていても，Enter で見えているとおりに確定する．かなになった部分を読みに戻さない", arguments: [false, true])
    func commitsPendingConsonantAsShown(settles: Bool) {
        let converter = FakeConverter(["きょうは": [("今日は", nil)], "ありが": [("有賀", nil)]])
        let harness = Harness(converter: converter)
        harness.type("kyouhak")
        if settles { harness.settle() }
        #expect(harness.marked.text == "今日はk")
        harness.press(.enter)
        #expect(harness.committed == "今日はk")
        // ライブ変換しない長さの読みは，見えているとおり読みのまま
        harness.type("kas")
        if settles { harness.settle() }
        #expect(harness.marked.text == "かs")
        harness.press(.enter)
        #expect(harness.committed == "今日はkかs")
    }

    @Test("エディタでは，打鍵が止まるまで打ちかけの子音の残る読みを読みのまま見せて確定し，止まると変換して見せて確定する(R-06)")
    func commitsPendingConsonantAsShownInEditor() {
        let harness = Harness(converter: FakeConverter(["きょうは": [("今日は", nil)]]))
        harness.context = InputContext(profile: .programming)
        harness.type("kyouhak")
        #expect(harness.marked.text == "きょうはk")
        harness.press(.enter)
        #expect(harness.committed == "きょうはk")
        harness.type("kyouhak")
        harness.settle()
        #expect(harness.marked.text == "今日はk")
        harness.press(.enter)
        #expect(harness.committed == "きょうはk今日はk")
    }

    @Test("ライブ変換しない文字数を 0 にすると，短い読みもライブ変換する")
    func liveConversionSkipLengthOff() {
        var settings = DefaultSettings.settings
        settings.liveConversionSkipLength = 0
        let harness = Harness(converter: FakeConverter(["はし": [("箸", nil)]]), settings: settings)
        harness.type("hasi")
        harness.settle()
        #expect(harness.marked.text == "箸")
    }

    @Test("打っているあいだの候補のウィンドウは，ライブ変換がオンなら既定では出さず，設定で「常に」にすれば出す")
    func suggestionWindowSetting() {
        let converter = FakeConverter(["きょう": [("今日", nil)]])
        let harness = Harness(converter: converter)
        harness.type("kyou")
        #expect(harness.panel == nil)
        var always = DefaultSettings.settings
        always.suggestionDisplay = .always
        let shown = Harness(converter: converter, settings: always)
        shown.type("kyou")
        #expect(shown.panel?.entries.first?.text == "今日")
        // 1 文字では出さない
        let short = Harness(converter: converter, settings: always)
        short.type("a")
        #expect(short.panel == nil)
    }

    @Test("ライブ変換で文が見えているときは，打っているあいだの候補を最後の文節だけで出し，選ぶと前の文節とつないで確定する")
    func suggestionsForLastClause() {
        let converter = FakeConverter(["きょうはあめ": [("今日は雨", nil)], "あめ": [("雨", nil), ("飴", nil)]])
        converter.candidateWords["今日は雨"] = [
            Candidate.Word(text: "今日", readingCount: 3, startsWithNoun: true),
            Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true),
            Candidate.Word(text: "雨", readingCount: 2, startsWithNoun: true),
        ]
        var settings = DefaultSettings.settings
        settings.suggestionDisplay = .always
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyouhaame")
        #expect(harness.panel?.entries.map(\.text) == ["雨", "飴"])
        // ウィンドウは今打っている文節の頭にそろえる
        #expect(harness.panel?.anchor == "今日は".utf16.count)
        harness.press(.down)
        harness.press(.down)
        #expect(harness.panel?.entries.map(\.text) == ["雨", "飴"])
        #expect(harness.marked.segments == [.init("今日は", style: .converted), .init("飴", style: .focused)])
        harness.press(.enter)
        #expect(harness.committed == "今日は飴")
        // 選んだ文節の候補を学ぶ(つないだ候補の元の語として渡す)
        #expect(converter.committed.flatMap(\.learnedParts).map(\.text) == ["飴"])
    }

    @Test("入力中の候補のウィンドウは，選び始めるまで番号を振らず，番号キーはそのまま数字を打つ．↓ か Tab で選び始めると番号キーで選べる",
          arguments: [CandidatePresentation.automatic, .segmentList, .list])
    func suggestionWindowSelection(presentation: CandidatePresentation) {
        // 予測のウィンドウを出さない設定(既定)では，Tab も変換の候補を選び始めるキーになる
        let converter = FakeConverter(["あぴ": [("あぴ", nil), ("アピ", nil), ("アピール", nil)]])
        converter.predictionTexts["あぴ"] = ["アピールポイント"]
        var settings = DefaultSettings.settings
        settings.suggestionDisplay = .always
        settings.candidatePresentation = presentation
        let typed = Harness(converter: converter, settings: settings)
        typed.type("api")
        #expect(typed.panel?.entries.map(\.text) == ["あぴ", "アピ", "アピール"])
        #expect(typed.prediction == nil)
        #expect(typed.panel?.showsNumbers == false)
        // キーは文字で書かず，キーごとのキーキャップで描けるよう，キーとできることに分けて渡す
        #expect(typed.panel?.note?.key == "↓ Tab")
        #expect(typed.panel?.note?.keyAction == "選択")
        #expect(typed.panel?.note?.text == "↓ Tab 選択")
        typed.type("2")
        #expect(typed.committed.isEmpty)
        #expect(typed.marked.text == "あぴ2")
        for key in [KeyEvent.Key.down, .tab] {
            let harness = Harness(converter: converter, settings: settings)
            harness.type("api")
            harness.press(key)
            #expect(harness.panel?.selectedEntry == 0)
            #expect(harness.panel?.showsNumbers == true)
            harness.type("3")
            #expect(harness.committed == "アピール")
        }
    }

    @Test("入力中の候補のウィンドウで ↑ を押すと，一覧の先頭から上に動かしたのと同じに字種の行から選ぶ(行を出さない設定なら末尾の候補)")
    func suggestionWindowUpKey() {
        let converter = FakeConverter(["あぴ": [("あぴ", nil), ("アピ", nil)]])
        converter.predictionTexts["あぴ"] = ["アピール"]
        var settings = DefaultSettings.settings
        settings.suggestionDisplay = .always
        let harness = Harness(converter: converter, settings: settings)
        harness.type("api")
        harness.press(.up)
        #expect(harness.panel?.focus == .variants)
        #expect(harness.lattice == nil)
        settings.showsVariantRow = false
        let noRow = Harness(converter: converter, settings: settings)
        noRow.type("api")
        noRow.press(.up)
        #expect(noRow.panel?.selectedEntry == 1)
        #expect(noRow.marked.text == "アピ")
    }

    @Test("入力中の候補のウィンドウを出していないときの Tab は何もしない(変換を始めない)")
    func tabWithoutSuggestionWindow() {
        let harness = Harness(converter: FakeConverter(["あぴ": [("あぴ", nil)]]))
        harness.type("api")
        harness.press(.tab)
        #expect(harness.panel == nil)
        #expect(harness.lattice == nil)
        #expect(harness.marked.text == "あぴ")
    }

    @Test("英数のときも ⌃⌥, で設定を開く(ターミナルでは英数で打っていることが多い)．ライブ変換の切り替えは，標準の表ではキーに割り当てない")
    func toolsInDirectMode() {
        let harness = Harness()
        harness.press(.eisu)
        var opened = false
        let result = harness.session.handle(KeyEvent(.character(","), modifiers: [.control, .option]), context: InputContext(profile: .terminal))
        for action in result.actions { if case .openSettings = action { opened = true } }
        #expect(opened)
        #expect(result.handled)
        // 標準の表では ⌃⌥L をアプリに渡す(コードの整形などのショートカット)
        for mode in [KeyEvent.Key.eisu, .kana] {
            harness.press(mode)
            let shortcut = harness.session.handle(KeyEvent(.character("l"), modifiers: [.control, .option]), context: InputContext())
            #expect(!shortcut.handled && shortcut.actions.isEmpty)
        }
    }

    @Test("R-06: キーを譲る OS(Windows・Linux)では，英数のときと IME を使わないアプリで，単語の登録などのキーをアプリに渡す")
    func yieldsToolKeysInDirectMode() {
        let register = KeyEvent(.function(7), modifiers: .control)
        let settingsKey = KeyEvent(.character(","), modifiers: [.control, .option])
        func takesKey(_ harness: Harness, _ event: KeyEvent, _ profile: AppProfile) -> Bool {
            harness.session.handle(event, context: InputContext(profile: profile)).handled
        }
        for takes in [true, false] {
            let harness = Harness(takesToolKeysInDirectMode: takes)
            // 日本語のときは，どの OS でも受け取る
            #expect(takesKey(harness, register, .standard))
            #expect(takesKey(harness, register, .direct) == takes)
            harness.press(.eisu)
            #expect(takesKey(harness, register, .standard) == takes)
            // 設定を開くキーは譲らない
            #expect(takesKey(harness, settingsKey, .standard) && takesKey(harness, settingsKey, .direct))
        }
        // 英数の状態に書いた行は，利用者が決めたキーなので受け取る
        var settings = DefaultSettings.settings
        settings.keymap.entries.append(KeymapEntry(.direct, KeyStroke(.function(7), control: true), .registerWord))
        let assigned = Harness(settings: settings, takesToolKeysInDirectMode: false)
        assigned.press(.eisu)
        #expect(takesKey(assigned, register, .standard))
    }

    @Test("R-01: 打ちながらライブ変換の結果を表示し，Enter で確定する")
    func liveConversion() {
        let harness = Harness(converter: FakeConverter(["へんかん": [("変換", nil)]]))
        harness.type("henkan")
        // 末尾の n はまだ ん にしない
        #expect(harness.marked.text == "へんかn")
        harness.type("n")
        // nn を打った時点で ん にする
        #expect(harness.marked.text == "変換")
        harness.press(.enter)
        #expect(harness.committed == "変換")
        #expect(harness.marked.isEmpty)
    }

    @Test("ライブ変換を切ると読みのまま表示する")
    func liveConversionOff() {
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = Harness(converter: FakeConverter(["へんかん": [("変換", nil)]]), settings: settings)
        harness.type("henkann")
        #expect(harness.marked.text == "へんかん")
        harness.press(.enter)
        #expect(harness.committed == "へんかん")
    }

    @Test("Space で候補を選び，番号キーで確定する")
    func selectCandidate() {
        let harness = Harness(converter: FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil), ("帰社", nil)]]), settings: .listPresentation)
        harness.type("kisha")
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["記者", "汽車", "帰社"])
        #expect(harness.panel?.selectedEntry == 0)
        harness.press(.space)
        #expect(harness.panel?.selectedEntry == 1)
        #expect(harness.marked.text == "汽車")
        harness.type("3")
        #expect(harness.committed == "帰社")
        #expect(harness.panel == nil)
    }

    @Test("読みの先頭だけの候補を確定すると，残りを続けて確定する")
    func partialCommit() {
        let converter = FakeConverter([
            "きょうはあめ": [("今日は", 4)],
            "あめ": [("雨", nil)],
        ])
        let harness = Harness(converter: converter, settings: .listPresentation)
        harness.type("kyouhaame")
        // 短い読みもライブ変換して確かめる(ライブ変換しない文字数を 0 にする)
        harness.settings.current.liveConversionSkipLength = 0
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "今日は雨")
        #expect(converter.committed.count == 2)
    }

    @Test("R-03: 候補の先頭で上キーを押すと種類の行に移り，左右で選ぶ")
    func variantRow() {
        let harness = Harness(converter: FakeConverter(["とうきょう": [("東京", nil)]]), settings: .listPresentation)
        harness.type("toukyou")
        harness.press(.space)
        harness.press(.up)
        #expect(harness.panel?.focus == .variants)
        #expect(harness.panel?.selectedVariant == 0)
        harness.press(.right)
        #expect(harness.panel?.selectedVariant == 1)
        #expect(harness.marked.text == "トウキョウ")
        harness.press(.right)
        harness.press(.right)
        harness.press(.right)
        #expect(harness.marked.text == "toukyou")
        harness.press(.down)
        #expect(harness.panel?.focus == .candidate)
        harness.press(.enter)
        #expect(harness.committed == "東京")
    }

    @Test("R-03: Control+K でカタカナにする")
    func controlK() {
        let harness = Harness()
        harness.type("sushi")
        harness.press(.character("k"), .control)
        harness.press(.enter)
        #expect(harness.committed == "スシ")
    }

    @Test("R-02: ローマ字のまま打った英単語を補正し，Esc で打ったままに戻す")
    func correctEnglishWord() {
        let harness = Harness(lexicon: FakeLexicon(words: ["python"]))
        harness.type("python")
        #expect(harness.marked.segments == [.init("python", style: .correction)])
        harness.press(.escape)
        // 戻した読みは，打鍵が止まったときの表示で見せる(末尾の n は ん)
        #expect(harness.marked.text == "pyてょん")
        // 取り消したあとは補正し直さない
        harness.type("s")
        #expect(!harness.marked.segments.contains { $0.style == .correction })
    }

    @Test("R-02: 英単語にしたあとの Space は，英単語をそのままにして変換する．打ったままの読みは 2 番目に出す")
    func spaceKeepsEnglishWord() {
        let list = Harness(lexicon: FakeLexicon(words: ["python"]), settings: .listPresentation)
        list.type("python")
        list.press(.space)
        #expect(list.marked.text == "python")
        #expect(list.panel?.entries.prefix(2).map(\.text) == ["python", "pyてょn"])
        let converter = FakeConverter(["をつかう": [("を使う", nil)], "pythonをつかう": [("pythonを使う", nil)]])
        let tree = Harness(converter: converter, lexicon: FakeLexicon(words: ["python"]))
        tree.type("pythonwotukau")
        tree.press(.space)
        tree.press(.enter)
        #expect(tree.committed == "pythonを使う")
    }

    @Test("R-02: 文の途中に打った英単語も補正する")
    func correctWordInSentence() {
        let harness = Harness(converter: FakeConverter(["このばーじょんの": [("このバージョンの", nil)]]), lexicon: FakeLexicon(words: ["python"]))
        harness.type("konoba-jonnnopython")
        #expect(harness.marked.segments == [.init("このバージョンの", style: .converted), .init("python", style: .correction)])
    }

    @Test("R-02: 補正した英単語のあとは Enter を押さずに続けて日本語を打てる")
    func continueAfterCorrection() {
        let converter = FakeConverter([
            "このばーじょんの": [("このバージョンの", nil)],
            "このばーじょんのpythonは": [("このバージョンのpythonは", nil)],
        ])
        let harness = Harness(converter: converter, lexicon: FakeLexicon(words: ["python"]))
        harness.type("konoba-jonnnopythonha")
        #expect(harness.marked.text == "このバージョンのpythonは")
        harness.press(.enter)
        #expect(harness.committed == "このバージョンのpythonは")
    }

    @Test("R-02: 綴りの誤りの補正で，前の日本語まで英単語に飲み込まない")
    func misspellingDoesNotSwallowJapanese() {
        let lexicon = FakeLexicon(suggestions: ["nopthon": ["python"], "pthon": ["python"]])
        let harness = Harness(converter: FakeConverter(["この": [("この", nil)]]), lexicon: lexicon)
        harness.type("konopthon")
        #expect(harness.marked.segments == [.init("この", style: .converted), .init("python", style: .correction)])
    }

    @Test("R-02: 確定させた英単語の後ろの日本語は補正しない")
    func noCorrectionAfterFrozenWord() {
        let lexicon = FakeLexicon(words: ["python", "kodo"])
        let harness = Harness(lexicon: lexicon)
        harness.type("pythonnokodo")
        #expect(harness.marked.text.hasPrefix("python"))
        #expect(!harness.marked.segments.contains { $0.style == .correction })
    }

    @Test("R-02: 次のキーで別の英単語になるときは英単語のまま続ける")
    func extendCorrectedWord() {
        let harness = Harness(lexicon: FakeLexicon(words: ["python", "pythons"]))
        harness.type("pythons")
        #expect(harness.marked.segments == [.init("pythons", style: .correction)])
    }

    @Test("R-02: 綴りの誤りを補正し，Enter で補正した単語を確定する")
    func correctMisspelling() {
        let harness = Harness(lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]))
        harness.type("pthon")
        #expect(harness.marked.text == "python")
        harness.press(.enter)
        #expect(harness.committed == "python")
    }

    @Test("R-02: Shift で打った大文字を含む並びは英単語として直さず，打ったままにする(「konoIMEha」→「このIMEは」)")
    func uppercaseIsNotCorrected() {
        let harness = Harness(lexicon: FakeLexicon(suggestions: ["konoIMEha": ["KinoMaha"], "IMEha": ["Imeha"]]))
        harness.type("konoIMEha")
        #expect(harness.marked.text == "このIMEは")
    }

    @Test("R-02: 一覧のときは，補正した単語の次に打ったままの文字列を出す")
    func correctionCandidates() {
        let harness = Harness(lexicon: FakeLexicon(words: ["python"]), settings: .listPresentation)
        harness.type("python")
        harness.press(.down)
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["python", "pyてょn"])
        #expect(harness.panel?.entries[1].annotation == "入力のまま")
    }

    @Test("R-02: 分岐図のときは，補正した単語を読みに入れてから分岐図にする")
    func correctionInBranchMap() {
        let harness = Harness(lexicon: FakeLexicon(words: ["python"]))
        harness.type("python")
        harness.press(.down)
        #expect(harness.panel == nil)
        #expect(harness.lattice?.columns.map(\.text).joined() == "python")
    }

    @Test("R-04: ¥ キーは既定で \\ を入れる")
    func yenKey() {
        let harness = Harness()
        harness.press(.yen)
        #expect(harness.committed == "\\")
        harness.press(.yen, .option)
        #expect(harness.committed == "\\¥")
    }

    @Test("R-04: 英数モードでも ¥ キーの設定に従う")
    func yenKeyInDirectMode() {
        let harness = Harness()
        harness.press(.eisu)
        harness.press(.yen)
        #expect(harness.committed == "\\")
        harness.press(.character("a"))
        #expect(!harness.lastResult.handled)
    }

    @Test("R-06: プログラミング用のアプリでは，組み立てていないときの半角の記号をアプリに渡す")
    func programmingSymbols() {
        let harness = Harness()
        harness.context = InputContext(profile: .programming)
        harness.press(.character("("))
        #expect(!harness.lastResult.handled)
        harness.context = InputContext(profile: .standard)
        harness.press(.character("("))
        #expect(harness.marked.text == "（")
    }

    @Test("英数キーで確定して英数モードに移る")
    func eisuCommits() {
        let harness = Harness()
        harness.type("aiu")
        harness.press(.eisu)
        #expect(harness.committed == "あいう")
        #expect(harness.session.mode == .direct)
    }

    @Test("打ち始めに入力位置の前の文字列を変換の手がかりとして渡す")
    func leftContext() {
        let converter = FakeConverter()
        let harness = Harness(converter: converter)
        harness.context = InputContext(precedingText: "AAA")
        harness.type("made")
        #expect(converter.leftContext == "AAA")
    }

    @Test("変換している候補を確定しながら打ち始めたときは，確定した文字までを変換の手がかりとして渡す")
    func leftContextIncludesCommittedText() {
        let converter = FakeConverter(["きょう": [("今日", nil), ("京", nil)]])
        let harness = Harness(converter: converter)
        harness.context = InputContext(precedingText: "AAA")
        harness.type("kyou")
        harness.press(.space)
        harness.type("ha")
        #expect(harness.committed == "今日")
        #expect(converter.leftContext == "AAA今日")
    }

    /// 「ん+な行」の読みのほうが点数の高い語を持つ変換器．「nn」のあとの母音を読み替えないことを確かめるのに使う
    private func nasalConverter() -> FakeConverter {
        let converter = FakeConverter([
            "かんえい": [("寛永", nil)], "かんねい": [("甘寧", nil)],
            "きんえん": [("禁煙", nil)], "きんねん": [("近年", nil)],
            "しんあい": [("親愛", nil)], "しんない": [("身内", nil)],
            "おんあ": [("温亜", nil)], "おんな": [("女", nil)],
            "ほんや": [("本屋", nil)], "ほんにゃ": [("本にゃ", nil)],
            "こうしんおねがいします": [("更新お願いします", nil)], "こうしんのねがいします": [("更新の願いします", nil)],
        ])
        converter.scores = [
            "かんえい": -30, "かんねい": -10, "きんえん": -30, "きんねん": -10, "しんあい": -30, "しんない": -10,
            "おんあ": -30, "おんな": -10, "ほんや": -30, "ほんにゃ": -10,
            "こうしんおねがいします": -39, "こうしんのねがいします": -28,
        ]
        return converter
    }

    @Test("nn は必ず ん．あとの母音は母音のまま読み，ライブ変換・止まったときの表示・Space の 1 番目・Enter の確定が同じ読みになる", arguments: [
        ("kannei", "かんえい", "寛永"), ("kinnenn", "きんえん", "禁煙"), ("sinnai", "しんあい", "親愛"), ("onna", "おんあ", "温亜"),
        ("honnya", "ほんや", "本屋"), ("kousinnonegaisimasu", "こうしんおねがいします", "更新お願いします"),
        ("kannnei", "かんねい", "甘寧"), ("kinnnenn", "きんねん", "近年"), ("onnna", "おんな", "女"),
    ])
    func doubleNIsNasalThroughout(keys: String, reading: String, expected: String) {
        // 打っている途中から
        let live = Harness(converter: nasalConverter())
        live.type(keys)
        #expect(live.marked.text == expected)
        live.press(.enter)
        #expect(live.committed == expected)
        // 打鍵が止まって見直したあとも
        let settled = Harness(converter: nasalConverter())
        settled.type(keys)
        settled.settle()
        #expect(settled.marked.text == expected)
        // Space の 1 番目も．Esc で読みに戻しても，打ったとおりの読み
        settled.press(.space)
        #expect(settled.marked.text == expected)
        settled.press(.escape)
        #expect(settled.marked.text == reading)
        settled.press(.space)
        settled.press(.enter)
        #expect(settled.committed == expected)
        let list = Harness(converter: nasalConverter(), settings: .listPresentation)
        list.type(keys)
        list.press(.space)
        #expect(list.panel?.entries.first?.text == expected)
        list.press(.enter)
        #expect(list.committed == expected)
    }

    @Test("Space のあと Esc で戻って続けて打っても，前の nn の読みは変わらない")
    func doubleNStaysAfterEscape() {
        let converter = nasalConverter()
        converter.table["かんえいの"] = [("寛永の", nil)]
        converter.scores["かんねいの"] = -5
        let harness = Harness(converter: converter)
        harness.type("kannei")
        harness.press(.space)
        harness.press(.escape)
        harness.type("no")
        #expect(harness.marked.text == "寛永の")
        harness.press(.enter)
        #expect(harness.committed == "寛永の")
    }

    @Test("R-02: 「ん+な行」に読み替える訂正は，どれほどもっともらしくても自動では直さない．「もしかして」と示し，選べばその読みになる")
    func nasalRereadingIsOnlySuggested() {
        let converter = nasalConverter()
        converter.corrections["kannei"] = [
            ReadingCorrection(keys: "kannnei", reading: "カンネイ", score: 40, cost: 1),
            ReadingCorrection(keys: "kannei", reading: "カンエイ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("kannei")
        harness.settle()
        #expect(harness.marked.text == "寛永")
        #expect(harness.note?.contains("もしかして") == true)
        // Space の 1 番目は打ったとおりの読み．読み替えた候補は 2 番目に「修正」の印付きで出る
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.text == "寛永")
        #expect(column?.alternatives.prefix(2) == ["寛永", "甘寧"])
        #expect(column?.alternativeNotes.prefix(2) == [nil, "修正"])
        harness.press(.enter)
        #expect(harness.committed == "寛永")
        // Tab で選んだときだけ読み替える．Esc で打ったとおりに戻せる
        let accepted = Harness(converter: converter)
        accepted.type("kannei")
        accepted.settle()
        accepted.press(.tab)
        #expect(accepted.marked.text == "甘寧")
        accepted.press(.escape)
        #expect(accepted.marked.text == "寛永")
        // 「もしかして」を出さない設定では，何も出さない
        var quiet = DefaultSettings.settings
        quiet.showsSuggestions = false
        let silent = Harness(converter: converter, settings: quiet)
        silent.type("kannei")
        silent.settle()
        #expect(silent.marked.text == "寛永")
        #expect(silent.note == nil)
    }

    @Test("Escape で組み立て中の文字を消す")
    func escape() {
        let harness = Harness()
        harness.type("aiu")
        harness.press(.escape)
        #expect(harness.marked.isEmpty)
        #expect(harness.committed.isEmpty)
    }

    @Test("Backspace で 1 文字ずつ消し，空になったら表示を消す")
    func backspace() {
        let harness = Harness()
        harness.type("ka")
        harness.press(.backspace)
        #expect(harness.marked.isEmpty)
        harness.press(.backspace)
        #expect(!harness.lastResult.handled)
    }

    @Test("Command を押したら組み立て中の文字を確定してアプリに渡す")
    func command() {
        let harness = Harness()
        harness.type("ai")
        harness.press(.character("s"), .command)
        #expect(harness.committed == "あい")
        #expect(!harness.lastResult.handled)
    }

    @Test("Option との組み合わせはアプリに渡す")
    func option() {
        let harness = Harness()
        harness.type("ka")
        harness.press(.character("å"), .option)
        #expect(harness.committed == "か")
        #expect(!harness.lastResult.handled)
    }

    // MARK: - 分岐図

    /// 「今日は / 雨」の 2 文節．「今日は」と「京は」は点数が近いので，最初の文節が迷う文節になる
    private func latticeConverter() -> FakeConverter {
        let converter = FakeConverter(
            ["きょうはあめ": [("今日は雨", nil)], "あめ": [("雨", nil)], "きょう": [("今日", nil)], "はあめ": [("は雨", nil)]],
            clauses: [
                "きょうはあめ": [("今日は", 4), ("京は", 4)],
                "あめ": [("雨", 2), ("飴", 2)],
                "はあめ": [("は雨", 3)],
            ]
        )
        converter.clauseScoreStep["きょうはあめ"] = 1
        return converter
    }

    @Test("Space で分岐図を出し，入力位置にいちばん近い迷う文節に注目する")
    func latticeAppears() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.panel == nil)
        #expect(harness.lattice?.columns.map(\.text) == ["今日は", "雨"])
        #expect(harness.lattice?.columns.map(\.isUncertain) == [true, false])
        #expect(harness.lattice?.columns.first?.isFocused == true)
        #expect(harness.marked.segments.map(\.style) == [.focused, .converted])
    }

    @Test("最初に選ぶ文節は設定に従う．先頭・末尾・自動(第 1 候補と 2 番目の差がいちばん小さい文節)", arguments: [
        (InitialFocus.start, [true, false]),
        (InitialFocus.end, [false, true]),
        (InitialFocus.automatic, [true, false]),
    ])
    func latticeInitialFocus(policy: InitialFocus, expected: [Bool]) {
        var settings = DefaultSettings.settings
        settings.initialFocus = policy
        let harness = Harness(converter: latticeConverter(), settings: settings)
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.isFocused) == expected)
    }

    @Test("分岐図は文節が 1 つでも出す")
    func latticeSingleSegment() {
        let harness = Harness(converter: FakeConverter(["あめ": [("雨", nil), ("飴", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]]))
        harness.type("ame")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["雨"])
        #expect(harness.lattice?.columns.first?.alternatives == ["雨", "飴"])
    }

    @Test("分岐図: →で文節を移り，↓で候補を変え，Enter で全体を確定する")
    func latticeNavigation() {
        let converter = latticeConverter()
        let harness = Harness(converter: converter)
        harness.type("kyouhaame")
        harness.press(.space)
        harness.press(.right)
        harness.press(.down)
        #expect(harness.marked.text == "今日は飴")
        #expect(harness.lattice?.columns[1].isDecided == true)
        harness.press(.enter)
        #expect(harness.committed == "今日は飴")
        #expect(converter.committed.count == 2)
    }

    @Test("字種の行を出さない設定では，分岐図にも上の枝を出さず，↑で上の枝に移らない")
    func latticeVariantsHidden() {
        var settings = DefaultSettings.settings
        settings.showsVariantRow = false
        let harness = Harness(converter: latticeConverter(), settings: settings)
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice?.columns[0].variants == [])
        harness.press(.up)
        #expect(harness.lattice?.columns[0].selectedVariant == nil)
        #expect(harness.marked.text == "今日は雨")
    }

    @Test("分岐図: ↑で上の枝の字種(そのまま・カタカナ・半角カタカナ)を選び，上の端で止まる")
    func latticeVariants() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice?.columns[0].variants == ["きょうは", "キョウハ", "ｷｮｳﾊ"])
        harness.press(.up)
        #expect(harness.marked.text == "きょうは雨")
        #expect(harness.lattice?.columns[0].selectedVariant == 0)
        #expect(harness.lattice?.columns[0].selectedAlternative == nil)
        harness.press(.up)
        harness.press(.up)
        harness.press(.up)
        #expect(harness.marked.text == "ｷｮｳﾊ雨")
        // ↓で幹に戻る
        harness.press(.down)
        harness.press(.down)
        harness.press(.down)
        #expect(harness.marked.text == "今日は雨")
    }

    @Test("分岐図: 番号で選ぶと，選んでいない迷う文節が残っていなければ確定する")
    func latticeNumbers() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        harness.type("2")
        #expect(harness.committed == "京は雨")
    }

    @Test("分岐図: Option+→ は誤りやすい文節だけを渡り歩く")
    func latticeUncertainJump() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        harness.press(.right)
        harness.press(.right, .option)
        #expect(harness.lattice?.columns.map(\.isFocused) == [true, false])
    }

    @Test("分岐図: 変換中の Tab は → と同じく次の文節へ，Shift+Tab は ← と同じく前の文節へ移る")
    func latticeTabMovesLikeArrows() {
        var settings = DefaultSettings.settings
        settings.initialFocus = .start
        let harness = Harness(converter: latticeConverter(), settings: settings)
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.isFocused) == [true, false])
        harness.press(.tab)
        #expect(harness.lattice?.columns.map(\.isFocused) == [false, true])
        harness.press(.tab, .shift)
        #expect(harness.lattice?.columns.map(\.isFocused) == [true, false])
    }

    @Test("分岐図: 最後の文節で Tab を押すと最初の文節へ，最初の文節で Shift+Tab を押すと最後の文節へ移る")
    func latticeTabWrapsAround() {
        var settings = DefaultSettings.settings
        settings.initialFocus = .end
        let harness = Harness(converter: latticeConverter(), settings: settings)
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.isFocused) == [false, true])
        harness.press(.tab)
        #expect(harness.lattice?.columns.map(\.isFocused) == [true, false])
        harness.press(.tab, .shift)
        #expect(harness.lattice?.columns.map(\.isFocused) == [false, true])
    }

    @Test("文節の先頭の語の候補に残りをつないだものも候補に出す(ごくでしょうが → 語句でしょうが)")
    func headWordAlternatives() {
        let converter = FakeConverter(["ごくでしょうが": [("極でしょうが", nil)], "ごく": [("極", nil), ("語句", nil), ("獄", nil)]])
        converter.words["ごくでしょうが"] = [
            Candidate.Word(text: "極", readingCount: 2), Candidate.Word(text: "でしょう", readingCount: 4), Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        let harness = Harness(converter: converter)
        harness.type("gokudesyouga")
        harness.press(.space)
        let alternatives = harness.lattice?.columns.first?.alternatives ?? []
        #expect(alternatives.prefix(3) == ["極でしょうが", "語句でしょうが", "獄でしょうが"])
        // 先頭の「極でしょうが」は幹と同じ．↓ 1 回で次の候補
        harness.press(.down)
        harness.press(.enter)
        #expect(harness.committed == "語句でしょうが")
    }

    @Test("分岐図: Shift+← で文節を縮め，後ろを分け直す")
    func latticeResize() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        harness.press(.left, .shift)
        #expect(harness.lattice?.columns.map(\.text) == ["今日", "は雨"])
    }

    @Test("注目していない迷う文節には，次の候補を 1 つだけ添える")
    func latticePreview() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        harness.press(.right)
        #expect(harness.lattice?.columns[0].preview == "京は")
        #expect(harness.lattice?.columns[0].alternatives.isEmpty == true)
        #expect(harness.lattice?.columns[1].preview == nil)
    }

    @Test("一覧の設定なら文節が多くても一覧を出す")
    func listSetting() {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = Harness(converter: latticeConverter(), settings: settings)
        harness.type("kyouhaame")
        harness.press(.space)
        #expect(harness.lattice == nil)
        #expect(harness.panel != nil)
    }

    @Test("文節格子で Escape を押すと読みに戻る")
    func latticeEscape() {
        let harness = Harness(converter: latticeConverter())
        harness.type("kyouhaame")
        harness.press(.space)
        harness.press(.escape)
        #expect(harness.lattice == nil)
        #expect(harness.committed.isEmpty)
    }
}

@MainActor
@Suite("記号")
struct SymbolScenarioTests {
    @Test("「->」と打つとライブ変換の表示が「→」になる")
    func arrowSequence() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        var marked = ""
        for key in "a->" {
            for action in session.handle(KeyEvent(.character(key)), context: InputContext()).actions {
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
        #expect(marked == "あ→")
    }

    @Test("z と記号のキーで記号を入れる")
    func zSymbol() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        var marked = ""
        for key in "z." {
            for action in session.handle(KeyEvent(.character(key)), context: InputContext()).actions {
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
        #expect(marked == "…")
    }

    @Test("読みから引いた記号を，第 1 候補を変えずに候補へ足す")
    func supplement() {
        let converter = SupplementedConverter(FakeConverter(["やじるし": [("矢印", nil), ("やじるし", nil)]]), settings: FakeSettings(), calendar: FakeCalendar())
        let texts = converter.candidates(for: "やじるし").map(\.text)
        #expect(texts.first == "矢印")
        #expect(texts.contains("→"))
        #expect(texts.firstIndex(of: "→") == 2)
    }

    @Test("記号の変換を切ると記号を足さない")
    func symbolOff() {
        var settings = Settings()
        settings.symbolConversion = false
        let converter = SupplementedConverter(FakeConverter(["やじるし": [("矢印", nil)]]), settings: FakeSettings(settings), calendar: FakeCalendar())
        #expect(converter.candidates(for: "やじるし").map(\.text) == ["矢印"])
    }

    @Test("「きょう」「あした」「いま」を日付と時刻の候補にする")
    func dates() {
        let converter = SupplementedConverter(FakeConverter(["きょう": [("今日", nil)]]), settings: FakeSettings(), calendar: FakeCalendar())
        let today = converter.candidates(for: "きょう").map(\.text)
        #expect(today.first == "今日")
        #expect(today.contains("2026/10/26"))
        #expect(today.contains("10月26日(月)"))
        #expect(today.contains("令和8年10月26日"))
        #expect(converter.candidates(for: "あした").map(\.text).contains("2026-10-27"))
        #expect(converter.candidates(for: "いま").map(\.text).contains("14:05"))
        #expect(converter.candidates(for: "ことし").map(\.text).contains("令和8年"))
    }

    @Test("「なう」は，第 1 候補を変えずに，今の日時を添えた形を候補に足す")
    func nowStampCandidate() {
        let converter = SupplementedConverter(FakeConverter(["なう": [("なう", nil), ("ナウ", nil)]]), settings: FakeSettings(), calendar: FakeCalendar())
        let texts = converter.candidates(for: "なう").map(\.text)
        #expect(texts.first == "なう")
        #expect(texts.contains("なう (2026/10/26 14:05)"))
    }

    @Test("ユーザー辞書の語は読みが一致すれば先頭に置く")
    func userDictionary() {
        var settings = Settings()
        settings.userDictionary = [UserDictionaryEntry(reading: "えすきゅー", word: "hajime")]
        let converter = SupplementedConverter(FakeConverter(["えすきゅー": [("SQ", nil)]]), settings: FakeSettings(settings), calendar: FakeCalendar())
        #expect(converter.candidates(for: "えすきゅー").map(\.text) == ["hajime", "SQ"])
    }
}

@MainActor
@Suite("分岐図のキーと文節の長さ")
struct BranchMapControlTests {
    private func converter() -> FakeConverter {
        let converter = FakeConverter([
            "きょうはいい": [("今日はいい", nil)], "きょうは": [("今日は", nil)], "いい": [("良い", nil), ("いい", nil)],
        ])
        converter.words["きょうはいい"] = [
            Candidate.Word(text: "今日", readingCount: 3), Candidate.Word(text: "はいい", readingCount: 3, startsWithParticle: true),
        ]
        return converter
    }

    @Test("割り当てたキーで次の文節へ移る(既定の → の代わりに l)")
    func customBinding() {
        var settings = DefaultSettings.settings
        settings.keymap.entries.append(KeymapEntry(.converting, KeyStroke(.character("l"), control: true), .nextSegment))
        let harness = Harness(converter: converter(), settings: settings)
        harness.type("kyouhaii")
        harness.press(.space)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 0)
        harness.press(.character("l"), .control)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 1)
    }

    @Test("R-17: ⌥ とホームポジションのキーで，その位置の文節へ移る．文節の無い位置のキーは何もしない．分岐図に移るキーの名前を出す")
    func jumpToSegment() {
        let harness = Harness(converter: converter())
        harness.type("kyouhaii")
        harness.press(.space)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 0)
        #expect(harness.lattice?.columns.map(\.jumpKey) == ["⌥A", "⌥S"])
        harness.press(.character("s"), .option)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 1)
        harness.press(.character("f"), .option)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 1)
        harness.press(.character("a"), .option)
        #expect(harness.lattice?.columns.firstIndex(where: \.isFocused) == 0)
        // 上の枝の文字種には，選んでいる文節だけをその文字種にするキーの名前を出す
        #expect(harness.lattice?.columns.first?.variantKeys.prefix(3) == ["F6", "F7", "F8"])
    }

    @Test("R-17: 分岐図のキーの案内は，既定では修飾キーを押し続けているあいだだけ出す．常に表示する設定なら，いつも出す")
    func hintsOnHold() {
        let harness = Harness(converter: converter())
        harness.type("kyouhaii")
        harness.press(.space)
        #expect(harness.lattice?.hintsOnHold == true)
        var settings = DefaultSettings.settings
        settings.alwaysShowsBranchHints = true
        let always = Harness(converter: converter(), settings: settings)
        always.type("kyouhaii")
        always.press(.space)
        #expect(always.lattice?.hintsOnHold == false)
    }

    @Test("R-17: 分岐図は変換を始めるたびに別の番号を持ち，同じ変換のあいだは変わらない(描く側が小さくなった枝を保つのをやめる目印)")
    func conversionIDChangesOnRestart() {
        let harness = Harness(converter: converter())
        harness.type("kyouhaii")
        harness.press(.space)
        let first = harness.lattice?.conversionID
        #expect((first ?? 0) > 0)
        // 同じ変換の中で文節や候補を移っても変わらない
        harness.press(.right)
        #expect(harness.lattice?.conversionID == first)
        // 読みに戻して変換し直すと，始め直したので別の番号になる
        harness.press(.escape)
        harness.press(.space)
        let second = harness.lattice?.conversionID
        #expect((second ?? 0) > (first ?? 0))
    }

    @Test("R-08: 選んでいる候補に同音異義語があれば使い分けを添え，設定で切れる")
    func homophoneNote() {
        let converter = FakeConverter(["とった": [("撮った", nil), ("取った", nil)]])
        let harness = Harness(converter: converter)
        harness.type("totta")
        harness.press(.space)
        #expect(harness.lattice?.columns.first?.homophone?.word == "撮る")
        #expect(harness.lattice?.columns.first?.usageNote == nil)
        var off = DefaultSettings.settings
        off.homophoneNotes = false
        let quiet = Harness(converter: converter, settings: off)
        quiet.type("totta")
        quiet.press(.space)
        #expect(quiet.lattice?.columns.first?.homophone == nil)
    }

    @Test("R-08: 語の意味は，設定に合わせて意味の数・品詞・使い方の例・ほかの語を絞り，出す位置をウィンドウに載せる",
          arguments: [CandidatePresentation.automatic, .segmentList])
    func meaningSettings(presentation: CandidatePresentation) {
        let converter = FakeConverter(["とった": [("撮った", nil), ("取った", nil)]])
        let dictionary = UsageDictionary(text: """
            とる\t撮る\t五段・ラ行\t1. 写真を写す。「写真を撮る」\\n2. 映画を撮影する。「映画を撮る」\\n3. 録音する。\t動詞
            とる\t取る\t五段・ラ行\t手に持つ。\t動詞
            """)
        func note(_ change: (inout Settings) -> Void) -> (HomophoneNote?, MeaningPlacement?) {
            var settings = DefaultSettings.settings
            settings.candidatePresentation = presentation
            change(&settings)
            let harness = Harness(converter: converter, settings: settings, usageDictionary: dictionary)
            harness.type("totta")
            harness.press(.space)
            if presentation == .segmentList { return (harness.panel?.homophone, harness.panel?.meaningPlacement) }
            return (harness.lattice?.columns.first(where: \.isFocused)?.homophone, harness.lattice?.meaningPlacement)
        }
        let full = note { _ in }
        #expect(full.0 == HomophoneNote(word: "撮る", partOfSpeech: .verb, senses: [
            .init(meaning: "写真を写す", example: "写真を撮る"), .init(meaning: "映画を撮影する", example: "映画を撮る"), .init(meaning: "録音する"),
        ], others: ["取る"]))
        #expect(full.1 == .side)
        let trimmed = note {
            $0.meaningSenseLimit = 1
            $0.showsPartOfSpeech = false
            $0.showsUsageExamples = false
            $0.showsHomophones = false
            $0.meaningPlacement = .below
        }
        #expect(trimmed.0 == HomophoneNote(word: "撮る", meaning: "写真を写す", others: []))
        #expect(trimmed.1 == .below)
    }

    @Test("上の枝にあるひらがな・カタカナは，下の枝に重ねて出さない")
    func noDuplicateVariants() {
        let converter = FakeConverter(["らいぶ": [("ライブ", nil), ("らいぶ", nil), ("来部", nil)]])
        let harness = Harness(converter: converter)
        harness.type("raibu")
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.alternatives == ["ライブ", "来部"])
        #expect(column?.variants.contains("らいぶ") == true)
    }

    @Test("足元に，文節を 1 文字短く・長くしたらどうなるかを出す．候補を選んでも文節の長さは変わらない")
    func resizePreview() {
        let harness = Harness(converter: converter())
        harness.type("kyouhaii")
        harness.press(.space)
        harness.press(.left)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.text == "今日は")
        #expect(column?.longer != nil)
        #expect(column?.shorter != nil)
        let count = harness.lattice?.columns.count
        harness.press(.down)
        harness.press(.down)
        #expect(harness.lattice?.columns.count == count)
    }
}

@MainActor
@Suite("増やした設定")
struct ExtraSettingsTests {
    @Test("IME を使わないアプリでは，日本語のモードでも英字のままアプリに渡す")
    func directProfile() {
        let harness = Harness(converter: FakeConverter(["か": [("蚊", nil)]]))
        harness.context = InputContext(profile: .direct)
        harness.press(.character("k"))
        #expect(harness.lastResult.handled == false)
        #expect(harness.marked.isEmpty)
    }

    @Test("Shift で英字を打ち始めたら，Space まで英字のまま入れる(設定)")
    func shiftStartsAlphabet() {
        var settings = DefaultSettings.settings
        settings.shiftStartsAlphabet = true
        let harness = Harness(settings: settings)
        harness.type("Python")
        #expect(harness.marked.text == "Python")
    }

    @Test("Shift で始めた英字の中の「-」は英字のまま．英字を Backspace で消し切ったら，続けて打つキーはローマ字にする")
    func shiftAlphabetHyphenAndBackspace() {
        var settings = DefaultSettings.settings
        settings.shiftStartsAlphabet = true
        let wifi = Harness(settings: settings)
        wifi.type("Wi-Fi")
        #expect(wifi.marked.text == "Wi-Fi")

        let erased = Harness(settings: settings)
        erased.type("aT")
        erased.press(.backspace)
        erased.type("ka")
        #expect(erased.marked.text == "あか")
    }

    @Test("Shift で打った英字を全角にする(設定)")
    func fullwidthAlphabet() {
        var settings = DefaultSettings.settings
        settings.alphabetWidth = .fullwidth
        let harness = Harness(settings: settings)
        harness.type("A")
        #expect(harness.marked.text == "Ａ")
    }

    @Test("分岐図の候補の数を設定で変える")
    func branchCandidates() {
        var settings = DefaultSettings.settings
        settings.branchCandidatesPerPage = 3
        let converter = FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil), ("帰社", nil), ("貴社", nil), ("喜捨", nil)]])
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kisya")
        harness.press(.space)
        #expect(harness.lattice?.columns.first(where: \.isFocused)?.alternatives.count == 3)
    }

    @Test("ターミナルでコマンドを英字で入れる設定を切ると，行の頭も日本語にする")
    func terminalCommandsOff() {
        var settings = DefaultSettings.settings
        settings.terminalCommands = false
        let harness = Harness(converter: FakeConverter(["ls": [("ls", nil)]]), settings: settings)
        harness.context = InputContext(profile: .terminal)
        harness.type("ls")
        harness.press(.space)
        #expect(harness.committed.isEmpty)
    }
}

@MainActor
@Suite("日本語の打ち間違い")
struct ReadingCorrectionScenarioTests {
    private func typed(_ keys: String, corrections: [ReadingCorrection]) -> (InputSession, () -> (marked: String, note: String?)) {
        let converter = FakeConverter()
        converter.corrections[keys] = corrections
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings())
        var marked = ""
        var note: String?
        let record = { (actions: [ClientAction]) in
            for action in actions {
                if case .setMarkedText(let text) = action { marked = text.text }
                if case .showLattice(let panel) = action { note = panel.note?.text }
            }
        }
        for key in keys { record(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) }
        return (session, { (marked, note) })
    }

    @Test("Space で変換するとき，十分にもっともらしい読みに直し，Esc で打ったままに戻す")
    func correctAndUndo() {
        let (session, state) = typed("you", corrections: [
            ReadingCorrection(keys: "yoi", reading: "ヨイ", score: -1, cost: 1),
            ReadingCorrection(keys: "you", reading: "ヨウ", score: -40, cost: 0),
        ])
        #expect(state().marked == "よう")
        var marked = ""
        var note: String?
        for action in session.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .setMarkedText(let text) = action { marked = text.text }
            if case .showLattice(let panel) = action { note = panel.note?.text }
        }
        #expect(marked == "よい")
        #expect(note != nil)
        for action in session.handle(KeyEvent(.escape), context: InputContext()).actions {
            if case .setMarkedText(let text) = action { marked = text.text }
        }
        #expect(marked == "よう")
    }

    @Test("ライブ変換で打鍵が止まったら直して点線で見せ，案内を出す．続けて打ったキーは直した読みに続け，Esc で打ったままに戻す")
    func liveCorrection() {
        let converter = FakeConverter()
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("youdesu")
        #expect(harness.marked.text == "ようです")
        harness.settle()
        #expect(harness.marked.text == "よいです")
        #expect(harness.marked.segments.contains { $0.style == .correction })
        #expect(harness.note?.contains("ようです") == true)
        harness.type("ne")
        #expect(harness.marked.text == "よいですね")
        harness.press(.escape)
        #expect(harness.marked.text == "ようですね")
        // 戻したキーのあいだは，止まっても直し直さない
        harness.settle()
        #expect(harness.marked.text == "ようですね")
    }

    /// 「youdesune」を「よいですね」に直す変換器
    private func rejectableConverter() -> FakeConverter {
        let converter = FakeConverter()
        converter.corrections["youdesune"] = [
            ReadingCorrection(keys: "yoidesune", reading: "ヨイデスネ", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesune", reading: "ヨウデスネ", score: -40, cost: 0),
        ]
        converter.words["ようですね"] = [
            Candidate.Word(text: "様", readingCount: 2), Candidate.Word(text: "です", readingCount: 2, startsWithPredicate: true),
            Candidate.Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        return converter
    }

    @Test("自動修正のキャンセルを学習がオフなら，直しを Esc で戻してそのまま確定しても覚えず，次に打ったときもまた直す")
    func rejectedCorrectionNotRememberedWhenOff() {
        var settings = DefaultSettings.settings
        settings.remembersRejectedCorrections = false
        let harness = Harness(converter: rejectableConverter(), settings: settings, remembersRejections: true)
        harness.type("youdesune")
        harness.settle()
        #expect(harness.marked.text == "よいですね")
        harness.press(.escape)
        #expect(harness.marked.text == "ようですね")
        #expect(harness.settings.current.correction.exceptions.isEmpty)
        #expect(harness.note == nil)
        harness.press(.enter)
        harness.type("youdesune")
        harness.settle()
        #expect(harness.marked.text == "よいですね")
    }

    @Test("既定では，直しを Esc で戻して消すか打ち直したときは覚えない．打ち間違いだったため")
    func erasedCorrectionNotRemembered() {
        let harness = Harness(converter: rejectableConverter(), remembersRejections: true)
        #expect(harness.settings.current.remembersRejectedCorrections)
        harness.type("youdesune")
        harness.settle()
        harness.press(.escape)
        #expect(harness.marked.text == "ようですね")
        // もう一度の Esc で全部消す
        harness.press(.escape)
        #expect(harness.marked == .empty)
        harness.type("ka")
        harness.press(.enter)
        #expect(harness.settings.current.correction.exceptions.isEmpty)
        // 戻してから Backspace で消して打ち直す
        harness.type("youdesune")
        harness.settle()
        harness.press(.escape)
        for _ in 0..<5 { harness.press(.backspace) }
        harness.type("ka")
        harness.press(.enter)
        #expect(harness.settings.current.correction.exceptions.isEmpty)
        #expect(harness.note == nil)
    }

    @Test("既定では，直しを Esc で戻してそのまま確定すると，直された文節を直さない語句に覚えて案内し，次からは同じ語句を直さない")
    func rememberRejectedCorrection() {
        let harness = Harness(converter: rejectableConverter(), remembersRejections: true)
        harness.type("youdesune")
        harness.settle()
        #expect(harness.marked.text == "よいですね")
        harness.press(.escape)
        #expect(harness.marked.text == "ようですね")
        #expect(harness.settings.current.correction.exceptions.isEmpty && harness.note == nil)
        harness.press(.enter)
        let remembered = harness.settings.current.correction.exceptions
        #expect(remembered.count == 1)
        #expect(remembered.allSatisfy { "ようですね".contains($0) && $0.count >= DefaultSettings.minimumRememberedPhraseLength })
        #expect(harness.note == "「\(remembered.first ?? "")」は今後修正しません")
        // 同じ語句を打っても，もう直さない
        harness.type("youdesune")
        harness.settle()
        #expect(harness.marked.text == "ようですね")
    }

    @Test("R-02: 直したあとに分岐図を開くと，直した文節の 2 番目に打ったままの候補を出す")
    func typedAlternativeInLattice() {
        let converter = FakeConverter(["きょうはよいです": [("今日は良いです", nil)], "よいです": [("良いです", nil)], "ようです": [("様です", nil)]])
        converter.words["きょうはよいです"] = [
            Candidate.Word(text: "今日", readingCount: 3), Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "良いです", readingCount: 4),
        ]
        converter.corrections["kyouhayoudesu"] = [
            ReadingCorrection(keys: "kyouhayoidesu", reading: "キョウハヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "kyouhayoudesu", reading: "キョウハヨウデス", score: -40, cost: 0),
        ]
        // 自動では，打ち間違いを直した文節を最初に選ぶ
        var settings = DefaultSettings.settings
        settings.initialFocus = .automatic
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyouhayoudesu")
        harness.settle()
        harness.press(.space)
        let focused = harness.lattice?.columns.first(where: \.isFocused)
        #expect(focused?.text == "良いです")
        #expect(focused?.alternatives.prefix(3) == ["良いです", "様です", "ようです"])
    }

    @Test("ライブ変換がオフでも，打鍵が止まったら打ち間違いを見直して直す")
    func reviewWithoutLiveConversion() {
        let converter = FakeConverter(["ようです": [("様です", nil)], "よいです": [("良いです", nil)]])
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = Harness(converter: converter, settings: settings)
        harness.type("youdesu")
        harness.settle()
        #expect(harness.marked.text == "よいです")
    }

    @Test("訂正を別のところで求めるとき，求め終わる前に Space を押すとすぐ変換を出し，あとから届いた訂正で直す")
    func conversionCorrectsLater() {
        struct Service: TypoCorrecting {
            func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]] { [:] }
        }
        let converter = FakeConverter(["ようです": [("様です", nil)], "よいです": [("良いです", nil)]])
        converter.scores = ["ようです": -40, "よいです": -10]
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), typoService: Service())
        for key in "youdesu" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        let corrections = ["youdesu": [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]]
        let marked = { (actions: [ClientAction]) in actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last }
        let first = session.handle(KeyEvent(.space), context: InputContext())
        // 訂正を待たずに変換を出し，訂正を裏で求めるよう頼む
        #expect(marked(first.actions) == "様です")
        #expect(first.actions.contains(.awaitCorrections))
        #expect(session.lateCorrectionRequest?.keys.contains("youdesu") == true)
        #expect(marked(session.applyLateCorrections(corrections, context: InputContext())) == "良いです")
        // 2 度目は何もしない
        #expect(session.applyLateCorrections(corrections, context: InputContext()).isEmpty)
        // 変換したあとに次のキーが来たら，あとから届いた訂正では直さない
        let other = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), typoService: Service())
        for key in "youdesu" { _ = other.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = other.handle(KeyEvent(.space), context: InputContext())
        _ = other.handle(KeyEvent(.down), context: InputContext())
        #expect(other.applyLateCorrections(corrections, context: InputContext()).isEmpty)
        // 訂正で何も変わらないときは変換を出し直さない
        let same = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), typoService: Service())
        for key in "youdesu" { _ = same.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = same.handle(KeyEvent(.space), context: InputContext())
        #expect(same.applyLateCorrections(["youdesu": []], context: InputContext()).isEmpty)
    }

    @Test("訂正を別のところで求めるとき，打鍵が止まる前から，止まったときに求めるのと同じ並びを前もって求められる")
    func prefetchRequestMatchesReview() {
        struct Service: TypoCorrecting {
            func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]] { [:] }
        }
        let converter = FakeConverter(["ほんおよんでください": [("本お読んでください", nil)]])
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), typoService: Service())
        for key in "honnoyondekudasai" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(session.correctionRequest == nil)
        let prefetch = session.prefetchRequest
        #expect(prefetch != nil)
        _ = session.settle(context: InputContext())
        let review = session.correctionRequest
        #expect(prefetch?.keys == review?.keys)
        #expect(prefetch?.leftContext == review?.leftContext)
        // 打ち間違いの補正がオフなら前もって求めない
        var settings = DefaultSettings.settings
        settings.typoCorrection = .off
        let off = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(settings), typoService: Service())
        for key in "honnoyondekudasai" { _ = off.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(off.prefetchRequest == nil)
    }

    @Test("綴りを直した英単語のあとに日本語が続き，日本語の打ち間違いとして直せるなら日本語に譲る(tkitou → 英単語の kit ではなく 適当)")
    func englishMisspellingYieldsToJapanese() {
        let converter = FakeConverter(["てきとう": [("適当", nil)]])
        converter.corrections["tkitou"] = [
            ReadingCorrection(keys: "tekitou", reading: "テキトウ", score: -1, cost: 1.5),
            ReadingCorrection(keys: "tkitou", reading: "tキトウ", score: -40, cost: 0),
        ]
        let lexicon = FakeLexicon(suggestions: ["tkitou": ["bitou"]])
        let harness = Harness(converter: converter, lexicon: lexicon)
        harness.type("tkitou")
        harness.settle()
        #expect(harness.marked.text == "適当")
        // 日本語として直せないときは英単語の補正のまま
        let english = Harness(converter: FakeConverter(), lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]))
        english.type("pthon")
        #expect(english.marked.text == "python")
    }

    /// 「kyounotenkihayoudesune」を「今日の天気は良いですね」に直す(言語モデルの点の差 gain が 30 なら直す，9.5 なら「もしかして」)．
    /// 候補は本物のエンジンと同じく語の並びを持つ
    private func sentenceHarness(gain: Double = 30, settings: Settings = DefaultSettings.settings) -> Harness {
        let converter = FakeConverter([
            "きょうのてんきはよいですね": [("今日の天気は良いですね", nil)],
            "きょうのてんきはようですね": [("今日の天気は様ですね", nil)],
            "ようですね": [("様ですね", nil)],
            "よいですね": [("良いですね", nil)],
        ])
        let words = [
            Candidate.Word(text: "今日", readingCount: 3, startsWithNoun: true),
            Candidate.Word(text: "の", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "天気", readingCount: 3, startsWithNoun: true),
            Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "良い", readingCount: 2),
            Candidate.Word(text: "です", readingCount: 2),
            Candidate.Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        converter.candidateWords["今日の天気は良いですね"] = words
        converter.words["きょうのてんきはよいですね"] = words
        converter.corrections["kyounotenkihayoudesune"] = [
            ReadingCorrection(keys: "kyounotenkihayoidesune", reading: "キョウノテンキハヨイデスネ", score: -9 + gain - 2.5, cost: 2.5),
            ReadingCorrection(keys: "kyounotenkihayoudesune", reading: "キョウノテンキハヨウデスネ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyounotenkihayoudesune")
        harness.settle()
        return harness
    }

    @Test("R-02: ライブ変換で打ち間違いを直したら，直した語句だけを点線の下線にする(文全体にしない)")
    func correctedWordOnlyInLiveConversion() {
        let harness = sentenceHarness()
        #expect(harness.marked.segments == [
            .init("今日の天気は", style: .converted), .init("良い", style: .correction), .init("ですね", style: .converted),
        ])
        // 候補が語の並びを持たず対応が取れないときは，文全体を点線にする
        let converter = FakeConverter(["よいです": [("良いです", nil)]])
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]
        let unknown = Harness(converter: converter)
        unknown.type("youdesu")
        unknown.settle()
        #expect(unknown.marked.segments == [.init("良いです", style: .correction)])
        // 変換できずかなのまま見せるときは，かなと 1 文字ずつ対応する
        let kana = correctingHarness()
        #expect(kana.marked.segments == [.init("よ", style: .converted), .init("い", style: .correction), .init("です", style: .converted)])
    }

    @Test("R-02: ライブ変換がオフでも，直したかなだけを点線の下線にする")
    func correctedKanaWithoutLiveConversion() {
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        let harness = sentenceHarness(settings: settings)
        #expect(harness.marked.segments == [
            .init("きょうのてんきはよ", style: .reading), .init("い", style: .correction), .init("ですね", style: .reading),
        ])
    }

    @Test("R-02: 分岐図では，直した語句を含む文節に補正の印を付け，打ったままの候補を選んだら外す")
    func correctedSegmentInLattice() {
        var settings = DefaultSettings.settings
        settings.initialFocus = .automatic
        let harness = sentenceHarness(settings: settings)
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["今日の", "天気は", "良いですね"])
        #expect(harness.lattice?.columns.map(\.isCorrected) == [false, false, true])
        // 注目を外すと，入力中の文字でもその文節が点線になる
        harness.press(.left)
        #expect(harness.marked.segments.map(\.style) == [.converted, .focused, .correction])
        // 打ったままの候補を選んだ文節は，もう直していない
        harness.press(.right)
        harness.press(.down)
        #expect(harness.lattice?.columns.last?.text == "様ですね")
        #expect(harness.lattice?.columns.last?.isCorrected == false)
    }

    @Test("R-02: 一覧では，候補の中の直した語句の位置を渡す(補正の下線を引く)")
    func correctedRangeInList() {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = sentenceHarness(settings: settings)
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == "今日の天気は良いですね")
        #expect(harness.panel?.entries.first?.corrected == 6..<8)
    }

    @Test("R-02: 「もしかして」の案内には，直す語句を含む文節だけを出す")
    func suggestionShowsCorrectedPhrase() {
        let harness = sentenceHarness(gain: 9.5)
        #expect(harness.note?.contains("もしかして「良いですね」") == true)
    }

    /// 「youdesu」を「yoidesu」に直す変換器(言語モデルの点の差 gain が 30 なら直す，9.5 なら「もしかして」)
    private func correctingHarness(gain: Double = 30) -> Harness {
        let converter = FakeConverter()
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -9 + gain - 2.5, cost: 2.5),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("youdesu")
        harness.settle()
        return harness
    }

    /// 「ubuntu」を「うぶんと」に直す変換．直した読みは「宇文｜都」の 2 文節，打ったままの読みは「ウブンツ」の 1 語
    private func typedWordHarness(settings: Settings = DefaultSettings.settings) -> Harness {
        let converter = FakeConverter([
            "うぶんと": [("宇文都", nil), ("ウブント", nil)],
            "うぶん": [("宇文", nil)],
            "と": [("都", nil), ("と", nil)],
            "うぶんつ": [("ウブンツ", nil), ("Ubuntu", nil), ("宇文つ", nil), ("宇文津", nil)],
        ])
        let corrected = [Candidate.Word(text: "宇文", readingCount: 3, startsWithNoun: true), Candidate.Word(text: "都", readingCount: 1, startsWithNoun: true)]
        converter.candidateWords["宇文都"] = corrected
        converter.words["うぶんと"] = corrected
        converter.words["うぶんつ"] = [Candidate.Word(text: "ウブンツ", readingCount: 4, startsWithNoun: true)]
        converter.corrections["ubuntu"] = [
            ReadingCorrection(keys: "ubunto", reading: "ウブント", score: 20, cost: 2.5),
            ReadingCorrection(keys: "ubuntu", reading: "ウブンツ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter, settings: settings)
        harness.type("ubuntu")
        harness.settle()
        return harness
    }

    @Test("R-02: 直したあとの分岐図でも，打ったままの読みの語全体の候補を選べる．上位は直した候補のすぐ後ろに並べる")
    func typedWordInLattice() {
        let harness = typedWordHarness()
        #expect(harness.marked.segments.contains { $0.style == .correction })
        harness.press(.space)
        // 直した「と」だけでなく，打ったままの読みの語(うぶんつ)全体を 1 つの文節にする
        #expect(harness.lattice?.columns.count == 1)
        #expect(harness.lattice?.columns.first?.alternatives.prefix(3) == ["宇文都", "ウブンツ", "Ubuntu"])
        #expect(harness.lattice?.columns.first?.alternativeNotes.prefix(3) == [nil, "入力のまま", "入力のまま"])
    }

    @Test("R-02: 直したあとの一覧でも，打ったままの読みの候補をすべて選べる．上位は直した候補のすぐ後ろ，残りは末尾")
    func typedCandidatesInList() {
        let harness = typedWordHarness(settings: .listPresentation)
        harness.press(.space)
        #expect(harness.panel?.entries.map(\.text) == ["宇文都", "ウブンツ", "Ubuntu", "ウブント", "宇文つ", "宇文津"])
        #expect(harness.panel?.entries.map(\.annotation) == [nil, "入力のまま", "入力のまま", nil, "入力のまま", "入力のまま"])
        harness.type("3")
        #expect(harness.committed == "Ubuntu")
    }

    @Test("R-02: 直したあとの入力中の候補にも，打ったままの読みの候補を出す")
    func typedCandidatesInSuggestions() {
        var settings = DefaultSettings.settings
        settings.suggestionDisplay = .always
        let harness = typedWordHarness(settings: settings)
        harness.press(.down)
        #expect(harness.panel?.entries.map(\.text).prefix(4) == ["宇文都", "ウブンツ", "Ubuntu", "ウブント"])
        #expect(harness.panel?.entries[1].annotation == "入力のまま")
    }

    @Test("R-02: 直したあとの Enter は直した文を確定する")
    func commitCorrected() {
        let harness = correctingHarness()
        harness.press(.enter)
        #expect(harness.committed == "よいです")
    }

    @Test("R-02: 案内は見直した直後だけ出し，次のキーで消す．点線の下線は残る")
    func noteDisappearsOnNextKey() {
        let harness = correctingHarness()
        #expect(harness.note != nil)
        harness.type("n")
        #expect(harness.note == nil)
        #expect(harness.marked.segments.contains { $0.style == .correction })
    }

    @Test("R-02: 直したあとに数字を打つと，直したものを受け入れたことにする(Esc で全部消える取りこぼしをしない)")
    func literalAcceptsCorrection() {
        let harness = correctingHarness()
        harness.type("1")
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
        // 2 回目の Esc ではなく 1 回目で消えるのは，受け入れたあとの Esc がふつうの取り消しだから．読みは打ったままに戻らない
        #expect(harness.committed.isEmpty)
    }

    @Test("R-02: 直したあとに「'」を打っても，Esc で読みが全部消えない")
    func apostropheAfterCorrection() {
        let harness = correctingHarness()
        harness.type("n'")
        #expect(!harness.marked.segments.contains { $0.style == .correction })
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
    }

    @Test("R-02: 直したあとの Backspace で直した部分まで消すと，そこからは直していない読みとして扱う")
    func backspaceIntoCorrection() {
        let harness = correctingHarness()
        harness.press(.backspace)
        #expect(!harness.marked.segments.contains { $0.style == .correction })
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
    }

    @Test("R-02: Esc で「もしかして」を取り下げると，同じキーのあいだは示し直さない")
    func dismissSuggestion() {
        let harness = correctingHarness(gain: 9.5)
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.escape)
        #expect(harness.marked.text == "ようです")
        harness.settle()
        #expect(harness.note == nil)
    }

    @Test("R-07: ターミナルの行の頭では打ち間違いを見直さない")
    func noReviewAtTerminalLineStart() {
        let converter = FakeConverter()
        converter.corrections["youdesu"] = [ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1)]
        let harness = Harness(converter: converter)
        harness.context = InputContext(profile: .terminal)
        harness.type("youdesu")
        harness.settle()
        #expect(harness.marked.text == "ようです")
    }

    @Test("R-02: 訂正を別のところで求めるときは，求め終わるまで見直さず(入力を待たせない)，受け取ったら直す")
    func providedCorrections() {
        struct NoService: TypoCorrecting {
            func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]] { [:] }
        }
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(), typoService: NoService())
        var marked = ""
        let apply = { (actions: [ClientAction]) in for case .setMarkedText(let text) in actions { marked = text.text } }
        for key in "youdesu" { apply(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) }
        apply(session.settle(context: InputContext()))
        let request = session.correctionRequest
        #expect(request?.keys.first == "youdesu")
        apply(session.review(context: InputContext()))
        #expect(marked == "ようです")
        session.provideCorrections(["youdesu": [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -40, cost: 0),
        ]])
        #expect(session.correctionRequest == nil)
        apply(session.review(context: InputContext()))
        #expect(marked == "よいです")
    }

    @Test("R-02: 「もしかして」のとき分岐図を開くと，その文節に直した候補を「修正」の印付きで出し，選べばその文節だけ直る")
    func suggestionInLattice() {
        let converter = FakeConverter(["きょうはようです": [("今日は様です", nil)], "ようです": [("様です", nil)], "よいです": [("良いです", nil)]])
        converter.words["きょうはようです"] = [
            Candidate.Word(text: "今日", readingCount: 3), Candidate.Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "様です", readingCount: 4),
        ]
        converter.corrections["kyouhayoudesu"] = [
            ReadingCorrection(keys: "kyouhayoidesu", reading: "キョウハヨイデス", score: -2, cost: 2.5),
            ReadingCorrection(keys: "kyouhayoudesu", reading: "キョウハヨウデス", score: -9, cost: 0),
        ]
        var settings = DefaultSettings.settings
        settings.initialFocus = .end
        let harness = Harness(converter: converter, settings: settings)
        harness.type("kyouhayoudesu")
        harness.settle()
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.text == "様です")
        #expect(column?.alternatives.prefix(2) == ["様です", "良いです"])
        #expect(column?.alternativeNotes.prefix(2) == [nil, "修正"])
        harness.press(.character("2"))
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("良いです"))
    }

    @Test("R-02: 「もしかして」の候補は，直した読みの文節で足す．打ったままの文節が違う所で切れていても，選べば正しく直る(つつ｜他魚が → 釣った魚が)")
    func suggestionAcrossClauses() {
        let converter = FakeConverter(["つつたさかなが": [("つつ他魚が", nil)], "つつ": [("つつ", nil)], "たさかなが": [("他魚が", nil)], "つっ": [("突っ", nil)],
                                       "つったさかなが": [("釣った魚が", nil)]])
        converter.words["つつたさかなが"] = [
            Candidate.Word(text: "つつ", readingCount: 2, startsWithNoun: true), Candidate.Word(text: "他魚", readingCount: 4, startsWithNoun: true),
            Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        converter.words["つったさかなが"] = [
            Candidate.Word(text: "釣っ", readingCount: 2, startsWithPredicate: true), Candidate.Word(text: "た", readingCount: 1, startsWithParticle: true),
            Candidate.Word(text: "魚", readingCount: 3, startsWithNoun: true), Candidate.Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        converter.corrections["tututasakanaga"] = [
            ReadingCorrection(keys: "tuttasakanaga", reading: "ツッタサカナガ", score: 1, cost: 2.5),
            ReadingCorrection(keys: "tututasakanaga", reading: "ツツタサカナガ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("tututasakanaga")
        harness.settle()
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.alternatives.contains("釣った魚が") == true)
        #expect(column?.alternatives.contains("突っ") == false)
    }

    @Test("差が中くらいなら直さずに「もしかして」と示し，Tab で直す")
    func suggestion() {
        let converter = FakeConverter()
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -2, cost: 2.5),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -9, cost: 0),
        ]
        let harness = Harness(converter: converter)
        harness.type("youdesu")
        harness.settle()
        #expect(harness.marked.text == "ようです")
        #expect(harness.note?.contains("よいです") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "よいです")
        harness.press(.escape)
        #expect(harness.marked.text == "ようです")
    }

    @Test("同じキーを続けて 2 回打った誤りは，1 回にした並びも見直して直す")
    func repeatedKey() {
        let converter = FakeConverter()
        converter.corrections["koonnnichiha"] = [ReadingCorrection(keys: "koonnnichiha", reading: "コオンニチハ", score: -30, cost: 0)]
        converter.corrections["konnnichiha"] = [ReadingCorrection(keys: "konnnichiha", reading: "コンニチハ", score: 0, cost: 0)]
        let harness = Harness(converter: converter)
        harness.type("koonnnichiha")
        harness.settle()
        #expect(harness.marked.text == "こんにちは")
    }

    @Test("差が小さければ直さない")
    func smallMargin() {
        let (session, _) = typed("you", corrections: [
            ReadingCorrection(keys: "yoi", reading: "ヨイ", score: -8, cost: 2),
            ReadingCorrection(keys: "you", reading: "ヨウ", score: -9, cost: 0),
        ])
        var marked = ""
        for action in session.handle(KeyEvent(.space), context: InputContext()).actions {
            if case .setMarkedText(let text) = action { marked = text.text }
        }
        #expect(marked == "よう")
    }
}

@MainActor
@Suite("ライブ変換の時機")
struct LiveConversionTimingTests {
    private func session() -> (InputSession, FakeConverter) {
        let converter = FakeConverter([
            "らい": [("雷", nil)],
            "らいぶ": [("ライブ", nil)],
            "きょうはらい": [("今日は雷", nil)],
            "きょうはらいぶ": [("今日はライブ", nil)],
            "きょうはらいぶかい": [("今日はライブ会", nil)],
            "きょうはら": [("今日は羅", nil)],
            "きょうはらく": [("今日は楽", nil)],
        ])
        converter.trailingWords["雷"] = .init(readingCount: 2, textCount: 1)
        converter.trailingWords["今日は雷"] = .init(readingCount: 2, textCount: 1)
        converter.trailingWords["今日はライブ"] = .init(readingCount: 3, textCount: 3)
        converter.trailingWords["今日はライブ会"] = .init(readingCount: 2, textCount: 1)
        converter.trailingWords["今日は羅"] = .init(readingCount: 1, textCount: 1)
        converter.trailingWords["今日は楽"] = .init(readingCount: 2, textCount: 1)
        return (InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings()), converter)
    }

    private func marked(_ actions: [ClientAction]) -> String? {
        actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
    }

    @Test("打鍵が止まる前の表示だけを入力中として変換器に伝え，止まったときと Space では伝えない")
    func tellsTyping() {
        let (session, converter) = session()
        for key in "kyouharai" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(converter.requests.contains { $0.reading == "きょうはらい" && $0.typing })
        #expect(!converter.typing)
        let typed = converter.requests.count
        _ = session.settle(context: InputContext())
        #expect(converter.requests.dropFirst(typed).allSatisfy { !$0.typing })
        let settled = converter.requests.count
        _ = session.handle(KeyEvent(.space), context: InputContext())
        #expect(converter.requests.dropFirst(settled).allSatisfy { !$0.typing })
        #expect(!converter.typing)
    }

    @Test("打っている途中の短い語はかなのまま見せ，打鍵が止まったら変換して見せる")
    func holdsShortWord() {
        let (session, _) = session()
        var shown: String?
        for key in "kyouharai" { shown = marked(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) ?? shown }
        #expect(shown == "今日はらい")
        #expect(session.awaitsSettle)
        #expect(marked(session.settle(context: InputContext())) == "今日は雷")
        #expect(!session.awaitsSettle)
    }

    @Test("止まって変換して見せた文は，続けて打ってもかなに戻さない(打つたびにかなと漢字が入れ替わってちらつかない)")
    func keepsSettledConversionWhileTyping() {
        let (session, _) = session()
        for key in "kyouharai" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(marked(session.settle(context: InputContext())) == "今日は雷")
        // ローマ字を打ちかけても「今日はらいb」に戻さない
        let consonant = session.handle(KeyEvent(.character("b")), context: InputContext())
        #expect(consonant.actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } } == ["今日は雷b"])
        #expect(marked(session.handle(KeyEvent(.character("u")), context: InputContext()).actions) == "今日はライブ")
        // 確定はしない(組み立て中のまま)
        #expect(session.isComposing)
    }

    @Test("R-06: エディタとターミナルでも，止まって変換して見せた文は続けて打ってもかなに戻さず，続けて打った分だけを読みのまま足す")
    func keepsSettledConversionWhileTypingInTerminal() {
        for profile in [AppProfile.terminal, .programming] {
            let context = InputContext(profile: profile)
            let (session, _) = session()
            var shown: String?
            for key in "kyouharai" { shown = marked(session.handle(KeyEvent(.character(key)), context: context).actions) ?? shown }
            // 止まるまでは読みのまま
            #expect(shown == "きょうはらい")
            #expect(marked(session.settle(context: context)) == "今日は雷")
            // 続けて打っても「きょうはらいb」に戻さない．打った分は読みのまま
            #expect(marked(session.handle(KeyEvent(.character("b")), context: context).actions) == "今日は雷b")
            #expect(marked(session.handle(KeyEvent(.character("u")), context: context).actions) == "今日は雷ぶ")
            // 止まると全文を変換し直す
            #expect(marked(session.settle(context: context)) == "今日はライブ")
            // 止まったときの読みの中まで消したら，読みのままに戻す
            #expect(marked(session.handle(KeyEvent(.backspace), context: context).actions) == "きょうはらい")
            #expect(session.isComposing)
        }
    }

    /// 「kyouharai」と打って止まり(今日は雷)，続けて keys を打ったあとの組み立て中の文字
    private func typedAfterSettle(_ session: InputSession, _ keys: [KeyEvent]) -> String? {
        for key in "kyouharai" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = session.settle(context: InputContext())
        var shown: String?
        for key in keys { shown = marked(session.handle(key, context: InputContext()).actions) ?? shown }
        return shown
    }

    @Test("止まって変換した語を Backspace で消したときや，打ち直して読みが変わったときは，前の決まりどおり末尾の短い語をかなのまま見せる")
    func fallsBackWhenReadingChanges() {
        // Backspace で止まったときの読み(きょうはらい)の中に戻った
        let (deleted, _) = session()
        #expect(typedAfterSettle(deleted, [KeyEvent(.backspace)]) == "今日はら")
        // 打ち直して先頭の読みが止まったときと合わなくなった(きょうはらい → きょうはらく)
        let (retyped, _) = session()
        #expect(typedAfterSettle(retyped, [KeyEvent(.backspace), KeyEvent(.character("k")), KeyEvent(.character("u"))]) == "今日はらく")
    }

    @Test("止まったあとに打った語は止まるまでかなのまま見せ，次に止まったら変換して見せる")
    func settlesNewTail() {
        let (session, _) = session()
        let keys = "buka".map { KeyEvent(.character($0)) } + [KeyEvent(.character("i"))]
        #expect(typedAfterSettle(session, keys) == "今日はライブかい")
        #expect(session.awaitsSettle)
        #expect(marked(session.settle(context: InputContext())) == "今日はライブ会")
    }

    @Test("止まったあとに続けて打っても，Space の変換と Enter の確定は変わらない")
    func conversionUnchanged() {
        let (spaced, _) = session()
        _ = typedAfterSettle(spaced, [KeyEvent(.character("b")), KeyEvent(.character("u"))])
        #expect(marked(spaced.handle(KeyEvent(.space), context: InputContext()).actions) == "今日はライブ")
        let chosen = spaced.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }
        #expect(chosen == ["今日はライブ"])
        let (entered, _) = session()
        _ = typedAfterSettle(entered, [KeyEvent(.character("b")), KeyEvent(.character("u"))])
        let committed = entered.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }
        #expect(committed == ["今日はライブ"])
    }

    @Test("読みが短いあいだは，打鍵が止まるまでかなのまま")
    func shortReading() {
        let (session, _) = session()
        var shown: String?
        for key in "rai" { shown = marked(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) ?? shown }
        #expect(shown == "らい")
    }

    @Test("Enter では変換して確定する")
    func enterCommitsConversion() {
        let (session, _) = session()
        for key in "kyouharai" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        let committed = session.handle(KeyEvent(.enter), context: InputContext()).actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }
        #expect(committed == ["今日は雷"])
    }
}

@MainActor
@Suite("入力の設定")
struct InputSettingsScenarioTests {
    private func run(_ keys: [KeyEvent], settings: Settings, context: InputContext = InputContext()) -> (committed: String, marked: String, handled: Bool) {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        var committed = "", marked = "", handled = false
        for key in keys {
            let result = session.handle(key, context: context)
            handled = result.handled
            for action in result.actions {
                if case .commit(let text) = action { committed += text }
                if case .setMarkedText(let text) = action { marked = text.text }
            }
        }
        return (committed, marked, handled)
    }

    private func keys(_ text: String) -> [KeyEvent] { text.map { KeyEvent(.character($0)) } }

    @Test("空白は既定で半角(アプリに任せる)．全角の設定なら全角，Shift+Space で逆")
    func spaceWidth() {
        var settings = Settings()
        #expect(run([KeyEvent(.space)], settings: settings).handled == false)
        #expect(run([KeyEvent(.space, modifiers: .shift)], settings: settings).committed == "\u{3000}")
        settings.spaceWidth = .fullwidth
        #expect(run([KeyEvent(.space)], settings: settings).committed == "\u{3000}")
        #expect(run([KeyEvent(.space, modifiers: .shift)], settings: settings).handled == false)
    }

    @Test("数字を全角にする設定")
    func numberWidth() {
        var settings = Settings()
        settings.numberWidth = .fullwidth
        #expect(run(keys("3"), settings: settings).marked == "３")
    }

    @Test("句読点を打ったら確定する設定")
    func punctuationCommits() {
        var settings = Settings()
        settings.punctuationCommits = true
        #expect(run(keys("ka,"), settings: settings).committed == "か、")
    }

    @Test("番号キーで候補を選ばない設定")
    func numberKeySelection() {
        var settings = Settings()
        settings.numberKeySelection = false
        settings.candidatePresentation = .list
        let session = InputSession(converter: FakeConverter(["きしゃ": [("記者", nil), ("汽車", nil)]]), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        for key in keys("kisha") { _ = session.handle(key, context: InputContext()) }
        _ = session.handle(KeyEvent(.space), context: InputContext())
        let result = session.handle(KeyEvent(.character("2")), context: InputContext())
        // 番号では選ばず，選んでいた候補を確定して数字を打ち始める
        let committed = result.actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }
        #expect(committed == ["記者"])
    }

    @Test("モードの表示を切る設定")
    func modeIndicator() {
        var settings = Settings()
        settings.showsModeIndicator = false
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        let actions = session.handle(KeyEvent(.eisu), context: InputContext()).actions
        #expect(!actions.contains(.showModeIndicator(.direct)))
    }
}

@MainActor
@Suite("入力方式")
struct InputStyleScenarioTests {
    private func session(_ style: InputStyle, converter: FakeConverter = FakeConverter()) -> InputSession {
        var settings = Settings()
        settings.inputStyle = style
        return InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(settings))
    }

    private func actions(_ session: InputSession, _ events: [KeyEvent]) -> (committed: String, marked: String, panel: CandidatePanel?, handled: Bool) {
        var committed = "", marked = "", panel: CandidatePanel?, handled = false
        for event in events {
            let result = session.handle(event, context: InputContext())
            handled = result.handled
            for action in result.actions {
                switch action {
                case .commit(let text): committed += text
                case .setMarkedText(let text): marked = text.text
                case .showCandidates(let value): panel = value
                case .hideCandidates: panel = nil
                default: break
                }
            }
        }
        return (committed, marked, panel, handled)
    }

    @Test("かな入力: キーの刻印からかなを入れ，濁点を合わせる")
    func kana() {
        // 「t」は か，「@」は 濁点，「e」は い
        let events = [KeyEvent(.character("t"), keyLabel: "t"), KeyEvent(.character("@"), keyLabel: "@"), KeyEvent(.character("e"), keyLabel: "e")]
        #expect(actions(session(.kana), events).marked == "がい")
    }

    @Test("EN 入力: 英字のまま見せ，ローマ字として読めれば日本語の候補を添え，Tab で日本語にする")
    func englishTab() {
        let converter = FakeConverter(["こんにちは": [("こんにちは", nil)]])
        let session = session(.english, converter: converter)
        let typed = actions(session, "konnnitiha".map { KeyEvent(.character($0)) })
        #expect(typed.marked == "konnnitiha")
        #expect(typed.panel?.entries.first?.text == "こんにちは")
        // Tab では確定せず分岐図を開き，Enter で確定する
        let opened = actions(session, [KeyEvent(.tab)])
        #expect(opened.committed.isEmpty)
        #expect(opened.marked == "こんにちは")
        #expect(actions(session, [KeyEvent(.enter)]).committed == "こんにちは")
    }

    @Test("EN 入力: Tab で開いた分岐図で Esc を押すと英字に戻る")
    func englishTabEscape() {
        let converter = FakeConverter(["こんにちは": [("こんにちは", nil)]])
        let session = session(.english, converter: converter)
        _ = actions(session, "konnnitiha".map { KeyEvent(.character($0)) })
        _ = actions(session, [KeyEvent(.tab)])
        #expect(actions(session, [KeyEvent(.escape)]).marked == "konnnitiha")
    }

    @Test("EN 入力: 語の途中の「-」は伸ばし棒として読み，英字のまま確定すれば「-」のまま")
    func englishLongVowel() {
        let converter = FakeConverter(["らーめん": [("ラーメン", nil)]])
        let session = session(.english, converter: converter)
        let typed = actions(session, "ra-men".map { KeyEvent(.character($0)) })
        #expect(typed.marked == "ra-men")
        #expect(typed.panel?.entries.first?.text == "ラーメン")
        #expect(actions(session, [KeyEvent(.space)]).committed == "ra-men")
    }

    @Test("EN 入力: Space は英字のまま確定してアプリに渡す")
    func englishSpace() {
        let session = session(.english)
        _ = actions(session, "hello".map { KeyEvent(.character($0)) })
        let result = actions(session, [KeyEvent(.space)])
        #expect(result.committed == "hello")
        #expect(result.handled == false)
    }

    @Test("EN 入力: 英字を打っている途中の ¥ のキーとテンキーの数字は，打った英字を隠さない")
    func englishYenAndKeypad() {
        let yen = session(.english)
        _ = actions(yen, "foo".map { KeyEvent(.character($0)) })
        let typed = actions(yen, [KeyEvent(.yen)])
        #expect(typed.committed.hasPrefix("foo") && typed.committed.count == 4)
        #expect(!yen.isComposing)
        var settings = DefaultSettings.settings
        settings.inputStyle = .english
        settings.keypadCalculation = true
        let keypad = Harness(settings: settings)
        keypad.type("foo")
        keypad.press(.character("1"), isKeypad: true)
        #expect((keypad.committed + keypad.marked.text).hasPrefix("foo"))
    }

    @Test("EN 入力: ローマ字として読めない英単語には候補を出さない")
    func englishNoSuggestion() {
        #expect(actions(session(.english), "string".map { KeyEvent(.character($0)) }).panel == nil)
    }
}

@MainActor
@Suite("ターミナルでのコマンドの入力(R-07)")
struct TerminalScenarioTests {
    private let terminal = InputContext(profile: .terminal)

    private func type(_ session: InputSession, _ text: String) -> (committed: String, passed: String, marked: String) {
        var committed = "", passed = "", marked = ""
        for character in text {
            let event = character == " " ? KeyEvent(.space) : KeyEvent(.character(character))
            let result = session.handle(event, context: terminal)
            for action in result.actions {
                if case .commit(let value) = action { committed += value }
                if case .setMarkedText(let value) = action { marked = value.text }
            }
            if !result.handled { passed.append(character) }
        }
        return (committed, passed, marked)
    }

    private func makeSession() -> InputSession {
        InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
    }

    @Test("行の頭でコマンドの名前を打って Space を押すと英字で確定し，その行の残りは英字のまま流す")
    func command() {
        let session = makeSession()
        let result = type(session, "git status")
        #expect(result.committed == "git ")
        #expect(result.passed == "status")
    }

    @Test("英字入力: コマンドの行でも英字を組み立て，Tab で日本語にする")
    func englishTabInCommandLine() {
        var settings = Settings()
        settings.inputStyle = .english
        let session = InputSession(converter: FakeConverter(["こんにちは": [("こんにちは", nil)]]), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        _ = type(session, "echo konnnitiha")
        var committed = ""
        let result = session.handle(KeyEvent(.tab), context: terminal)
        #expect(result.handled)
        let enter = session.handle(KeyEvent(.enter), context: terminal)
        for action in enter.actions { if case .commit(let value) = action { committed += value } }
        #expect(committed == "こんにちは")
    }

    @Test("英字入力: 日本語の候補が無いときの Tab は，英字を確定してターミナルに渡す(補完を妨げない)")
    func englishTabCompletion() {
        var settings = Settings()
        settings.inputStyle = .english
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        _ = type(session, "cd Docu")
        var committed = ""
        let result = session.handle(KeyEvent(.tab), context: terminal)
        for action in result.actions { if case .commit(let value) = action { committed += value } }
        #expect(!result.handled)
        #expect(committed == "Docu")
    }

    @Test("引用符の中は日本語を打て，閉じる引用符で確定する")
    func quoted() {
        let session = makeSession()
        let result = type(session, "git commit -m \"nihongo\"")
        #expect(result.committed == "git にほんご")
        #expect(result.passed.hasSuffix("\""))
    }

    @Test("コマンドの名前で始まらない行は，ふつうに日本語を打てる")
    func text() {
        let session = makeSession()
        let result = type(session, "kyouha")
        #expect(result.marked == "きょうは")
        #expect(result.passed.isEmpty)
    }

    @Test("Enter で行が終わると，次の行はまた行の頭から")
    func newLine() {
        let session = makeSession()
        _ = type(session, "ls ")
        _ = session.handle(KeyEvent(.enter), context: terminal)
        #expect(type(session, "aiueo").marked == "あいうえお")
    }
}

@MainActor
private final class RecordingUsage: UsageRecording {
    var events: [UsageEvent] = []
    func record(_ event: UsageEvent) { events.append(event) }
}

@MainActor
@Suite("使い方の記録")
struct UsageScenarioTests {
    @Test("ライブ変換のまま確定，候補を開いて選び直して確定，を記録する")
    func records() {
        let usage = RecordingUsage()
        let converter = FakeConverter(["あめ": [("雨", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), usage: usage)
        for key in "ame" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = session.handle(KeyEvent(.enter), context: InputContext())
        for key in "ame" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = session.handle(KeyEvent(.space), context: InputContext())
        _ = session.handle(KeyEvent(.down), context: InputContext())
        _ = session.handle(KeyEvent(.enter), context: InputContext())
        #expect(usage.events == [
            .committed(changedSegments: 0, viaConversion: false),
            .conversionOpened,
            .committed(changedSegments: 1, viaConversion: true),
        ])
    }
}

@MainActor
@Suite("Escape で英数に戻す(R-06)")
struct EscapeToDirectTests {
    @Test("設定を入れると，組み立てていないときの Escape で英数に切り替え，Escape はアプリに渡す")
    func switches() {
        var settings = Settings()
        settings.escapeSwitchesToDirect = true
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        let result = session.handle(KeyEvent(.escape), context: InputContext())
        #expect(result.handled == false)
        #expect(result.actions.contains(.selectMode(.direct)))
        #expect(session.mode == .direct)
    }

    @Test("既定では Escape で英数に切り替えない")
    func defaultOff() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = session.handle(KeyEvent(.escape), context: InputContext())
        #expect(session.mode == .japanese)
    }
}

@MainActor
@Suite("入力方式の切り替え")
struct InputStyleSwitchTests {
    @Test("Option+かな で入力方式を順に切り替える(ローマ字 → かな → 英字 → 英字(自動) → ローマ字)", arguments: [
        (InputStyle.english, InputStyle.englishAuto), (.englishAuto, .romaji), (.romaji, .kana),
    ])
    func cycles(current: InputStyle, next: InputStyle) {
        var settings = Settings()
        settings.inputStyle = current
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        let actions = session.handle(KeyEvent(.kana, modifiers: .option), context: InputContext()).actions
        #expect(actions.contains(.selectInputStyle(next)))
    }
}

@MainActor
@Suite("レビューで見つけた不具合の再発防止")
struct ReviewRegressionTests {
    private func session(_ settings: Settings = Settings(), converter: FakeConverter = FakeConverter()) -> (InputSession, FakeSettings) {
        let store = FakeSettings(settings)
        return (InputSession(converter: converter, lexicon: FakeLexicon(), settings: store), store)
    }

    private func marked(_ actions: [ClientAction]) -> String? {
        actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
    }

    private func committed(_ actions: [ClientAction]) -> String {
        actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
    }

    private func english() -> Settings {
        var settings = Settings()
        settings.inputStyle = .english
        return settings
    }

    @Test("EN 入力では打鍵が止まっても英字を消さない")
    func englishSettle() {
        let (session, _) = session(english())
        for key in "hello" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(!session.awaitsSettle)
        #expect(session.settle(context: InputContext()).isEmpty)
        #expect(committed(session.handle(KeyEvent(.enter), context: InputContext()).actions) == "hello")
    }

    @Test("EN 入力の Escape: 英数にする設定なら，打っている途中でも 1 回で英字を確定して英数にし，Escape もアプリに渡す")
    func englishEscape() {
        var settings = english()
        settings.escapeSwitchesToDirect = true
        let (session, _) = session(settings)
        for key in "vim" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        let first = session.handle(KeyEvent(.escape), context: InputContext())
        #expect(committed(first.actions) == "vim")
        #expect(first.handled == false)
        #expect(session.mode == .direct)
    }

    @Test("EN 入力の Escape: 設定が無ければ英字を確定して Escape をアプリに渡し，日本語のまま")
    func englishEscapeWithoutSetting() {
        let (session, _) = session(english())
        for key in "vim" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        let result = session.handle(KeyEvent(.escape), context: InputContext())
        #expect(committed(result.actions) == "vim")
        #expect(result.handled == false)
        #expect(session.mode == .japanese)
    }

    @Test("ターミナルで読みを組み立てている途中の Ctrl+C は行を終えない(シェルに届かないため)")
    func terminalControlCWhileComposing() {
        let (session, _) = session()
        let terminal = InputContext(profile: .terminal)
        for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.space), context: terminal)
        for key in "commit -m \"" { _ = session.handle(key == " " ? KeyEvent(.space) : KeyEvent(.character(key)), context: terminal) }
        for key in "aiu" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.character("c"), modifiers: .control), context: terminal)
        _ = session.handle(KeyEvent(.escape), context: terminal)
        _ = session.handle(KeyEvent(.escape), context: terminal)
        // まだ引用符の中なので，閉じる引用符はアプリに渡り，コマンドの行に戻る
        #expect(session.handle(KeyEvent(.character("\"")), context: terminal).handled == false)
        #expect(session.handle(KeyEvent(.character("x")), context: terminal).handled == false)
    }

    @Test("ターミナルで組み立てずに流した空白と記号も行の長さに数える")
    func terminalCountsPassedKeys() {
        let (session, _) = session()
        let terminal = InputContext(profile: .terminal)
        for key in "aiu" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.enter), context: terminal)
        _ = session.handle(KeyEvent(.space), context: terminal)
        for key in "eo" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.enter), context: terminal)
        // 画面の上は「あいう えお」の 6 文字．5 回消してもまだ行の途中なので，ls はコマンドにならない
        for _ in 0..<5 { _ = session.handle(KeyEvent(.backspace), context: terminal) }
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(committed(session.handle(KeyEvent(.space), context: terminal).actions) != "ls ")
    }

    @Test("EN 入力の Enter で行が終わり，次の行の頭のコマンドを見分ける")
    func terminalEnglishEnter() {
        let (session, _) = session(english())
        let terminal = InputContext(profile: .terminal)
        for key in "hello" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        // 英字を確定して Enter をアプリに渡す
        #expect(session.handle(KeyEvent(.enter), context: terminal).handled == false)
    }

    @Test("かな入力: 選べる数を超える番号キーはかなにする")
    func kanaNumberOutOfRange() {
        var settings = Settings()
        settings.inputStyle = .kana
        settings.candidatePresentation = .list
        let (session, _) = session(settings, converter: FakeConverter(["た": [("田", nil), ("た", nil)]]))
        _ = session.handle(KeyEvent(.character("q"), keyLabel: "q"), context: InputContext())
        _ = session.handle(KeyEvent(.space), context: InputContext())
        let result = session.handle(KeyEvent(.character("9"), keyLabel: "9"), context: InputContext())
        #expect(committed(result.actions) == "田")
        #expect(marked(result.actions) == "よ")
    }

    @Test("EN 入力の途中で Control の組み合わせを押すと，英字を確定してからアプリに渡す")
    func englishControl() {
        let (session, _) = session(english())
        for key in "abc" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        let result = session.handle(KeyEvent(.character("a"), modifiers: .control), context: InputContext())
        #expect(committed(result.actions) == "abc")
        #expect(result.handled == false)
    }

    @Test("組み立てている途中に入力方式が変わったら，前の方式の文字を確定する")
    func styleChangedWhileComposing() {
        let (session, store) = session()
        for key in "ka" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        store.current.inputStyle = .english
        // 次のキー(ここでは Backspace)は確定だけに使い，確定した文字に効かせない
        let result = session.handle(KeyEvent(.backspace), context: InputContext())
        #expect(committed(result.actions) == "か")
        #expect(result.handled)
        #expect(marked(session.handle(KeyEvent(.character("x")), context: InputContext()).actions) == "x")
    }

    @Test("ターミナルの Ctrl+C で行が終わり，次の行は日本語を打てる")
    func terminalControlC() {
        let (session, _) = session()
        let terminal = InputContext(profile: .terminal)
        for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.space), context: terminal)
        _ = session.handle(KeyEvent(.character("c"), modifiers: .control), context: terminal)
        var shown: String?
        for key in "aiu" { shown = marked(session.handle(KeyEvent(.character(key)), context: terminal).actions) ?? shown }
        #expect(shown == "あいう")
    }

    @Test("ターミナルで英数に切り替えたり履歴を呼んだりすると，行が終わる")
    func terminalLineEnds() {
        let terminal = InputContext(profile: .terminal)
        for reset in [KeyEvent(.eisu), KeyEvent(.up)] {
            let (session, _) = session()
            for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
            _ = session.handle(KeyEvent(.space), context: terminal)
            _ = session.handle(reset, context: terminal)
            if reset.key == .eisu { _ = session.handle(KeyEvent(.kana), context: terminal) }
            var shown: String?
            for key in "ka" { shown = marked(session.handle(KeyEvent(.character(key)), context: terminal).actions) ?? shown }
            #expect(shown == "か", "\(reset.key)")
        }
    }

    @Test("かな入力: Shift のかな，¥ キーの長音，一覧での番号キー")
    func kanaKeys() {
        var settings = Settings()
        settings.inputStyle = .kana
        settings.candidatePresentation = .list
        let (session, _) = session(settings, converter: FakeConverter(["ぁー": [("ァー", nil), ("ぁー", nil)]]))
        _ = session.handle(KeyEvent(.character("#"), modifiers: .shift, keyLabel: "3"), context: InputContext())
        let shown = marked(session.handle(KeyEvent(.yen), context: InputContext()).actions)
        #expect(shown == "ぁー")
        _ = session.handle(KeyEvent(.space), context: InputContext())
        let result = session.handle(KeyEvent(.character("2"), keyLabel: "2"), context: InputContext())
        #expect(committed(result.actions) == "ぁー")
    }

    @Test("かな入力: US 配列のキーボードで「ろ」と「ー」を打ち，変換し，Esc で読みに戻し，Enter で確定する")
    func kanaKeysOnUSKeyboard() {
        var settings = Settings()
        settings.inputStyle = .kana
        settings.liveConversion = false
        settings.candidatePresentation = .list
        let (session, _) = session(settings, converter: FakeConverter(["ろーる": [("ロール", nil), ("ろーる", nil)]]))
        let keys = [KeyEvent(.character("`"), keyLabel: "`"), KeyEvent(.character("_"), modifiers: .shift, keyLabel: "-"), KeyEvent(.character("."), keyLabel: ".")]
        var shown: String?
        for key in keys { shown = marked(session.handle(key, context: InputContext()).actions) ?? shown }
        #expect(shown == "ろーる")
        #expect(marked(session.handle(KeyEvent(.space), context: InputContext()).actions) == "ロール")
        #expect(marked(session.handle(KeyEvent(.escape), context: InputContext()).actions) == "ろーる")
        #expect(marked(session.handle(KeyEvent(.backspace), context: InputContext()).actions) == "ろー")
        #expect(committed(session.handle(KeyEvent(.enter), context: InputContext()).actions) == "ろー")
    }

    @Test("分岐図で触って元に戻した文節は，選び直しに数えない")
    func usageRevert() {
        final class Recorder: UsageRecording {
            var events: [UsageEvent] = []
            func record(_ event: UsageEvent) { events.append(event) }
        }
        let recorder = Recorder()
        let converter = FakeConverter(["あめ": [("雨", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
        let session = InputSession(converter: converter, lexicon: FakeLexicon(), settings: FakeSettings(), usage: recorder)
        for key in "ame" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        _ = session.handle(KeyEvent(.space), context: InputContext())
        _ = session.handle(KeyEvent(.down), context: InputContext())
        _ = session.handle(KeyEvent(.up), context: InputContext())
        _ = session.handle(KeyEvent(.enter), context: InputContext())
        #expect(recorder.events.last == .committed(changedSegments: 0, viaConversion: true))
    }
}

@MainActor
@Suite("F6〜F10 と利用者のローマ字")
struct FunctionKeyAndRomajiTests {
    private func marked(_ actions: [ClientAction]) -> String? {
        actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
    }

    @Test("F7 でカタカナ，F8 で半角カタカナ，F10 で半角英数にする")
    func functionKeys() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for key in "tokyo" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        #expect(marked(session.handle(KeyEvent(.function(7)), context: InputContext()).actions) == "トキョ")
        #expect(marked(session.handle(KeyEvent(.function(8)), context: InputContext()).actions) == "ﾄｷｮ")
        #expect(marked(session.handle(KeyEvent(.function(10)), context: InputContext()).actions) == "tokyo")
    }

    @Test("組み立てていないときの F キーはアプリに渡す")
    func passThrough() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        #expect(session.handle(KeyEvent(.function(7)), context: InputContext()).handled == false)
    }

    @Test("利用者が足した綴りで読みを組み立てる")
    func customRomaji() {
        var settings = Settings()
        settings.customRomaji = [RomajiRule(keys: "wyi", kana: "ゐ"), RomajiRule(keys: "INVALID", kana: "x")]
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        var shown: String?
        for key in "wyika" { shown = marked(session.handle(KeyEvent(.character(key)), context: InputContext()).actions) ?? shown }
        #expect(shown == "ゐか")
    }
}

@MainActor
@Suite("3 回目のレビューで見つけた不具合の再発防止")
struct ThirdReviewRegressionTests {
    private func committed(_ actions: [ClientAction]) -> String {
        actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
    }

    private func marked(_ actions: [ClientAction]) -> String? {
        actions.compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
    }

    @Test("かな入力: 組み立てていないとき・組み立て中の数字の段のキーはかなにする(落ちない)")
    func kanaNumberRow() {
        var settings = Settings()
        settings.inputStyle = .kana
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        _ = session.handle(KeyEvent(.character("1"), keyLabel: "1"), context: InputContext())
        let result = session.handle(KeyEvent(.character("3"), keyLabel: "3"), context: InputContext())
        #expect(marked(result.actions) == "ぬあ")
    }

    @Test("入力方式を変えた直後の文字のキーは，前の方式の文字を確定してから新しい方式で打つ")
    func characterAfterStyleChange() {
        let store = FakeSettings()
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: store)
        for key in "ka" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        store.current.inputStyle = .english
        let result = session.handle(KeyEvent(.character("x")), context: InputContext())
        #expect(committed(result.actions) == "か")
        #expect(marked(result.actions) == "x")
    }

    @Test("ターミナル: EN 入力で確定した英字も行の長さに数え，行の途中のコマンドの名前をコマンドにしない")
    func englishCommitCounted() {
        let store = FakeSettings()
        store.current.inputStyle = .english
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: store)
        let terminal = InputContext(profile: .terminal)
        for key in "hello" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.space), context: terminal)
        store.current.inputStyle = .romaji
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(committed(session.handle(KeyEvent(.space), context: terminal).actions) != "ls ")
    }

    @Test("ターミナル: EN 入力の Enter で行が終わり，次の行の頭の ls はコマンドになる")
    func englishEnterEndsLine() {
        let store = FakeSettings()
        store.current.inputStyle = .english
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: store)
        let terminal = InputContext(profile: .terminal)
        for key in "hello" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.enter), context: terminal)
        store.current.inputStyle = .romaji
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(committed(session.handle(KeyEvent(.space), context: terminal).actions) == "ls ")
    }

    @Test("ログに出す表示は入力した文字を含めない")
    func redacted() {
        let actions: [ClientAction] = [.commit("秘密"), .setMarkedText(MarkedText([.init("秘密", style: .reading)]))]
        #expect(!String(describing: actions).contains("秘密"))
        #expect(!String(reflecting: KeyResult(handled: true, actions: actions)).contains("秘密"))
    }
}

@MainActor
@Suite("4 回目のレビューで見つけた不具合の再発防止")
struct FourthReviewRegressionTests {
    private let terminal = InputContext(profile: .terminal)

    private func committed(_ actions: [ClientAction]) -> String {
        actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
    }

    private func isCommandAfter(_ interrupt: (InputSession) -> Void) -> Bool {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for key in "ka" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        interrupt(session)
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        return committed(session.handle(KeyEvent(.space), context: terminal).actions) == "ls "
    }

    @Test("ターミナル: Command・Option のキーや入力欄の切り替えで確定した読みも行に数える")
    func commitsOutsideNormalPath() {
        #expect(!isCommandAfter { _ = $0.handle(KeyEvent(.character("v"), modifiers: .command), context: terminal) })
        #expect(!isCommandAfter { _ = $0.handle(KeyEvent(.character("å"), modifiers: .option), context: terminal) })
        #expect(!isCommandAfter { _ = $0.deactivate() })
    }

    @Test("入力方式を変えた直後の ¥ キーは確定してから入れ，英数キーは英数にする")
    func yenAndEisuAfterStyleChange() {
        let store = FakeSettings()
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: store)
        for key in "ka" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        store.current.inputStyle = .english
        let yen = session.handle(KeyEvent(.yen), context: InputContext())
        #expect(committed(yen.actions) == "か\\")
        for key in "ka" { _ = session.handle(KeyEvent(.character(key)), context: InputContext()) }
        store.current.inputStyle = .romaji
        _ = session.handle(KeyEvent(.eisu), context: InputContext())
        #expect(session.mode == .direct)
    }

    @Test("ログに出す表示は，入力位置の前の文字列や文節の中身を含めない")
    func redacted() {
        #expect(!String(describing: InputContext(precedingText: "秘密")).contains("秘密"))
        #expect(!String(describing: MarkedText.Segment("秘密", style: .reading)).contains("秘密"))
        #expect(!String(describing: CandidatePanel.Entry(text: "秘密", annotation: nil)).contains("秘密"))
        #expect(!String(describing: LatticePanel.Column(text: "秘密", isFocused: false, isUncertain: false)).contains("秘密"))
        let segment = SegmentLattice.Segment(readingStart: 0, readingLength: 2, candidates: [Candidate(text: "秘密", readingCount: 2, origin: .combined)], isConfident: true)
        #expect(!String(describing: segment).contains("秘密"))
        #expect(!String(describing: ReadingCorrection(keys: "himitsu", reading: "ヒミツ", score: 0, cost: 0)).contains("ヒミツ"))
        // debugDescription(String(reflecting:))でも中身を出さない
        var composition = Composition()
        for key in "himitsu" { composition.insertRomaji(key) }
        let values: [Any] = [
            InputContext(precedingText: "秘密"), MarkedText.Segment("秘密", style: .reading), segment,
            ReadingCorrection(keys: "himitsu", reading: "ヒミツ", score: 0, cost: 0), RomajiRule(keys: "hm", kana: "秘密"),
        ] + composition.tails()
        for value in values {
            let shown = String(reflecting: value)
            #expect(!shown.contains("秘密") && !shown.contains("ヒミツ") && !shown.contains("himitsu"), "\(type(of: value))")
        }
    }

    @Test("入力欄を離れる処理を 2 回呼んでも，確定した読みのある行はコマンドの行にしない")
    func deactivateTwice() {
        #expect(!isCommandAfter { session in
            _ = session.deactivate()
            _ = session.deactivate()
        })
    }

    @Test("ターミナル: Cmd+Backspace で行を消したら行の頭に戻り，Cmd+V で貼り付けたら文の行にする")
    func commandBackspaceAndPaste() {
        let afterClear = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for key in "ls" { _ = afterClear.handle(KeyEvent(.character(key)), context: terminal) }
        _ = afterClear.handle(KeyEvent(.space), context: terminal)
        _ = afterClear.handle(KeyEvent(.backspace, modifiers: .command), context: terminal)
        #expect(afterClear.handle(KeyEvent(.character("a")), context: terminal).handled)
        let afterPaste = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = afterPaste.handle(KeyEvent(.character("v"), modifiers: .command), context: terminal)
        for key in "ls" { _ = afterPaste.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(committed(afterPaste.handle(KeyEvent(.space), context: terminal).actions) != "ls ")
    }

    @Test("ターミナル: Command 付きのキーは行に数えない(Cmd+K のあとも行の長さが変わらない)")
    func commandKeyNotCounted() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.space), context: terminal)
        _ = session.handle(KeyEvent(.character("k"), modifiers: .command), context: terminal)
        _ = session.handle(KeyEvent(.character("\""), modifiers: [.command, .shift]), context: terminal)
        for _ in 0..<3 { _ = session.handle(KeyEvent(.backspace), context: terminal) }
        // 行は空なので行の頭に戻り，次の a は組み立てる
        #expect(session.handle(KeyEvent(.character("a")), context: terminal).handled)
    }
}

@MainActor
@Suite("ターミナルの行が分からなくなるとき")
struct TerminalUnknownLineTests {
    private let terminal = InputContext(profile: .terminal)

    private func commandSession() -> InputSession {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.handle(KeyEvent(.space), context: terminal)
        return session
    }

    private func passes(_ session: InputSession) -> Bool {
        !session.handle(KeyEvent(.character("a")), context: terminal).handled
    }

    @Test("コマンドの行で Option+文字を押すと，英字を流さない文の行になる")
    func optionInCommandLine() {
        let session = commandSession()
        _ = session.handle(KeyEvent(.character("ƒ"), modifiers: .option), context: terminal)
        #expect(!passes(session))
    }

    @Test("コマンドの行で入力欄を離れると，英字を流さない文の行になる")
    func leaveCommandLine() {
        let session = commandSession()
        _ = session.deactivate()
        #expect(!passes(session))
    }

    @Test("行の途中で離れても，別のウィンドウは行の頭から始まり，元のウィンドウに戻れば文の行のまま")
    func linePerWindow() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        func type(_ word: String, in window: String?) -> [ClientAction] {
            let context = InputContext(profile: .terminal, windowID: window)
            for key in word { _ = session.handle(KeyEvent(.character(key)), context: context) }
            let actions = session.handle(KeyEvent(.space), context: context).actions
            _ = session.deactivate()
            return actions
        }
        #expect(type("ls", in: "1").contains(.commit("ls ")))
        #expect(!type("ls", in: "1").contains(.commit("ls ")))
        #expect(type("ls", in: "2").contains(.commit("ls ")))
        #expect(!type("ls", in: "1").contains(.commit("ls ")))
        // ウィンドウが分からないときは，前の行のまま続ける
        #expect(!type("ls", in: nil).contains(.commit("ls ")))
        // 覚えておく数を超えて使わなかったウィンドウは，行の頭に戻る
        for window in 3...40 { #expect(type("ls", in: "\(window)").contains(.commit("ls "))) }
        #expect(type("ls", in: "1").contains(.commit("ls ")))
    }

    @Test("何も打っていない行で入力欄を 2 回離れても，ls と Space でコマンドの行に入れる")
    func leaveEmptyLineTwice() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = session.deactivate()
        _ = session.deactivate()
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        let actions = session.handle(KeyEvent(.space), context: terminal).actions
        #expect(actions.contains(.commit("ls ")))
    }

    @Test("コマンドの行で Cmd+V を押しても，英字を流し続ける")
    func pasteInCommandLine() {
        let session = commandSession()
        _ = session.handle(KeyEvent(.character("v"), modifiers: .command), context: terminal)
        #expect(passes(session))
    }

    @Test("ログに出す表示は，入力した文字を持つほかの型でも中身を含めない")
    func redactedMore() {
        var composition = Composition()
        for key in "himitsu" { composition.insertRomaji(key) }
        var settings = Settings()
        settings.userDictionary = [UserDictionaryEntry(reading: "ひみつ", word: "秘密")]
        let candidate = Candidate(text: "秘密", readingCount: 3, origin: .combined)
        let values: [Any] = [
            ClientAction.commit("秘密"),
            CandidatePanel(variants: [], selectedVariant: nil, entries: [.init(text: "秘密", annotation: nil)], selectedEntry: nil,
                           focus: .candidate, position: 1, total: 1, note: nil),
            LatticePanel(columns: [.init(text: "秘密", isFocused: true, isUncertain: false)]),
            candidate, KeyEvent(.character("h")), settings, UserDictionaryEntry(reading: "ひみつ", word: "秘密"),
            RomajiTable.standard(adding: [RomajiRule(keys: "hm", kana: "秘密")]),
        ]
        for value in values {
            let shown = String(reflecting: value)
            #expect(!shown.contains("秘密") && !shown.contains("ひみつ"), "\(type(of: value))")
        }
    }

    @Test("メニューで英数にすると行が終わり，日本語に戻すと行の頭からコマンドを見分ける")
    func setModeEndsLine() {
        let session = commandSession()
        _ = session.setMode(.direct)
        _ = session.setMode(.japanese)
        for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("git ")))
    }

    @Test("英数で行の頭から打ってから日本語に戻すと，文の行のまま")
    func directTypingThenJapanese() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = session.setMode(.direct)
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        _ = session.setMode(.japanese)
        for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(!session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("git ")))
    }

    @Test("行の頭の空白や「(」「\\」(¥ キーを含む)のあとのコマンドの名前は，コマンドとして見分ける")
    func commandAfterLeadingSymbols() {
        for prefix in [KeyEvent(.space), KeyEvent(.character("(")), KeyEvent(.character("\\")), KeyEvent(.yen)] {
            let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
            _ = session.handle(prefix, context: terminal)
            for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
            #expect(session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("git ")), "\(prefix.key)")
        }
    }

    @Test("行の頭の @・*・引用符・` のあとは，コマンドの名前でも日本語の文として打てる(「@claude これ見て」「`git rebase` のやり方」)")
    func textAfterAtSign() {
        for prefix in ["@", "*", "\"", "'", "`"] as [Character] {
            let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
            _ = session.handle(KeyEvent(.character(prefix)), context: terminal)
            for key in "claude" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
            #expect(!session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("claude ")), "\(prefix)")
        }
    }

    @Test("何も入れていない行の頭の Tab と Shift+Tab のあとも，コマンドの名前を見分ける")
    func tabAtEmptyLineStart() {
        for tab in [KeyEvent(.tab), KeyEvent(.tab, modifiers: .shift)] {
            let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
            _ = session.handle(tab, context: terminal)
            for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
            #expect(session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("git ")), "\(tab.modifiers)")
        }
    }

    @Test("行の頭の記号のあとで Tab の補完をしたら，何が入ったか分からないのでコマンドの名前を見分けない")
    func tabCompletionAfterPrefix() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = session.handle(KeyEvent(.character("(")), context: terminal)
        _ = session.handle(KeyEvent(.tab), context: terminal)
        for key in "ls" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(!session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("ls ")))
    }

    @Test("行の頭の記号のあとの Shift+Tab は補完ではないので，続くコマンドの名前を見分ける")
    func shiftTabAfterPrefix() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        _ = session.handle(KeyEvent(.character("(")), context: terminal)
        _ = session.handle(KeyEvent(.tab, modifiers: .shift), context: terminal)
        for key in "git" { _ = session.handle(KeyEvent(.character(key)), context: terminal) }
        #expect(session.handle(KeyEvent(.space), context: terminal).actions.contains(.commit("git ")))
    }

    @Test("Backspace で消したキーで英字になった文字は，打ちかけに戻る(「問題sk」→ ⌫ →「ya」は 問題しゃ)")
    func backspaceReopensRomaji() {
        let harness = Harness(converter: FakeConverter())
        harness.type("mondaisk")
        harness.press(.backspace)
        harness.type("ya")
        #expect(harness.marked.text == "もんだいしゃ")
    }
}
