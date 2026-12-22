import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("変換中の矢印キーの動きの設定と，変換マクロのショートカット(R-17・R-22)")
struct ConvertingArrowStyleScenarioTests {
    private static let macroID = "6A0C9E10-1B2D-4F3A-8C5D-0000000000A1"
    private static let secondMacroID = "6A0C9E10-1B2D-4F3A-8C5D-0000000000A2"

    private func twoSegments() -> FakeConverter {
        let converter = FakeConverter(["きょうはいい": [("今日はいい", nil)], "きょうは": [("今日は", nil)], "いい": [("良い", nil), ("いい", nil)]])
        converter.words["きょうはいい"] = [
            Candidate.Word(text: "今日", readingCount: 3), Candidate.Word(text: "はいい", readingCount: 3, startsWithParticle: true),
        ]
        return converter
    }

    /// 2 つの文節に分かれる文を変換し，先頭の候補にいる状態の試験の場(先の枝は変換マクロの丸がある)
    private func harness(_ style: ConvertingArrowStyle, hasBranch: Bool = true) -> Harness {
        var settings = DefaultSettings.settings
        settings.convertingArrowStyle = style
        settings.conversionMacros = hasBranch
        settings.branchStartsOnTrunk = false
        settings.initialFocus = .start
        let harness = Harness(converter: twoSegments(), settings: settings, branchStations: true)
        harness.type("kyouhaii")
        harness.press(.space)
        return harness
    }

    private func focusedIndex(_ harness: Harness) -> Int? {
        harness.lattice?.columns.firstIndex(where: \.isFocused)
    }

    @Test("意味・連想・マクロへ(なければ次の文節へ): 候補の上の → は丸があれば先の枝へ入り，丸が無ければ次の文節へ移る")
    func automaticIsUnchanged() {
        let withBranch = harness(.automatic)
        withBranch.press(.right)
        #expect(withBranch.lattice?.detail?.current == 0 && focusedIndex(withBranch) == 0)
        let withoutBranch = harness(.automatic, hasBranch: false)
        withoutBranch.press(.right)
        #expect(withoutBranch.lattice?.detail == nil && focusedIndex(withoutBranch) == 1)
    }

    @Test("常に次の文節へ(既定): 丸があっても → は次の文節，← は前の文節．先の枝へは連想変換のキー(⇧↑)でだけ入る．入ったあとの矢印は今のまま")
    func alwaysSegment() {
        #expect(DefaultSettings.settings.convertingArrowStyle == .segment)
        let harness = harness(.segment)
        harness.press(.right)
        #expect(focusedIndex(harness) == 1 && harness.lattice?.detail?.current == nil)
        // 幹の上の ← → も文節を移る
        harness.press(.left)
        #expect(focusedIndex(harness) == 0 && harness.lattice?.detail?.current == nil)
        // 枝へは連想変換のキーで入り，入ったあとの → は次の丸へ(最後の丸で止まる)，← は前の丸へ移る
        harness.press(.up, .shift)
        #expect(harness.lattice?.detail?.current == 0)
        harness.press(.left)
        #expect(harness.lattice?.detail?.current == nil && focusedIndex(harness) == 0)
        // 枝を左へ出していても，文節の向きは変わらない
        harness.session.branchMirrored = true
        harness.press(.right)
        #expect(focusedIndex(harness) == 1 && harness.lattice?.detail?.current == nil)
    }

    @Test("常に枝へ: 候補の上と幹の上の → はいつも先の枝へ入る．← は前の文節．文節は Tab でも移る．丸が無ければ → は何もしない")
    func alwaysBranch() {
        let harness = harness(.branch)
        harness.press(.tab)
        #expect(focusedIndex(harness) == 1)
        harness.press(.left)
        #expect(focusedIndex(harness) == 0)
        // 幹の上の → も先の枝へ入る
        harness.press(.right)
        #expect(harness.lattice?.detail?.current == 0 && focusedIndex(harness) == 0)

        let none = self.harness(.branch, hasBranch: false)
        none.press(.right)
        #expect(none.lastResult.handled && none.lattice?.detail == nil && focusedIndex(none) == 0)
        none.press(.tab)
        #expect(focusedIndex(none) == 1)
    }

    @Test("常に枝へ: 枝を左へ出しているときは，← が先の枝へ入り，→ が次の文節になる")
    func alwaysBranchMirrored() {
        let harness = harness(.branch)
        harness.session.branchMirrored = true
        harness.press(.right)
        #expect(focusedIndex(harness) == 1 && harness.lattice?.detail?.current == nil)
        harness.press(.left)
        #expect(harness.lattice?.detail?.current == 0)
    }

    // MARK: - 変換マクロのショートカット

    /// どのひな形の表でも，変換中に割り当ての無いキー(⌃Y)．⌃K は標準の表の「カタカナに」なので，表が先に使う
    private static let freeShortcut = KeyStroke(.character("y"), control: true)

