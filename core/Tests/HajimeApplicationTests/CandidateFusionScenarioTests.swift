import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 別のモデルとの合議(ADR 0016 の案 2)．Space で第 1 候補を決める前に合議を求め，遅い環境では打鍵の合間に求めた結果だけを使う
@MainActor
@Suite("別のモデルとの合議")
struct CandidateFusionScenarioTests {
    /// 「あめ」1 文節．Zenzai の変換の候補は 雨・亜目
    private func converter() -> FakeConverter {
        FakeConverter(["あめ": [("雨", nil), ("亜目", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
    }

    private var listSettings: Settings {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        settings.listSegmentAlternatives = false
        return settings
    }

    /// 短い読みもライブ変換する設定(「あめ」で，打鍵が止まったときの表示を確かめるため)
    private var liveSettings: Settings {
        var settings = DefaultSettings.settings
        settings.liveConversionSkipLength = 0
        return settings
    }

    private var liveListSettings: Settings {
        var settings = listSettings
        settings.liveConversionSkipLength = 0
        return settings
    }

    @Test("Space で合議を求め，上回った別のモデルの候補を第 1 候補にする")
    func spaceUsesFusion() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, fusing: fuser)
        harness.type("ame")
        harness.press(.space)
        #expect(fuser.prepared == ["あめ"])
        #expect(harness.lattice?.columns.map(\.text) == ["飴"])
    }

    @Test("一覧では，上回らなかった別のモデルの候補を 2 番目に置く")
    func listPlacesSecond() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", false)])
        let harness = Harness(converter: fake, settings: listSettings, fusing: fuser)
        harness.type("ame")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["雨", "飴"])
    }

