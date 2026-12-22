import HajimeDomain
import Testing

@testable import HajimeApplication

/// 場面のウィンドウを，製品の候補のウィンドウの中身にする処理
struct OnboardingPanelTests {
    private let guide: OnboardingGuide

    init() throws {
        guide = try OnboardingGuide.load()
    }

    /// ページの場面に出るもの(change の設定だけを変える)
    private func panels(_ id: String, _ change: [String: JSONValue] = [:]) throws -> [OnboardingPanel] {
        let page = try #require(guide.pages.first { $0.id == id })
        var settings = DefaultSettings.settings
        for (name, value) in change { #expect(OnboardingValues.write(value, to: name, in: &settings)) }
        let values = OnboardingValues(today: .init(year: 2026, month: 1, day: 5))
        let get: OnboardingPlayer.Get = { values.shown($0, on: page, in: settings) }
        let builder = OnboardingPanelBuilder(guide: guide, page: page, get: get)
        let pace = OnboardingPlayer.Pace(keystroke: 95, press: 380, hold: 900, lead: 200, meter: 150)
        return OnboardingPlayer(page: page, pace: pace).frames(get).compactMap { frame in frame.panel.map { ($0, builder.panel($0)) } }.map { source, panel in
            guard let panel else {
                Issue.record("\(id) に作れないウィンドウがあります")
                return .reading("")
            }
            return panel
        }
    }

    @Test("どのページのどの表示の設定でも，すべてのウィンドウを作れる", arguments: ["automatic", "segmentList", "list"])
    func buildsEverything(presentation: String) throws {
        for page in guide.pages { _ = try panels(page.id, ["candidatePresentation": .string(presentation)]) }
    }

    private func trees(_ panels: [OnboardingPanel]) -> [LatticePanel] {
        panels.compactMap { if case .tree(let panel) = $0 { panel } else { nil } }
    }

    // 候補の中身は本物のエンジンから作り直すので，ここには書かない

    @Test("ツリー表示は選んでいる候補を幹に出し，候補の数は設定に合わせる")
    func tree() throws {
        let panel = try #require(trees(panels("theme")).last { !$0.trunkFocused })
        let focused = try #require(panel.columns.first { $0.isFocused })
        #expect(focused.text == focused.alternatives[try #require(focused.selectedAlternative)])
        for panel in try trees(panels("theme", ["branchCandidatesPerPage": .number(3)])) {
            #expect(panel.columns.allSatisfy { $0.alternatives.count <= 3 })
            #expect(panel.total >= panel.pageSize)
        }
    }

    @Test("候補の全体の数と，候補の先の丸は，書いてあればそのとおりに出す")
    func totalsAndStations() throws {
        let page = try #require(guide.pages.first)
        let builder = OnboardingPanelBuilder(guide: guide, page: page) { OnboardingValues.value($0, in: DefaultSettings.settings) }
        var source: [String: JSONValue] = ["k": .string("tree"), "seg": .array([.string("ア")]), "a": .array([.string("ア"), .string("イ")]), "f": .number(0)]
        let plain = try #require(builder.panel(.object(source)).map { trees([$0]) }?.first)
        #expect(plain.total == 2 && plain.detail == nil)
        source["n"] = .number(12)
        source["st"] = .array([.string(IndicatorLabels.branchMeaningTitle), .string(IndicatorLabels.branchMacroTitle)])
        let full = try #require(builder.panel(.object(source)).map { trees([$0]) }?.first)
        #expect(full.total == 12)
        #expect(full.detail?.stations.map(\.kind) == [.meaning, .macro])
        #expect(full.detail?.current == nil)
        // 開いた丸(t)は，出ている丸の中の位置．出さない設定の丸を除くと，位置もずれる
        source["d"] = .object(["t": .number(1), "items": .array([.string("ウ")]), "s": .number(0), "n": .number(4), "g": .number(2), "gn": .number(3)])
        let opened = try #require(builder.panel(.object(source)).map { trees([$0]) }?.first?.detail)
        #expect(opened.current == 1 && opened.items == ["ウ"] && opened.total == 4 && opened.group == 2 && opened.groupCount == 3)
        func detail(without setting: String) throws -> BranchDetail {
            var settings = DefaultSettings.settings
            #expect(OnboardingValues.write(.bool(false), to: setting, in: &settings))
            let builder = OnboardingPanelBuilder(guide: guide, page: page) { [settings] in OnboardingValues.value($0, in: settings) }
            return try #require(builder.panel(.object(source)).map { trees([$0]) }?.first?.detail)
        }
        #expect(try detail(without: "homophoneNotes").current == 0)
        #expect(try detail(without: "conversionMacros").current == nil)
        #expect(try detail(without: "conversionMacros").items.isEmpty)
    }

    @Test("打ち直している文節と，表現の指摘と，候補の説明")
    func editingAndNotes() throws {
        let page = try #require(guide.pages.first)
        let builder = OnboardingPanelBuilder(guide: guide, page: page) { OnboardingValues.value($0, in: DefaultSettings.settings) }
        var source: [String: JSONValue] = ["k": .string("tree"), "seg": .array([.string("あ")]), "a": .array([.string("ア"), .string("イ")]), "f": .number(0),
                                           "lv": .string("cand"), "s": .number(1), "pos": .number(6), "n": .number(9), "use": .string("指摘"),
                                           "ann": .object(["0": .string("札")]), "det": .object(["1": .string("名前")])]
        let panel = try #require(builder.panel(.object(source)).map { trees([$0]) }?.first)
        #expect(panel.position == 6 && panel.columns[0].text == "イ" && panel.columns[0].usageNote == "指摘")
        #expect(panel.columns[0].alternativeNotes == ["札", nil] && panel.columns[0].alternativeDetails == [nil, "名前"])
        source["edit"] = .bool(true)
        let editing = try #require(builder.panel(.object(source)).map { trees([$0]) }?.first)
        #expect(editing.columns[0].isEditing && editing.columns[0].text == "あ" && editing.columns[0].selectedAlternative == nil)
    }

    @Test("コマンドは本物の候補と同じ印にする")
    func commands() throws {
        let columns = try trees(panels("commands")).flatMap(\.columns)
        #expect(columns.contains { $0.alternativeCommands.contains(.openApplication) })
        #expect(!columns.contains { $0.alternatives.contains { $0.hasPrefix(DefaultSettings.commandCandidateMark) } })
    }

    @Test("表は列の数の設定に合わせ，パレットは選んでいる文字を指す")
    func gridAndPalette() throws {
        guard case .list(let grid)? = try panels("grid", ["candidateGridColumns": .number(2)]).last else { Issue.record("表ではない"); return }
        #expect(grid.columnLength == DefaultSettings.settings.listCandidatesPerPage && grid.columnCount == 2)
        guard case .palette(let palette)? = try panels("symbol-palette").last, let selection = palette.selection else { Issue.record("パレットではない"); return }
        #expect(palette.rows[selection.row].cells[selection.column].isPinned)
        #expect(palette.modes.first { $0.isSelected }?.kind == .kaomoji)
    }
}
