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

    @Test("止まったときの表示を出したあとの Space は，求め終えていなかった合議で第 1 候補を替えず，2 番目に置く")
    func spaceKeepsSettledSentence() {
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
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["雨", "飴"])
        #expect(harness.marked.text == "雨")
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

    @Test("止まったときの表示のあとの Space で第 1 候補を替えなかったら，Esc のあとの Space でも同じ第 1 候補になる")
    func escapeKeepsSettledSentence() {
        let fake = converter()
        let fuser = FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)])
        let harness = Harness(converter: fake, settings: liveSettings, fusing: fuser)
        harness.rerenderOnArrival()
        harness.type("ame")
        harness.settle()
        #expect(harness.marked.text == "雨")
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["雨"])
        harness.press(.escape)
        harness.press(.space)
        #expect(harness.lattice?.columns.map(\.text) == ["雨"])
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
}