    @Test("設定でオフなら合議しない")
    func settingOff() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        var settings = DefaultSettings.settings
        settings.jinenModel = .off
        let harness = Harness(converter: fake, settings: settings, fusing: fuser)
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        harness.press(.space)
        #expect(fuser.prepared.isEmpty)
        #expect(fuser.steps.isEmpty)
        #expect(harness.lattice?.columns.map(\.text) == ["雨"])
    }

    @Test("合議が遅い環境では Space で待たず，打鍵の合間に求め終えた結果だけを使う")
    func slowEnvironmentUsesPrecomputed() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        fuser.prefersPrecomputedFusion = true
        let cold = Harness(converter: fake, fusing: fuser)
        cold.type("ame")
        cold.press(.space)
        #expect(fuser.prepared.isEmpty)
        #expect(cold.lattice?.columns.map(\.text) == ["雨"])

        let warmed = Harness(converter: fake, fusing: fuser)
        warmed.type("ame")
        warmed.settle()
        warmed.session.latticeWarmingSteps.forEach { $0() }
        warmed.press(.space)
        #expect(fuser.prepared.isEmpty)
        #expect(warmed.lattice?.columns.map(\.text) == ["飴"])
    }

    @Test("打鍵の合間の手順は，合議を分岐図の先読みより先に 1 歩ずつ進める")
    func warmingAdvancesFusionFirst() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: [:], stepsToFinish: 2)
        let harness = Harness(converter: fake, fusing: fuser)
        harness.type("ame")
        harness.settle()
        let steps = harness.session.latticeWarmingSteps
        steps.first?()
        #expect(fuser.steps["あめ"] == 1)
        #expect(!fuser.hasFusion(for: "あめ"))
        steps.dropFirst().forEach { $0() }
        #expect(fuser.hasFusion(for: "あめ"))
        #expect(fuser.steps["あめ"] == 2)
    }

    // MARK: - 合議を終える前の Space(一覧)

    /// 合議を終える前に Space で一覧を出したところ
    private func listBeforeFusion() -> (harness: Harness, fuser: FakeCandidateFuser) {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("天", true)], stepsToFinish: 2)
        fuser.prefersPrecomputedFusion = true
        let harness = Harness(converter: fake, settings: listSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.press(.space)
        return (harness, fuser)
    }

    @Test("合議を終える前の Space は待たずに一覧を出し，終えたら，見せた候補の順はそのままで合議の候補を足す")
    func listAppendsAfterFusion() {
        let (harness, fuser) = listBeforeFusion()
        #expect(fuser.prepared.isEmpty)
        #expect(harness.panel?.entries.first?.text == "雨")
        let shown = harness.panel?.entries.map(\.text) ?? []
        #expect(!shown.contains("天"))
        #expect(harness.session.awaitsWorkAfterShowing)
        #expect(harness.session.continueFusion() == .advanced)
        #expect(harness.session.continueFusion() == .finished)
        #expect(harness.panel?.entries.map(\.text).prefix(shown.count) == shown[...])
        #expect(harness.panel?.entries.map(\.text).contains("天") == true)
        #expect(harness.marked.text == "雨")
        #expect(!harness.session.awaitsWorkAfterShowing)
        harness.press(.enter)
        #expect(harness.committed == "雨")
    }

    @Test("一覧で候補を動かしたあとは，合議を進めず，並びも変えない", arguments: [KeyEvent.Key.space, .down])
    func listStaysAfterMoving(key: KeyEvent.Key) {
        let (harness, fuser) = listBeforeFusion()
        harness.press(key)
        let shown = harness.panel?.entries.map(\.text)
        #expect(!harness.session.awaitsWorkAfterShowing)
        #expect(harness.session.continueFusion() == .finished)
        #expect(fuser.steps["あめ"] == nil)
        #expect(harness.panel?.entries.map(\.text) == shown)
    }

    @Test("合議の候補が足された直後に番号キーを押しても，見せていた番号の候補を確定する")
    func numberKeyCommitsShownCandidate() throws {
        let (harness, _) = listBeforeFusion()
        let shown = try #require(harness.panel?.entries.map(\.text))
        try #require(shown.count >= 2)
        while harness.session.continueFusion() != .finished {}
        harness.press(.character("2"))
        #expect(harness.committed == shown[1])
    }

    @Test("合議を待っている一覧で Enter を押すと，見えている第 1 候補を確定する")
    func listCommitsShownFirst() {
        let (harness, _) = listBeforeFusion()
        harness.press(.enter)
        #expect(harness.committed == "雨")
        #expect(harness.session.continueFusion() == .finished)
    }

    @Test("打鍵が止まったあとに推論を待たずに進めても，求め終えたら表示を出し直す")
    func continuingFusionRerenders() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)], stepsToFinish: 2)
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        #expect(harness.session.awaitsFusion)
        harness.settle()
        #expect(harness.marked.text == "雨")
        while harness.session.continueFusion() != .finished {}
        #expect(harness.marked.text == "飴")
        #expect(!harness.session.awaitsFusion)
    }

    // MARK: - 見えている文と Space の第 1 候補

    @Test("打鍵が止まったあとに合議で第 1 候補が替わったら，表示を出し直す．Space の第 1 候補は見えている文と同じ")
    func settledDisplayFollowsFusion() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        #expect(harness.marked.text == "雨")
        harness.session.latticeWarmingSteps.forEach { $0() }
        #expect(harness.marked.text == "飴")
        harness.press(.space)
        #expect(fuser.prepared.isEmpty)
        #expect(harness.lattice?.columns.map(\.text) == ["飴"])
        #expect(harness.marked.text == "飴")
    }

    @Test("打鍵が止まったあとに合議で第 1 候補が替わったら，Enter で確定する文も見えている文と同じ")
    func enterCommitsShownSentence() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        let shown = harness.marked.text
        harness.press(.enter)
        #expect(shown == "飴")
        #expect(harness.committed == shown)
    }

    @Test("止まったときの表示を出したあとの Space は，求め終えていなかった合議を待ち，上回った文を 1 番目にする")
    func spaceUsesFusionAfterSettling() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, settings: liveListSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        #expect(harness.marked.text == "雨")
        // 合議を求め終える前に Space を押す
        harness.press(.space)
        #expect(fuser.prepared == ["あめ"])
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["飴", "雨"])
        #expect(harness.marked.text == "飴")
    }

    /// 打鍵が止まる前から変換して見せる長さの読み．Zenzai の文は「晩ごはんを」，合議で 1 番目になる文は「晩御飯を」
    private func typedBeforeSettling(_ presentation: CandidatePresentation) -> (harness: Harness, fuser: FakeCandidateFuser) {
        let fake = FakeConverter(["ばんごはんを": [("晩ごはんを", nil), ("晩ご飯を", nil)]])
        let fuser = FakeCandidateFuser(converter: fake, results: ["ばんごはんを": ("晩御飯を", true)], stepsToFinish: 2)
        fuser.prefersPrecomputedFusion = true
        var settings = liveSettings
        settings.candidatePresentation = presentation
        let harness = Harness(converter: fake, settings: settings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("bangohannwo")
        return (harness, fuser)
    }

    /// 変換を出したあと，合議を求め終えるまで進める
    private func finishFusion(_ harness: Harness) {
        while harness.session.awaitsWorkAfterShowing, harness.session.continueFusion() != .finished {}
    }

    @Test("合議を Space の前に求め終えても，あとに求め終えても，1 番目の文と候補の並びは同じになる", arguments: [CandidatePresentation.automatic, .list], [false, true])
    func firstDoesNotDependOnSpeed(presentation: CandidatePresentation, settles: Bool) {
        let (early, _) = typedBeforeSettling(presentation)
        if settles { early.settle() }
        while early.session.continueFusion() != .finished {}
        early.press(.space)
        #expect(early.marked.text == "晩御飯を")

        let (late, fuser) = typedBeforeSettling(presentation)
        if settles { late.settle() }
        late.press(.space)
        // 合議を待たず，見えていた文で出す
        #expect(!fuser.hasFusion(for: "ばんごはんを"))
        #expect(late.marked.text == "晩ごはんを")
        #expect(late.session.awaitsWorkAfterShowing)
        finishFusion(late)
        #expect(fuser.hasFusion(for: "ばんごはんを"))
        #expect(late.marked.text == "晩御飯を")
        #expect(late.panel?.entries.map(\.text) == early.panel?.entries.map(\.text))
        #expect(late.lattice?.columns.map(\.text) == early.lattice?.columns.map(\.text))
        #expect(!late.session.awaitsWorkAfterShowing)
        // Esc で読みに戻して，もう一度 Space を押しても同じ
        late.press(.escape)
        #expect(late.marked.text == "ばんごはんを")
        late.press(.space)
        #expect(late.marked.text == "晩御飯を")
    }

    @Test("打鍵が止まったときの表示のあとに合議を求め終え，まだ表示を出し直していないときも，Space の 1 番目は合議の文にする",
          arguments: [CandidatePresentation.automatic, .list])
    func spaceUsesFusionBeforeRerender(presentation: CandidatePresentation) {
        let (harness, fuser) = typedBeforeSettling(presentation)
        // エンジンのプロセス(Windows・Linux)は，求め終えたことを覚えるだけで，あとから表示を出し直す．そのあいだに Space が来たとき
        harness.session.setConversionArrivalHandler {}
        harness.settle()
        while harness.session.continueFusion() != .finished {}
        #expect(fuser.hasFusion(for: "ばんごはんを"))
        #expect(harness.marked.text == "晩ごはんを")
        harness.press(.space)
        #expect(harness.marked.text == "晩御飯を")
    }

    @Test("候補を選び始めたあとで合議を求め終えても，見ている候補を変えない", arguments: [CandidatePresentation.automatic, .list])
    func keepsChoiceAfterTouch(presentation: CandidatePresentation) {
        let (harness, fuser) = typedBeforeSettling(presentation)
        harness.press(.space)
        harness.press(.down)
        let shown = harness.marked.text
        let entries = harness.panel?.entries.map(\.text)
        #expect(!harness.session.awaitsWorkAfterShowing)
        // 裏で求め終わっていた結果が，選び始めたあとに届いた
        while !fuser.advanceFusion(for: "ばんごはんを") {}
        #expect(harness.session.conversionDidArrive(context: harness.context).isEmpty)
        #expect(harness.marked.text == shown)
        #expect(harness.panel?.entries.map(\.text) == entries)
    }

    @Test("合議の結果で一覧を出し直した直後の番号キーは，出し直す前の並びの候補を確定する")
    func numberKeyPicksSeenCandidate() {
        let (harness, _) = typedBeforeSettling(.list)
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == "晩ごはんを")
        finishFusion(harness)
        #expect(harness.panel?.entries.first?.text == "晩御飯を")
        harness.type("1")
        #expect(harness.committed == "晩ごはんを")
    }

    @Test("取り消したあとに同じ読みを打って止まったら，前の回の文を残さず，合議で決まった文を見せる")
    func keptSentenceEndsWithInput() {
        let (harness, _) = typedBeforeSettling(.automatic)
        harness.press(.space)
        harness.press(.escape)
        harness.press(.escape)
        #expect(!harness.session.isComposing)
        harness.type("bangohannwo")
        harness.settle()
        while harness.session.continueFusion() != .finished {}
        #expect(harness.marked.text == "晩御飯を")
        harness.press(.space)
        #expect(harness.marked.text == "晩御飯を")
    }

    @Test("Space のあと Esc で読みに戻すと読みのまま見せ，もう一度 Space を押すと同じ第 1 候補になる")
    func escapeKeepsFusion() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["飴"])
        harness.press(.escape)
        // Esc で戻した読みは，読みを変えるまで読みのまま見せる(打鍵が止まっても，合議を求め終えても変えない)
        #expect(harness.marked.text == "あめ")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        #expect(harness.marked.text == "あめ")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["飴"])
        #expect(fuser.prepared == ["あめ"])
    }

    @Test("続けて打つと，新しい読みで合議を求め直し，求め終えたら表示を出し直す")
    func typingOnRefusesNewReading() {
        let fake = FakeConverter(["あめ": [("雨", nil), ("亜目", nil)], "あめが": [("雨が", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true), "あめが": ("飴が", true)])
        let harness = Harness(converter: fake, settings: liveListSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        #expect(harness.marked.text == "飴")
        // 打っている途中の手順は，読みが変わったあとは何もしない
        let stale = harness.session.latticeWarmingSteps
        harness.type("ga")
        stale.forEach { $0() }
        #expect(!fuser.hasFusion(for: "あめが"))
        harness.settle()
        #expect(harness.marked.text == "雨が")
        harness.session.latticeWarmingSteps.forEach { $0() }
        #expect(harness.marked.text == "飴が")
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == "飴が")
        #expect(harness.marked.text == "飴が")
    }

    @Test("合議で第 1 候補が替わらなければ，求め終えても表示は出し直さない")
    func agreedFusionKeepsDisplay() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", false)])
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        var arrivals: [[ClientAction]] = []
        harness.session.setConversionArrivalHandler { arrivals.append(harness.session.conversionDidArrive(context: harness.context)) }
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        // 求め終えたときに 1 回だけ出し直しを頼む．組み立て中の文字は変わらないので送り直さない
        #expect(arrivals.count == 1)
        #expect(arrivals.allSatisfy { actions in !actions.contains { if case .setMarkedText = $0 { true } else { false } } })
    }

    // MARK: - 点数を足して並べた候補

    /// 「あめ」1 文節．Zenzai の変換の候補は 雨・亜目・天
    private func wideConverter() -> FakeConverter {
        FakeConverter(["あめ": [("雨", nil), ("亜目", nil), ("天", nil)]], clauses: ["あめ": [("雨", 2), ("飴", 2)]])
    }

    @Test("一覧では，合議が点数を足して並べた候補を，その順のまま先頭に出す(検証木の点数では並べ替えない)")
    func listFollowsRanking() {
        let fake = wideConverter()
        let fuser = FakeCandidateFuser(converter: fake, results: [:])
        fuser.rankings = ["あめ": ["飴", "雨", "天"]]
        // 検証木の点数は 亜目 > 天 > 雨 > 飴．並べた 3 つの順には使わず，残りの候補だけを並べ替える
        let scorer = FakeCandidateScorer(["雨": -5, "飴": -9, "天": -3, "亜目": -1])
        let harness = Harness(converter: fake, settings: listSettings, scorer: scorer, fusing: fuser)
        harness.type("ame")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(4).map(\.text) == ["飴", "雨", "天", "亜目"])
        #expect(scorer.requests.allSatisfy { !$0.texts.contains("雨") && !$0.texts.contains("天") })
    }

    @Test("止まったときの表示を出したあとの Space でも，点数の順に並べる")
    func rankingAppliesAfterSettling() {
        let fake = wideConverter()
        let fuser = FakeCandidateFuser(converter: fake, results: [:])
        fuser.rankings = ["あめ": ["飴", "雨", "天"]]
        let harness = Harness(converter: fake, settings: liveListSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        #expect(harness.marked.text == "雨")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(3).map(\.text) == ["飴", "雨", "天"])
        #expect(harness.marked.text == "飴")
    }

    @Test("打鍵が止まったあとに並べ終えたら表示を出し直し，Space の一覧の先頭は見えている文と同じ")
    func rankingRerendersSettledSentence() {
        let fake = wideConverter()
        let fuser = FakeCandidateFuser(converter: fake, results: [:])
        fuser.rankings = ["あめ": ["飴", "雨", "天"]]
        let harness = Harness(converter: fake, settings: liveListSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.forEach { $0() }
        #expect(harness.marked.text == "飴")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(3).map(\.text) == ["飴", "雨", "天"])
        #expect(harness.marked.text == "飴")
        // Esc で読みに戻すと読みのまま見せ，次の Space は同じ並びになる
        harness.press(.escape)
        #expect(harness.marked.text == "あめ")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(3).map(\.text) == ["飴", "雨", "天"])
    }
}
