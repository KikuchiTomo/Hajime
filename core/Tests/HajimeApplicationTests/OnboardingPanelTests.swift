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

    @Test("ツリー表示は選んでいる候補を幹に出し，候補の数は設定に合わせる")
    func tree() throws {
        guard case .tree(let panel)? = try panels("theme").last else { Issue.record("ツリー表示ではない"); return }
        #expect(panel.columns[1].text == "取る")
        #expect(panel.columns[1].selectedAlternative == 1)
        #expect(!panel.trunkFocused)
        guard case .tree(let few)? = try panels("theme", ["branchCandidatesPerPage": .number(3)]).last else { Issue.record("ツリー表示ではない"); return }
        #expect(few.columns[1].alternatives.count == 3)
    }

    @Test("コマンドと絵文字は本物の候補と同じ印にする")
    func marks() throws {
        guard case .tree(let commands)? = try panels("commands").last(where: { if case .tree = $0 { true } else { false } }) else { Issue.record("無い"); return }
        #expect(commands.columns[0].alternativeCommands.contains(.openApplication))
        #expect(!commands.columns[0].alternatives.contains { $0.hasPrefix(DefaultSettings.commandCandidateMark) })
        #expect(commands.columns[0].selectedAlternative == 1)
        guard case .tree(let emoji)? = try panels("emoji").first else { Issue.record("無い"); return }
        #expect(emoji.columns[0].alternativeDetails.contains("ビールジョッキ"))
    }

    @Test("表は列の数の設定に合わせ，パレットは選んでいる文字を指す")
    func gridAndPalette() throws {
        guard case .list(let grid)? = try panels("grid", ["candidateGridColumns": .number(2)]).last else { Issue.record("表ではない"); return }
        #expect(grid.entries.count == 18 && grid.columnLength == 9)
        guard case .palette(let palette)? = try panels("symbol-palette").last, let selection = palette.selection else { Issue.record("パレットではない"); return }
        let cell = palette.rows[selection.row].cells[selection.column]
        #expect(cell.text == "m(_ _)m" && cell.isPinned)
        #expect(palette.modes.first(where: \.isSelected)?.kind == .kaomoji)
    }
}
