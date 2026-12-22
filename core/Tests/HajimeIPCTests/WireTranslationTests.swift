import HajimeApplication
import HajimeDomain
import HajimeIPC
import Testing

@Suite("通信の型と core の型の置き換え")
struct WireTranslationTests {
    private let noModifiers = WireModifiers(shift: false, control: false, alt: false)

    @Test("DLL から来たキーを core のキーにする．Alt は option にあたる")
    func keyEvent() {
        let wire = WireKeyInput(key: .character(text: "A"), modifiers: WireModifiers(shift: true, control: false, alt: true), keyLabel: "a", isKeypad: false)
        #expect(KeyEvent(wire) == KeyEvent(.character("A"), modifiers: [.shift, .option], keyLabel: "a"))
        #expect(KeyEvent(WireKeyInput(key: .function(number: 7), modifiers: noModifiers, isKeypad: false)) == KeyEvent(.function(7)))
        #expect(KeyEvent(WireKeyInput(key: .hankakuZenkaku, modifiers: noModifiers, isKeypad: false)) == KeyEvent(.hankakuZenkaku))
    }

    @Test("入力中の文字の区間の印(変換の見直しで割れた所)を通信の型に運び，下線の種類は今までの値のままにする")
    func segmentMark() {
        let marked = MarkedText([.init("伊藤", style: .converted), .init("移動", style: .correction, mark: .disputed), .init("します", style: .converted)])
        let routed = RoutedActions([.setMarkedText(marked)], anchor: nil)
        #expect(routed.edits == [.setComposition(segments: [
            WireTextSegment(text: "伊藤", style: .converted),
            WireTextSegment(text: "移動", style: .correction, mark: .disputed),
            WireTextSegment(text: "します", style: .converted),
        ], caret: nil, panelAnchor: nil, replacedLength: nil)])
    }

    @Test("1 文字にならない文字のキーは受け取らない")
    func invalidCharacter() {
        #expect(KeyEvent(WireKeyInput(key: .character(text: ""), modifiers: noModifiers, isKeypad: false)) == nil)
        #expect(KeyEvent(WireKeyInput(key: .character(text: "ab"), modifiers: noModifiers, isKeypad: false)) == nil)
    }

    @Test("アプリの種類は設定のアプリごとの決まりで選び，パスワード欄では前の文字列を捨てる")
    func context() {
        var settings = Settings()
        settings.profileRules = [ProfileRule(applicationPrefix: "windowsterminal.exe", profile: .terminal)]
        let terminal = InputContext(WireFieldContext(applicationId: "windowsterminal.exe", isSecure: false, precedingText: "ls "), settings: settings)
        #expect(terminal.profile == .terminal)
        #expect(terminal.precedingText == "ls ")
        let secure = InputContext(WireFieldContext(applicationId: "notepad.exe", isSecure: true, precedingText: "秘密"), settings: settings)
        #expect(secure.profile == .standard)
        #expect(secure.isSecure)
        #expect(secure.precedingText == nil)
        // 打った内容を覚えない欄かは，知らせない前の版の DLL では false
        #expect(!terminal.isPrivate)
        #expect(InputContext(WireFieldContext(isSecure: false, isPrivate: true), settings: settings).isPrivate)
    }

    @Test("ClientAction を DLL・候補ウィンドウ・エンジンの受け持ちに分ける")
    func routing() {
        let anchor = WireRect(x: 1, y: 2, width: 3, height: 4)
        let routed = RoutedActions([
            .commit("確定"),
            .setMarkedText(MarkedText([.init("にほん", style: .reading), .init("語", style: .focused)])),
            .showCandidates(CandidatePanel(variants: [], selectedVariant: nil, entries: [.init(text: "日本", annotation: nil)], selectedEntry: 0,
                                           focus: .candidate, position: 1, total: 1, note: nil)),
            .selectMode(.direct),
            .hideCandidates,
            .toggleLiveConversion,
            .showModeIndicator(.direct),
        ], anchor: anchor)
        #expect(routed.edits == [
            .commit(text: "確定"),
            .setComposition(segments: [WireTextSegment(text: "にほん", style: .reading), WireTextSegment(text: "語", style: .focused)], caret: nil, panelAnchor: nil, replacedLength: nil),
            .selectMode(mode: .direct),
        ])
        #expect(routed.ui == [
            .showCandidates(list: WireCandidateList(variants: [], selectedVariant: nil, entries: [WireCandidateEntry(text: "日本", annotation: nil)],
                                                    selectedEntry: 0, focus: .candidate, position: 1, total: 1, note: nil), anchor: anchor),
            .hide,
            .showMode(mode: .direct, anchor: anchor, label: nil),
        ])
        #expect(routed.host == [.toggleLiveConversion])
    }

    @Test("一覧や分岐図を出したままモードを切り替えたときは，モードの表示で消さない．一覧も分岐図も出さないときは，モードの表示を送る")
    func modeKeepsPanel() {
        let lattice = LatticePanel(columns: [LatticePanel.Column(text: "猫", alternatives: ["猫"], selectedAlternative: 0, isFocused: true, isUncertain: false, shorter: nil)])
        let kept = RoutedActions([.showLattice(lattice), .showModeIndicator(.direct)], anchor: nil)
        #expect(kept.ui.count == 1)
        #expect({ if case .showBranchMap = kept.ui.first { true } else { false } }())
        let hidden = RoutedActions([.hideCandidates, .selectMode(.direct), .showModeIndicator(.direct)], anchor: nil)
        #expect(hidden.ui == [.hide, .showMode(mode: .direct, anchor: nil, label: nil)])
    }

    @Test("予測のウィンドウは組み立て中の文字全体の位置を基準に送り，知らせない DLL では候補のウィンドウと同じ基準にする．nil はウィンドウを消す")
    func prediction() {
        let anchor = WireRect(x: 1, y: 2, width: 3, height: 4)
        let composition = WireRect(x: 1, y: 2, width: 40, height: 4)
        let prediction = Prediction(typed: "エピ", completion: "ソード", key: "Tab")
        #expect(RoutedActions([.showPrediction(prediction)], anchor: anchor, composition: composition).ui
            == [.showPrediction(prediction: WirePrediction(typed: "エピ", completion: "ソード", key: "Tab"), anchor: composition)])
        #expect(RoutedActions([.showPrediction(prediction)], anchor: anchor).ui
            == [.showPrediction(prediction: WirePrediction(typed: "エピ", completion: "ソード", key: "Tab"), anchor: anchor)])
        #expect(RoutedActions([.showPrediction(nil)], anchor: anchor).ui == [.showPrediction(prediction: nil, anchor: anchor)])
    }

    @Test("読みのウィンドウは組み立て中の文字全体の位置を基準に送り，知らせない DLL では候補のウィンドウと同じ基準にする．nil はウィンドウを消す")
    func reading() {
        let anchor = WireRect(x: 1, y: 2, width: 3, height: 4)
        let composition = WireRect(x: 1, y: 2, width: 40, height: 4)
        #expect(RoutedActions([.showReading("きょうは")], anchor: anchor, composition: composition).ui
            == [.showReading(reading: "きょうは", anchor: composition)])
        #expect(RoutedActions([.showReading("きょうは")], anchor: anchor).ui == [.showReading(reading: "きょうは", anchor: anchor)])
        let hidden = RoutedActions([.showReading(nil)], anchor: anchor)
        #expect(hidden.ui == [.showReading(reading: nil, anchor: anchor)])
        // 入力先(DLL)には何も送らない
        #expect(hidden.edits.isEmpty && hidden.host.isEmpty)
    }

    @Test("候補のウィンドウを文節にそろえる位置は，組み立て中の文字の書き換えに添えて DLL に送る")
    func panelAnchor() {
        var panel = CandidatePanel(variants: [], selectedVariant: nil, entries: [.init(text: "仮名", annotation: nil)], selectedEntry: nil,
                                   focus: .candidate, position: 0, total: 1, note: nil)
        panel.anchor = 3
        let routed = RoutedActions([
            .setMarkedText(MarkedText([.init("今日は", style: .converted), .init("かな", style: .reading)])),
            .showCandidates(panel),
        ], anchor: nil)
        #expect(routed.edits == [
            .setComposition(segments: [WireTextSegment(text: "今日は", style: .converted), WireTextSegment(text: "かな", style: .reading)],
                            caret: nil, panelAnchor: 3, replacedLength: nil),
        ])
    }

    @Test("分岐図は文節の内容をそのまま運ぶ")
    func branchMap() {
        var column = LatticePanel.Column(text: "今日は", alternatives: ["今日は", "京は"], selectedAlternative: 1, isFocused: true, isUncertain: true, shorter: "今日")
        column.alternativeNotes = [nil, "修正"]
        column.sourceName = "医療"
        column.isCorrected = true
        let hint = WireKeyHint(keys: "Shift+←", label: "今日")
        let routed = RoutedActions([.showLattice(LatticePanel(columns: [column], position: 1, total: 2, note: .info("案内")))], anchor: nil, hints: { _ in [hint] })
        guard case .showBranchMap(let map, let anchor) = routed.ui.first else {
            Issue.record("分岐図の指示にならない")
            return
        }
        #expect(anchor == nil)
        #expect(map.hints == [hint])
        #expect(map.note?.text == "案内")
        #expect(map.columns.first?.selectedAlternative == 1)
        #expect(map.columns.first?.alternativeNotes == [nil, "修正"])
        #expect(map.columns.first?.sourceName == "医療")
        #expect(map.columns.first?.isCorrected == true)
        // コマンドの候補が無い文節では，種類の並びを送らない
        #expect(map.columns.first?.alternativeCommands == nil)
    }

    @Test("コマンドの候補の種類を，一覧の行と分岐図の枝ごとに運ぶ")
    func commandKinds() {
        let entries = [CandidatePanel.Entry(text: "クロード", annotation: nil),
                       CandidatePanel.Entry(text: "Claude を開く", annotation: CandidatePanel.commandAnnotation, command: .openApplication)]
        let list = WireCandidateList(CandidatePanel(variants: [], selectedVariant: nil, entries: entries, selectedEntry: 0, focus: .candidate,
                                                    position: 1, total: 2, note: nil))
        #expect(list.entries.map(\.command) == [nil, .openApplication])
        var column = LatticePanel.Column(text: "クロード", alternatives: ["クロード", "サイトを開く"], selectedAlternative: 0, isFocused: true, isUncertain: false)
        column.alternativeCommands = [nil, .openURL]
        let map = WireBranchMap(LatticePanel(columns: [column]), hints: [])
        #expect(map.columns.first?.alternativeCommands == [nil, .openURL])
        #expect(LauncherCommand.Kind.allCases.map { WireCommandKind($0).rawValue } == LauncherCommand.Kind.allCases.map(\.rawValue))
    }

    @Test("絵文字の名前を，一覧の行と分岐図の枝ごとに運ぶ．添えるものが無い枝では並びを送らない")
    func emojiNames() {
        let entries = [CandidatePanel.Entry(text: "猫", annotation: nil), CandidatePanel.Entry(text: "🐈", annotation: nil, detail: "ネコ")]
        let list = WireCandidateList(CandidatePanel(variants: [], selectedVariant: nil, entries: entries, selectedEntry: 0, focus: .candidate,
                                                    position: 1, total: 2, note: nil))
        #expect(list.entries.map(\.detail) == [nil, "ネコ"])
        var column = LatticePanel.Column(text: "猫", alternatives: ["猫", "🐈"], selectedAlternative: 0, isFocused: true, isUncertain: false)
        #expect(WireBranchMap(LatticePanel(columns: [column]), hints: []).columns.first?.alternativeDetails == nil)
        column.alternativeDetails = [nil, "ネコ"]
        #expect(WireBranchMap(LatticePanel(columns: [column]), hints: []).columns.first?.alternativeDetails == [nil, "ネコ"])
    }

    @Test("候補の中の直した部分の位置は，Unicode のスカラー値の数で運ぶ(Rust の char と合わせる)")
    func correctedRangeInScalars() {
        // 「が」+ 結合の濁点(2 スカラーで 1 文字)のあとに直した「良い」がある
        let entry = CandidatePanel.Entry(text: "か\u{3099}良い", annotation: nil, corrected: 1..<3)
        let list = WireCandidateList(CandidatePanel(variants: [], selectedVariant: nil, entries: [entry], selectedEntry: 0, focus: .candidate,
                                                    position: 1, total: 1, note: nil))
        #expect(list.entries.first?.correctedStart == 2)
        #expect(list.entries.first?.correctedLength == 2)
    }

    @Test("組み立てていないときに受け取るキーは，キー設定の表の今の状態のもの")
    func consumedKeys() {
        let keymap = KeymapPreset.standard.keymap
        let direct = WireSessionState(mode: .direct, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil)
        #expect(direct.consumedKeys.contains(WireKeyChord(key: .kana, modifiers: noModifiers)))
        #expect(direct.consumedKeys.contains(WireKeyChord(key: .yen, modifiers: noModifiers)))
        #expect(!direct.consumedKeys.contains(WireKeyChord(key: .space, modifiers: noModifiers)))
        let idle = WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, spaceWidth: .fullwidth)
        #expect(idle.consumedKeys.contains(WireKeyChord(key: .space, modifiers: noModifiers)))
        let composing = WireSessionState(mode: .japanese, isComposing: true, keymap: keymap, wakeAfterMilliseconds: 300)
        #expect(composing.consumedKeys.isEmpty)
        #expect(composing.wakeAfterMilliseconds == 300)
    }

    @Test("IME を使わないアプリ(除外設定)では，モードを英数と伝え，受け取るキーを IME の機能を呼ぶキーだけにする", arguments: KeymapPreset.allCases)
    func consumedKeysInDirectProfile(preset: KeymapPreset) {
        let keymap = preset.keymap
        let tools = keymap.entries.filter { $0.command.isTool }.compactMap { WireKeyChord($0.stroke) }
        for mode in InputMode.allCases {
            let state = WireSessionState(mode: mode, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil,
                                         undoablePrediction: true, undoableCommit: true, profile: .direct)
            // DLL は日本語のモードで文字のキーを受け取るので，英数と伝える
            #expect(state.mode == .direct)
            #expect(!state.consumedKeys.isEmpty)
            #expect(state.consumedKeys.allSatisfy { tools.contains($0) })
        }
        // パレットや手書きで組み立て中の扱いのあいだは，ほかのアプリと同じくすべてのキーを受け取る
        let composing = WireSessionState(mode: .japanese, isComposing: true, keymap: keymap, wakeAfterMilliseconds: nil, profile: .direct)
        #expect(composing.mode == .japanese)
        #expect(composing.isComposing)
    }

    @Test("R-06: キーを譲る OS では，英数のときと IME を使わないアプリで受け取る IME の機能のキーは，設定を開くキーだけ", arguments: KeymapPreset.allCases)
    func yieldedToolKeys(preset: KeymapPreset) {
        func tools(_ mode: InputMode, _ profile: AppProfile, _ keymap: Keymap) -> Set<KeymapCommand> {
            let state = WireSessionState(mode: mode, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, profile: profile,
                                         takesToolKeysInDirectMode: false)
            return Set(keymap.entries.filter { $0.command.isTool && WireKeyChord($0.stroke).map(state.consumedKeys.contains) == true }.map(\.command))
        }
        let keymap = preset.keymap
        #expect(tools(.direct, .standard, keymap) == [.openSettings])
        #expect(tools(.direct, .terminal, keymap) == [.openSettings])
        #expect(tools(.japanese, .direct, keymap) == [.openSettings])
        #expect(tools(.japanese, .standard, keymap).isSuperset(of: [.openSettings, .emojiPalette, .registerWord, .openMenu]))
        var assigned = keymap
        assigned.entries.append(KeymapEntry(.direct, KeyStroke(.function(7), control: true), .registerWord))
        #expect(tools(.direct, .standard, assigned) == [.openSettings, .registerWord])
    }

    @Test("IME を使わない のほかの扱いのアプリでは，受け取るキーは変わらない", arguments: [AppProfile.programming, .terminal, .imeOff, .imeOn, .remembersMode])
    func consumedKeysInOtherProfiles(profile: AppProfile) {
        let keymap = KeymapPreset.standard.keymap
        for mode in InputMode.allCases {
            // スペース幅が全角のときで比べる(半角の空白をアプリに渡すかは，アプリの扱いで変わる．idleSpace で確かめる)
            var state = WireSessionState(mode: mode, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, profile: profile, spaceWidth: .fullwidth)
            var standard = WireSessionState(mode: mode, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, spaceWidth: .fullwidth)
            state.consumedKeys.removeAll { $0.key == .space }
            standard.consumedKeys.removeAll { $0.key == .space }
            // 英数のモードで表に無いキーを送らなくてよいかだけは，行に打った文字を数えるターミナルで変わる
            #expect(standard.passesUnlistedKeys == (mode == .direct ? true : nil))
            if profile == .terminal {
                #expect(state.passesUnlistedKeys == nil)
                standard.passesUnlistedKeys = nil
            }
            #expect(state == standard)
        }
    }

    @Test("入力していないときの Space は，全角の空白を入れるときだけ受け取る．半角の空白は Space そのものをアプリに渡すので受け取らない",
          arguments: KeymapPreset.allCases)
    func idleSpace(preset: KeymapPreset) {
        let keymap = preset.keymap
        let space = WireKeyChord(key: .space, modifiers: noModifiers)
        let shiftSpace = WireKeyChord(key: .space, modifiers: WireModifiers(shift: true, control: false, alt: false))
        func keys(_ width: CharacterWidth, _ profile: AppProfile = .standard) -> [WireKeyChord] {
            WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, profile: profile, spaceWidth: width).consumedKeys
        }
        // 表に Space と Shift+Space の行があるひな形で確かめる(どのひな形にもある)
        #expect(keymap.command(for: KeyEvent(.space), in: .idle) == .insertSpace)
        #expect(!keys(.halfwidth).contains(space))
        #expect(keys(.fullwidth).contains(space))
        if keymap.command(for: KeyEvent(.space, modifiers: .shift), in: .idle) == .insertAlternateSpace {
            #expect(keys(.halfwidth).contains(shiftSpace))
            #expect(!keys(.fullwidth).contains(shiftSpace))
        }
        // 記号を半角にするアプリでは，設定が全角でも半角の空白になる
        #expect(!keys(.fullwidth, .programming).contains(space))
        // ターミナルでは行の中身を数えるので，これまでどおり受け取る
        #expect(keys(.halfwidth, .terminal).contains(space))
    }

    @Test("英字入力では，入力していないときに受け取るキーは入力モードの切り替えと IME の機能のキーだけ")
    func idleKeysWhenTypingLetters() {
        let keymap = KeymapPreset.standard.keymap
        let state = WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil,
                                     undoablePrediction: true, undoableCommit: true, spaceWidth: .fullwidth, typesLetters: true)
        #expect(!state.consumedKeys.contains(WireKeyChord(key: .space, modifiers: noModifiers)))
        #expect(!state.consumedKeys.contains(WireKeyChord(key: .backspace, modifiers: noModifiers)))
        #expect(!state.consumedKeys.contains(WireKeyChord(key: .henkan, modifiers: noModifiers)))
        #expect(state.consumedKeys.contains(WireKeyChord(key: .hankakuZenkaku, modifiers: noModifiers)))
        #expect(state.consumedKeys.contains(WireKeyChord(key: .character(text: ","), modifiers: WireModifiers(shift: false, control: true, alt: true))))
        #expect(state.consumedKeys.contains(WireKeyChord(key: .yen, modifiers: noModifiers)))
    }

    @Test("予測の確定を取り消すキー(入力文字なしの Backspace)は，取り消せるときだけ受け取る")
    func undoKeyOnlyWhenUndoable() {
        let keymap = KeymapPreset.standard.keymap
        let backspace = WireKeyChord(key: .backspace, modifiers: noModifiers)
        #expect(!WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil).consumedKeys.contains(backspace))
        #expect(WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, undoablePrediction: true)
            .consumedKeys.contains(backspace))
    }

    @Test("確定を取り消すキー(入力文字なしの Ctrl+Backspace)は，取り消せるときだけ受け取る．予測の確定だけを取り消すキーは確定では受け取らない")
    func undoCommitKeyOnlyWhenUndoable() {
        let keymap = KeymapPreset.standard.keymap
        let backspace = WireKeyChord(key: .backspace, modifiers: noModifiers)
        let controlBackspace = WireKeyChord(key: .backspace, modifiers: WireModifiers(shift: false, control: true, alt: false))
        #expect(!WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil).consumedKeys.contains(controlBackspace))
        let undoable = WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, undoableCommit: true)
        #expect(undoable.consumedKeys.contains(controlBackspace))
        #expect(!undoable.consumedKeys.contains(backspace))
    }

    @Test("入力位置の前を置き換えるときは，次の組み立て中の文字に置き換える長さを添える．置き換えられるかは DLL が知らせたときだけ")
    func replacePrecedingText() {
        let routed = RoutedActions([.replacePrecedingText(5), .setMarkedText(MarkedText([.init("えぴ", style: .reading)])), .hideCandidates], anchor: nil)
        #expect(routed.edits == [.setComposition(segments: [WireTextSegment(text: "えぴ", style: .reading)], caret: nil, panelAnchor: nil, replacedLength: 5)])
        #expect(!InputContext(WireFieldContext(isSecure: false), settings: Settings()).canReplacePrecedingText)
        #expect(InputContext(WireFieldContext(isSecure: false, canReplacePrecedingText: true), settings: Settings()).canReplacePrecedingText)
    }

    @Test("入力位置の前の文字列は打ち始めのときだけ頼む")
    func precedingTextLength() {
        let keymap = KeymapPreset.standard.keymap
        let idle = WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil)
        #expect(idle.precedingTextLength == UInt32(DefaultSettings.maximumLeftContextLength))
        let composing = WireSessionState(mode: .japanese, isComposing: true, keymap: keymap, wakeAfterMilliseconds: nil)
        #expect(composing.precedingTextLength == nil)
    }

    @Test("キー配列はローマ字入力と英字入力のときだけ DLL に伝える")
    func keyboardLayout() {
        var settings = DefaultSettings.settings
        #expect(WireSessionState.keyboardLayout(for: settings) == nil)
        settings.keyboardLayout = .dvorak
        #expect(WireSessionState.keyboardLayout(for: settings) == "dvorak")
        settings.inputStyle = .englishAuto
        #expect(WireSessionState.keyboardLayout(for: settings) == "dvorak")
        settings.inputStyle = .kana
        #expect(WireSessionState.keyboardLayout(for: settings) == nil)
    }
}