    private func macroHarness(_ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.macros = [
            ConversionMacro(id: Self.macroID, pattern: "「{text}」", shortcut: Self.freeShortcut),
            ConversionMacro(id: Self.secondMacroID, pattern: "『{text}』", shortcut: Self.freeShortcut),
        ]
        change(&settings)
        let converter = FakeConverter(["うつくしい": [("美しい", nil), ("美しき", nil)]], clauses: ["うつくしい": [("美しい", 5), ("美しき", 5)]])
        let harness = Harness(converter: converter, settings: settings, branchStations: true)
        harness.type("utukusii")
        harness.press(.space)
        return harness
    }

    @Test("ショートカットを押すと，選んでいる候補にマクロをかけた結果をその文節に採る．全文は確定しない．同じキーのマクロは上のものを使う")
    func shortcutAdoptsResult() {
        let harness = macroHarness()
        harness.press(.character("y"), .control)
        #expect(harness.marked.text == "「美しい」")
        #expect(harness.committed.isEmpty && harness.lattice != nil)
        harness.press(.enter)
        #expect(harness.committed == "「美しい」")
    }

    @Test("選んでいる候補が 2 番目なら，その候補にかける")
    func shortcutUsesSelectedCandidate() {
        let harness = macroHarness()
        harness.press(.space)
        harness.press(.character("y"), .control)
        #expect(harness.marked.text == "「美しき」")
    }

    @Test("マクロをオフにするか，変換マクロをオフにすると，ショートカットは効かない")
    func disabledShortcutDoesNothing() {
        let off = macroHarness {
            $0.macros[0].isEnabled = false
            $0.macros[1].isEnabled = false
        }
        off.press(.character("y"), .control)
        #expect(off.marked.text == "美しい" && off.committed.isEmpty)
        let secondOnly = macroHarness { $0.macros[0].isEnabled = false }
        secondOnly.press(.character("y"), .control)
        #expect(secondOnly.marked.text == "『美しい』")
        let allOff = macroHarness { $0.conversionMacros = false }
        allOff.press(.character("y"), .control)
        #expect(allOff.marked.text == "美しい")
    }

    @Test("キー設定の表の変換中の行を先に使う．ショートカットの重なりは，表のコマンドか上のマクロとして知らせる")
    func keymapWins() {
        var settings = DefaultSettings.settings
        let right = ConversionMacro(id: Self.macroID, pattern: "「{text}」", shortcut: KeyStroke(.right))
        settings.macros = [right]
        let conflict = ConversionMacros.conflict(of: right, in: settings.macros, keymap: settings.keymap)
        #expect(conflict == .keymap(.enterBranch))
        let free = ConversionMacro(id: Self.secondMacroID, pattern: "『{text}』", shortcut: Self.freeShortcut)
        #expect(ConversionMacros.conflict(of: free, in: [free], keymap: settings.keymap) == nil)
        let first = ConversionMacro(id: Self.macroID, pattern: "「{text}」", shortcut: free.shortcut)
        #expect(ConversionMacros.conflict(of: free, in: [first, free], keymap: settings.keymap) == .macro(id: Self.macroID))
        #expect(ConversionMacros.conflict(of: first, in: [first, free], keymap: settings.keymap) == nil)
        for preset in KeymapPreset.allCases {
            #expect(ConversionMacros.conflict(of: free, in: [free], keymap: preset.keymap) == nil, "\(preset)")
        }
    }

    @Test("キー設定の表の「いつでも」の行も，マクロのショートカットより先に使う(標準の表の ⌃K は全文をカタカナにする)")
    func anywhereRowWins() {
        let shortcut = KeyStroke(.character("k"), control: true)
        let macro = ConversionMacro(id: Self.macroID, pattern: "「{text}」", shortcut: shortcut)
        #expect(ConversionMacros.conflict(of: macro, in: [macro], keymap: KeymapPreset.standard.keymap) == .keymap(.toKatakana))
        let harness = macroHarness { $0.macros = [macro] }
        harness.press(.character("k"), .control)
        #expect(harness.marked.text == "ウツクシイ")
    }

    @Test("文字を打てなくなるキーはショートカットにできない．ショートカットは設定の読み書きで残る")
    func shortcutIsStoredAndValidated() throws {
        #expect(!ConversionMacro.canBind(KeyStroke(.character("k"))))
        #expect(!ConversionMacro.canBind(KeyStroke(.leftOption)))
        #expect(ConversionMacro.canBind(KeyStroke(.function(5))))
        var settings = DefaultSettings.settings
        settings.macros = [ConversionMacro(id: Self.macroID, pattern: "「{text}」", shortcut: KeyStroke(.character("k"))),
                           ConversionMacro(id: Self.secondMacroID, pattern: "『{text}』", shortcut: KeyStroke(.character("k"), control: true))]
        settings.clampToValidRanges()
        #expect(settings.macros.map(\.shortcut) == [nil, KeyStroke(.character("k"), control: true)])
        let data = try JSONEncoder().encode(settings.macros)
        #expect(try JSONDecoder().decode([ConversionMacro].self, from: data) == settings.macros)
        // 画面で空にしたショートカット(空の文字列)は無しとして読む
        let empty = try JSONDecoder().decode(ConversionMacro.self, from: Data(#"{"pattern":"「{text}」","shortcut":""}"#.utf8))
        #expect(empty.shortcut == nil)
    }
}
