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

    @Test("打鍵が止まったあとに合議が第 1 候補を入れ替えたら，見えている文も入れ替え，Enter で同じ文を確定する")
    func showsWhatEnterCommits() {
        let fake = converter()
        let harness = Harness(converter: fake, fusing: FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)]))
        harness.type("ame")
        harness.settle()
        #expect(harness.marked.text == "雨")
        harness.warm()
        #expect(harness.marked.text == "飴")
        harness.press(.enter)
        #expect(harness.committed == "飴")
    }

    @Test("合議が終わる前に Enter を押したら，見えている文をそのまま確定する")
    func enterBeforeFusionFinishes() {
        let fake = converter()
        let harness = Harness(converter: fake, fusing: FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)]))
        harness.type("ame")
        harness.settle()
        harness.session.latticeWarmingSteps.first?()
        #expect(harness.session.refreshAfterFusion(context: harness.context).isEmpty)
        harness.press(.enter)
        #expect(harness.committed == "雨")
    }

    @Test("合議が第 1 候補を入れ替えなければ，表示を出し直さない．入れ替えたときも出し直すのは 1 回だけ", arguments: [(false, 0), (true, 1)])
    func refreshesOnlyWhenReplaced(adopted: Bool, expected: Int) {
        let fake = converter()
        let harness = Harness(converter: fake, fusing: FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", adopted)]))
        harness.type("ame")
        harness.settle()
        var refreshed = 0
        for step in harness.session.latticeWarmingSteps {
            step()
            if !harness.session.refreshAfterFusion(context: harness.context).isEmpty { refreshed += 1 }
        }
        #expect(refreshed == expected)
    }

    @Test("出し直したあとに打ち足しても，消しても，確定を取り消しても，見えている文と確定する文がそろう")
    func staysConsistentAfterRefresh() {
        let fake = converter()
        fake.table["あめが"] = [("雨が", nil)]
        let harness = Harness(converter: fake, fusing: FakeCandidateFuser(converter: fake, results: ["あめ": ("飴", true)]))
        harness.type("ame")
        harness.settle()
        harness.warm()
        harness.type("ga")
        harness.settle()
        harness.warm()
        #expect(harness.marked.text == "雨が")
        harness.press(.backspace)
        harness.settle()
        harness.warm()
        #expect(harness.marked.text == "飴")
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
        #expect(harness.committed.isEmpty)
    }
}
