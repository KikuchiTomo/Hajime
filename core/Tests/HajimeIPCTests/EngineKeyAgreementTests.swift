import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// DLL(OnTestKeyDown)が手元の状態から出す「受け取る」の答えと，エンジンがキーを処理した結果がそろうことを確かめる．
/// 受け取ると答えたキーをエンジンが受け取らないと，アプリにキーが届かないことがある(ゲームの操作のキーなど)
@MainActor
@Suite("キーを受け取るかどうかの DLL とエンジンの答え")
struct EngineKeyAgreementTests {
    private let settings: FakeSettings
    private let service: EngineService
    private let id: EngineService.ConnectionID

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        let settings = FakeSettings(initial)
        let converter = FakeConverter(["かな": [("仮名", nil)]])
        self.settings = settings
        self.service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) },
            settings: settings,
            ui: { _ in },
            openSettings: { _ in }
        )
        self.id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
    }

    /// キーの行き先
    enum Destination: Equatable {
        /// DLL が受け取らないと答え，エンジンに送らずにアプリに渡した
        case application
        /// DLL が受け取ると答え，エンジンも受け取った
        case engine
        /// DLL が受け取ると答えたのに，エンジンは受け取らなかった(答えの食い違い)
        case disagreed
    }

    /// DLL の filter::consumes(apps/windows/crates/tsf/src/filter.rs)と同じ判断
    private static func consumes(_ state: WireSessionState, _ input: WireKeyInput) -> Bool {
        if state.isComposing { return true }
        if state.consumedKeys.contains(where: { normalized($0.key, $0.modifiers) == normalized(input.key, input.modifiers) }) { return true }
        guard state.mode == .japanese, case .character(let text) = input.key else { return false }
        if state.consumesOnlyLetters == true, !text.allSatisfy({ $0.isASCII && $0.isLetter }) { return false }
        return !input.modifiers.control && !input.modifiers.alt
    }

    private static func normalized(_ key: WireKey, _ modifiers: WireModifiers) -> WireKeyChord {
        guard case .character(let text) = key else { return WireKeyChord(key: key, modifiers: modifiers) }
        let isLetter = text.first?.isLetter ?? false
        return WireKeyChord(key: .character(text: text.lowercased()),
                            modifiers: WireModifiers(shift: modifiers.shift && isLetter, control: modifiers.control, alt: modifiers.alt))
    }

    private static let plain = WireModifiers(shift: false, control: false, alt: false)

    /// アプリに入力先を移し，DLL と同じ手順でキーを順に流す．返すのはキーごとの行き先と，確定した文字列
    private func play(_ keys: [WireKey], application: String, windowClass: String? = nil,
                      mode: WireInputMode? = nil) throws -> (destinations: [Destination], committed: String) {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        let context = WireFieldContext(applicationId: application, isSecure: false)
        var entering = context
        entering.target = windowClass.map { WireTargetInfo(windowClass: $0, hasContext: true, keyboardDisabled: false, emptyContext: false) }
        guard case .edit(_, _, var state) = service.handle(WireRequest(id: 3, body: .activate(session: session, context: entering)), from: id).body else {
            Issue.record("activate に答えない")
            throw CancellationError()
        }
        if let mode, case .edit(_, _, let next) = service.handle(WireRequest(id: 4, body: .setMode(session: session, mode: mode)), from: id).body {
            state = next
        }
        var destinations: [Destination] = []
        var committed = ""
        for key in keys {
            let input = WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false)
            guard Self.consumes(state, input) else {
                destinations.append(.application)
                // ゲームの Enter と Esc は，アプリに渡したあとで DLL がモードを英数にする(filter::returns_to_direct)
                if state.directAfterKeys?.contains(WireKeyChord(key: key, modifiers: Self.plain)) == true,
                   case .edit(_, _, let next) = service.handle(WireRequest(id: 6, body: .setMode(session: session, mode: .direct)), from: id).body {
                    state = next
                }
                continue
            }
            guard case .edit(let handled, let operations, let next) = service.handle(
                WireRequest(id: 5, body: .key(session: session, input: input, context: context)), from: id).body else {
                Issue.record("キーに答えない")
                throw CancellationError()
            }
            state = next
            destinations.append(handled ? .engine : .disagreed)
            for case .commit(let text) in operations { committed += text }
        }
        return (destinations, committed)
    }

    private static func characters(_ text: String) -> [WireKey] {
        text.map { .character(text: String($0)) }
    }

    /// ゲームの操作のキー．移動(WASD)とジャンプ(Space)，決定(Enter)とメニュー(Esc)
    private static let gameKeys: [WireKey] = characters("wasd") + [.space, .enter, .escape]

    @Test("IME を使わないアプリ(除外設定)では，日本語のモードでも操作のキーをすべてアプリに渡す")
    func directProfilePassesGameKeys() throws {
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: "game.exe", profile: .direct)] }
        let played = try play(Self.gameKeys, application: "Game.exe", mode: .japanese)
        #expect(played.destinations == Array(repeating: .application, count: Self.gameKeys.count))
        #expect(played.committed.isEmpty)
    }

    @Test("IME を使わないアプリでも，設定を開くキーは受け取る")
    func directProfileKeepsToolKeys() throws {
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: "game.exe", profile: .direct)] }
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { return }
        let context = WireFieldContext(applicationId: "game.exe", isSecure: false)
        guard case .edit(_, _, let state) = service.handle(WireRequest(id: 3, body: .activate(session: session, context: context)), from: id).body else {
            Issue.record("activate に答えない")
            return
        }
        let openSettings = WireKeyInput(key: .character(text: ","), modifiers: WireModifiers(shift: false, control: true, alt: true), isKeypad: false)
        #expect(Self.consumes(state, openSettings))
        guard case .edit(let handled, _, _) = service.handle(WireRequest(id: 5, body: .key(session: session, input: openSettings, context: context)), from: id).body else {
            Issue.record("キーに答えない")
            return
        }
        #expect(handled)
        // モードを切り替えるキーは受け取らない(エンジンも IME を使わないアプリでは処理しない)
        #expect(!Self.consumes(state, WireKeyInput(key: .hankakuZenkaku, modifiers: Self.plain, isKeypad: false)))
    }

    @Test("単独で押した修飾キーは，割り当てたものだけを別に知らせる．古い DLL も読む受け取るキーの表には入れない")
    func soloKeys() throws {
        func opened() throws -> (session: UInt32, state: WireSessionState) {
            guard case .sessionOpened(let session, let state) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
            return (session, state)
        }
        #expect(try opened().state.soloKeys == nil)
        try settings.update {
            $0.keymap.entries += [KeymapEntry(.anywhere, KeyStroke(.rightOption), .toggleMode), KeymapEntry(.anywhere, KeyStroke(.leftCommand), .directMode)]
        }
        let (session, state) = try opened()
        #expect(state.soloKeys == [.rightAlt])
        #expect(!state.consumedKeys.contains { $0.key == .rightAlt })
        let input = WireKeyInput(key: .rightAlt, modifiers: Self.plain, isKeypad: false)
        guard case .edit(let handled, _, let next) = service.handle(
            WireRequest(id: 5, body: .key(session: session, input: input, context: WireFieldContext(isSecure: false))), from: id).body else {
            Issue.record("キーに答えない")
            return
        }
        #expect(handled && next.mode != state.mode && next.soloKeys == [.rightAlt])
        // パスワードの欄では切り替えない
        guard case .edit(let secure, _, let after) = service.handle(
            WireRequest(id: 6, body: .key(session: session, input: input, context: WireFieldContext(isSecure: true))), from: id).body else { return }
        #expect(!secure && after.mode == next.mode)
    }

    @Test("CapsLock を割り当てると，単独で押すキーと同じ知らせの欄に載る．割り当てていなければ載せない")
    func capsLockKey() throws {
        guard case .sessionOpened(_, let before) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
        #expect(before.soloKeys == nil)
        try settings.update { $0.keymap.entries.append(KeymapEntry(.anywhere, KeyStroke(.capsLock), .toggleMode)) }
        guard case .sessionOpened(let session, let state) = service.handle(WireRequest(id: 3, body: .openSession), from: id).body else { throw CancellationError() }
        #expect(state.soloKeys == [.capsLock])
        #expect(!state.consumedKeys.contains { $0.key == .capsLock })
        let input = WireKeyInput(key: .capsLock, modifiers: Self.plain, isKeypad: false)
        guard case .edit(let handled, _, let next) = service.handle(
            WireRequest(id: 5, body: .key(session: session, input: input, context: WireFieldContext(isSecure: false))), from: id).body else {
            Issue.record("キーに答えない")
            return
        }
        #expect(handled && next.mode != state.mode)
        // 英数のモードでも知らせの欄に載り，もう一度押すと元のモードに戻る
        #expect(next.soloKeys == [.capsLock])
        guard case .edit(let again, _, let back) = service.handle(
            WireRequest(id: 6, body: .key(session: session, input: input, context: WireFieldContext(isSecure: false))), from: id).body else {
            Issue.record("キーに答えない")
            return
        }
        #expect(again && back.mode == state.mode)
    }

    /// ImeOn(VK_IME_ON)・ImeOff(VK_IME_OFF)の打鍵
    private static func modeKey(_ mode: WireInputMode) -> WireKeyInput {
        WireKeyInput(key: mode == .japanese ? .kana : .eisu, modifiers: plain, isKeypad: false, setsMode: mode)
    }

    /// DLL が ImeOn・ImeOff を受け取るか(apps/windows/crates/tsf/src/filter.rs の switches_mode と同じ判断)
    private static func takesModeKey(_ state: WireSessionState) -> Bool {
        state.isComposing || state.consumedKeys.contains { $0.key == .yen }
    }

    @Test("ImeOn は日本語入力，ImeOff は英数入力にする．何度押しても同じで，表で「かな」「英数」を切り替えにしていても切り替えない",
          arguments: [ModeSwitchStyle.separate, .single], [InputStyle.romaji, .englishAuto, .thumbShift])
    func modeKeys(style: ModeSwitchStyle, inputStyle: InputStyle) throws {
        try settings.update {
            $0.keymap = style.applied(to: $0.keymap)
            $0.inputStyle = inputStyle
        }
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
        for mode in [WireInputMode.japanese, .japanese, .direct, .direct, .japanese] {
            guard case .edit(let handled, _, let state) = service.handle(
                WireRequest(id: 5, body: .key(session: session, input: Self.modeKey(mode), context: WireFieldContext(isSecure: false))), from: id).body else {
                throw CancellationError()
            }
            #expect(handled)
            #expect(state.mode == mode)
            #expect(Self.takesModeKey(state))
        }
    }

    @Test("組み立て中の ImeOn は続けて打て，ImeOff は確定して英数にする(「かな」「英数」のキーと同じ)", arguments: [InputStyle.romaji, .englishAuto])
    func modeKeysWhileComposing(style: InputStyle) throws {
        try settings.update { $0.inputStyle = style }
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
        func send(_ input: WireKeyInput) throws -> (committed: String, state: WireSessionState) {
            guard case .edit(let handled, let operations, let state) = service.handle(
                WireRequest(id: 5, body: .key(session: session, input: input, context: WireFieldContext(isSecure: false))), from: id).body else { throw CancellationError() }
            #expect(handled)
            return (operations.reduce(into: "") { if case .commit(let text) = $1 { $0 += text } }, state)
        }
        for key in Self.characters("ka") { _ = try send(WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false)) }
        let on = try send(Self.modeKey(.japanese))
        #expect(on.committed.isEmpty && on.state.isComposing && on.state.mode == .japanese)
        let off = try send(Self.modeKey(.direct))
        #expect(!off.committed.isEmpty && !off.state.isComposing && off.state.mode == .direct)
    }

    @Test("ImeOn・ImeOff は，IME を使わないアプリでは受け取らず，パスワードの欄ではモードを変えない")
    func modeKeysElsewhere() throws {
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: "game.exe", profile: .direct)] }
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
        guard case .edit(_, _, let game) = service.handle(
            WireRequest(id: 3, body: .activate(session: session, context: WireFieldContext(applicationId: "game.exe", isSecure: false))), from: id).body else { throw CancellationError() }
        #expect(!Self.takesModeKey(game))
        guard case .edit(_, _, let normal) = service.handle(
            WireRequest(id: 3, body: .activate(session: session, context: WireFieldContext(applicationId: "notepad.exe", isSecure: false))), from: id).body else { throw CancellationError() }
        #expect(Self.takesModeKey(normal))
        let secure = WireFieldContext(applicationId: "notepad.exe", isSecure: true)
        guard case .edit(let handled, _, let state) = service.handle(
            WireRequest(id: 5, body: .key(session: session, input: Self.modeKey(.direct), context: secure)), from: id).body else { throw CancellationError() }
        #expect(!handled && state.mode == normal.mode)
    }

    @Test("IME を使わないアプリからほかのアプリに移ると，文字のキーをまた受け取る")
    func leavingDirectProfile() throws {
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: "game.exe", profile: .direct)] }
        _ = try play(Self.gameKeys, application: "game.exe", mode: .japanese)
        let played = try play(Self.characters("kana") + [.space, .enter], application: "notepad.exe")
        #expect(played.destinations == Array(repeating: .engine, count: 6))
        #expect(played.committed == "仮名")
    }

    @Test("英数のモードと IME を使わないアプリでは，表に無いキーを送らなくてよいと知らせる．ターミナルと，日本語のモード・組み立て中では送ってもらう")
    func passesUnlistedKeys() {
        func state(_ mode: InputMode, isComposing: Bool = false, profile: AppProfile = .standard, wakeAfter: UInt32? = nil) -> Bool? {
            WireSessionState(mode: mode, isComposing: isComposing, keymap: DefaultSettings.settings.keymap, wakeAfterMilliseconds: wakeAfter, profile: profile).passesUnlistedKeys
        }
        #expect(state(.direct) == true)
        #expect(state(.japanese, profile: .direct) == true)
        #expect(state(.direct, profile: .terminal) == nil)
        #expect(state(.direct, wakeAfter: 100) == nil)
        #expect(state(.japanese) == nil)
        #expect(state(.japanese, isComposing: true) == nil)
    }

    @Test("英数のモードでは，操作のキーをエンジンに送らずアプリに渡す")
    func directModePassesGameKeys() throws {
        let played = try play(Self.gameKeys, application: "notepad.exe", mode: .direct)
        #expect(played.destinations == Array(repeating: .application, count: Self.gameKeys.count))
    }

    @Test("日本語のモードで文字を打ち，Space で変換し，Esc で戻し，Enter で確定するあいだは，すべてのキーをエンジンが受け取る")
    func japaneseModeComposing() throws {
        let keys = Self.characters("kana") + [.space, .escape, .enter]
        let played = try play(keys, application: "notepad.exe", mode: .japanese)
        #expect(played.destinations == Array(repeating: .engine, count: keys.count))
        #expect(played.committed == "かな")
    }

    /// 表のキー(修飾キー付き)を 1 つずつ流す
    private func play(_ inputs: [WireKeyInput], session: UInt32, state: inout WireSessionState, context: WireFieldContext) -> [Destination] {
        inputs.map { input in
            guard Self.consumes(state, input) else { return .application }
            guard case .edit(let handled, _, let next) = service.handle(
                WireRequest(id: 5, body: .key(session: session, input: input, context: context)), from: id).body else { return .disagreed }
            state = next
            return handled ? .engine : .disagreed
        }
    }

    @Test("日本語のモードで入力していないときの Space は，半角の空白ならエンジンに送らずアプリに渡す．確定のあとの Space と Enter と Esc も同じ")
    func idleSpacePassesToApplication() throws {
        let keys = [WireKey.space] + Self.characters("kana") + [.space, .enter, .space, .enter, .escape, .space]
        let played = try play(keys, application: "notepad.exe", mode: .japanese)
        #expect(played.destinations == [.application] + Array(repeating: .engine, count: 6) + Array(repeating: .application, count: 4))
        #expect(played.committed == "仮名")
    }

    @Test("スペース幅が全角なら，入力していないときの Space をエンジンが受け取って全角の空白を入れる．記号を半角にするアプリではアプリに渡す")
    func idleFullwidthSpace() throws {
        try settings.update {
            $0.spaceWidth = .fullwidth
            $0.profileRules = [ProfileRule(applicationPrefix: "editor.exe", profile: .programming)]
        }
        let standard = try play([.space], application: "notepad.exe", mode: .japanese)
        #expect(standard.destinations == [.engine])
        #expect(standard.committed == "\u{3000}")
        let programming = try play([.space], application: "editor.exe", mode: .japanese)
        #expect(programming.destinations == [.application])
    }

    @Test("入力していないときの Space と Shift+Space は，どのひな形・スペース幅・入力方式でも DLL とエンジンの答えがそろう",
          arguments: KeymapPreset.allCases)
    func idleSpaceAgrees(preset: KeymapPreset) throws {
        let context = WireFieldContext(applicationId: "notepad.exe", isSecure: false)
        for style in InputStyle.allCases {
            for width in CharacterWidth.allCases {
                try settings.update {
                    $0.keymap = preset.keymap
                    $0.inputStyle = style
                    $0.spaceWidth = width
                }
                for shift in [false, true] {
                    guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body,
                          case .edit(_, _, var state) = service.handle(WireRequest(id: 3, body: .activate(session: session, context: context)), from: id).body else {
                        Issue.record("セッションを作れない")
                        return
                    }
                    let input = WireKeyInput(key: .space, modifiers: WireModifiers(shift: shift, control: false, alt: false), isKeypad: false)
                    #expect(play([input], session: session, state: &state, context: context) != [.disagreed], "\(style) \(width) shift: \(shift)")
                    _ = service.handle(WireRequest(id: 6, body: .closeSession(session: session)), from: id)
                }
            }
        }
    }

    @Test("入力していないときの文字のキーは，どの入力方式でも DLL とエンジンの答えがそろう．英字入力の数字と記号はアプリに渡す", arguments: InputStyle.allCases)
    func charactersAgreeWhileIdle(style: InputStyle) throws {
        try settings.update { $0.inputStyle = style }
        for character in "abcxyzABC0123456789!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~" {
            let played = try play([.character(text: String(character))], application: "notepad.exe", mode: .japanese)
            #expect(played.destinations != [.disagreed], "\(style) \(character)")
            if style.typesLetters { #expect(played.destinations == [character.isLetter ? .engine : .application], "\(style) \(character)") }
        }
    }

    /// 組み立て中のキーを 1 つ送り，エンジンが受け取らなかったら，それまでに確定した文字列を返す．受け取ったら nil
    private func passedWhileComposing(_ typed: [WireKey], _ input: WireKeyInput) throws -> String? {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { throw CancellationError() }
        defer { _ = service.handle(WireRequest(id: 6, body: .closeSession(session: session)), from: id) }
        let context = WireFieldContext(applicationId: "notepad.exe", isSecure: false)
        func send(_ input: WireKeyInput) throws -> (handled: Bool, operations: [WireEditOperation], state: WireSessionState) {
            guard case .edit(let handled, let operations, let state) = service.handle(
                WireRequest(id: 5, body: .key(session: session, input: input, context: context)), from: id).body else { throw CancellationError() }
            return (handled, operations, state)
        }
        _ = service.handle(WireRequest(id: 4, body: .setMode(session: session, mode: .japanese)), from: id)
        for key in typed { #expect(try send(WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false)).state.isComposing) }
        let result = try send(input)
        guard !result.handled else { return nil }
        return result.operations.reduce(into: "") { text, operation in
            if case .commit(let committed) = operation { text += committed }
        }
    }

    /// 組み立て中は DLL がすべてのキーを受け取ると答えるので，エンジンが受け取らなかったキーは，Windows の IMM32 のアプリでは
    /// そのままでは届かない．DLL が空白を確定の文字列に含め，ほかのキーを送り直す(apps/windows/crates/tsf/src/handover.rs)
    @Test("英字入力の組み立て中の Space・Enter・Tab・矢印などは，打った語を確定してからアプリに渡す", arguments: [InputStyle.english, .englishAuto])
    func englishComposingPassesKeysAfterCommit(style: InputStyle) throws {
        try settings.update { $0.inputStyle = style }
        let shifted = WireModifiers(shift: true, control: false, alt: false)
        for key in [WireKey.space, .enter, .tab, .escape, .left, .right, .up, .down, .home, .end, .delete, .pageUp, .pageDown] {
            #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: key, modifiers: Self.plain, isKeypad: false)) == "hel", "\(key)")
        }
        #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: .space, modifiers: shifted, isKeypad: false)) == "hel")
        #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: .enter, modifiers: shifted, isKeypad: false)) == "hel")
        let controlA = WireKeyInput(key: .character(text: "a"), modifiers: WireModifiers(shift: false, control: true, alt: false), isKeypad: false)
        #expect(try passedWhileComposing(Self.characters("hel"), controlA) == "hel")
        // 数字・記号・テンキー・Backspace はエンジンが受け取る
        #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: .character(text: "1"), modifiers: Self.plain, isKeypad: false)) == nil)
        #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: .character(text: "1"), modifiers: Self.plain, isKeypad: true)) == nil)
        #expect(try passedWhileComposing(Self.characters("hel"), WireKeyInput(key: .backspace, modifiers: Self.plain, isKeypad: false)) == nil)
    }

    /// アプリに渡した Tab は，アプリがタブの文字かフォーカスの移動にする
    @Test("英字入力の Tab は，日本語にできない語なら，語だけを確定してアプリに渡す．空白は入れない", arguments: [InputStyle.english, .englishAuto])
    func englishTabAddsNoSpace(style: InputStyle) throws {
        try settings.update { $0.inputStyle = style }
        #expect(try passedWhileComposing(Self.characters("abc"), WireKeyInput(key: .tab, modifiers: Self.plain, isKeypad: false)) == "abc")
        let played = try play(Self.characters("abc") + [.tab] + Self.characters("z") + [.enter], application: "notepad.exe", mode: .japanese)
        #expect(played.destinations == [.engine, .engine, .engine, .disagreed, .engine, .disagreed])
        #expect(played.committed == "abcz")
    }

    @Test("ローマ字入力の Tab は，入力していなければアプリに渡し，入力中はエンジンが受け取る．どちらも空白は入れない")
    func romajiTab() throws {
        let idle = try play([.tab], application: "notepad.exe", mode: .japanese)
        #expect(idle.destinations == [.application])
        let composing = try play(Self.characters("ka") + [.tab, .enter], application: "notepad.exe", mode: .japanese)
        #expect(composing.destinations == Array(repeating: .engine, count: 4))
        #expect(composing.committed == "か")
    }

    @Test("使わない設定のコマンド(パレット・手書き)のキーは，受け取るキーの表に入れずアプリに渡す")
    func disabledCommandsAreNotConsumed() throws {
        let emoji = WireKeyChord(key: .character(text: "e"), modifiers: WireModifiers(shift: false, control: true, alt: true))
        guard case .sessionOpened(_, let state) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { return }
        // この試験のエンジンはパレットを描けないので，表に入らない
        #expect(!state.consumedKeys.contains(emoji))
        let keymap = DefaultSettings.settings.keymap
        func listed(_ offers: (KeymapCommand) -> Bool) -> Bool {
            WireSessionState(mode: .japanese, isComposing: false, keymap: keymap, wakeAfterMilliseconds: nil, offers: offers).consumedKeys.contains(emoji)
        }
        #expect(listed { _ in true })
        #expect(!listed { $0.paletteKind == nil })
    }

    @Test("予測でない確定のあとに Space をアプリに渡しても，次の Backspace はエンジンに送らない")
    func backspaceAfterCommitAndSpace() throws {
        let keys = Self.characters("kana") + [.space, .enter, .space, .backspace]
        let played = try play(keys, application: "notepad.exe", mode: .japanese)
        #expect(played.destinations.suffix(2) == [.application, .application])
    }

    @Test("既知のゲームに入力先を移すと英数のモードになり，操作のキーをアプリに渡す．半角/全角で日本語のモードに戻して入力できる")
    func knownGameStartsInDirectMode() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        // ほかのアプリで日本語のモードを使っていても，ゲームに移ると英数になる
        _ = try play([], application: "notepad.exe", mode: .japanese)
        let keys = Self.gameKeys + [.hankakuZenkaku] + Self.characters("kana") + [.space, .enter]
        let played = try play(keys, application: game)
        #expect(played.destinations == Array(repeating: .application, count: Self.gameKeys.count) + Array(repeating: .engine, count: 7))
        #expect(played.committed == "仮名")
    }

    @Test("ゲームでチャットを打って Enter で送るか Esc で閉じると英数に戻り，また操作できる．確定の Enter では戻さない", arguments: [WireKey.enter, .escape])
    func gameReturnsToDirectAfterChat(last: WireKey) throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        let chat = [.hankakuZenkaku] + Self.characters("kana") + [.space, .enter]
        let played = try play(Self.gameKeys + chat + [last] + Self.gameKeys, application: game)
        #expect(played.committed == "仮名")
        #expect(played.destinations == Array(repeating: .application, count: Self.gameKeys.count) + Array(repeating: .engine, count: chat.count)
            + Array(repeating: .application, count: 1 + Self.gameKeys.count))
    }

    @Test("確定したあとに続けて打てば，Enter を押すまでは日本語のまま")
    func gameKeepsJapaneseWhileChatting() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        let word = Self.characters("kana") + [.space, .enter]
        let played = try play([.hankakuZenkaku] + word + word, application: game)
        #expect(played.committed == "仮名仮名")
    }

    @Test("英数に戻すのは，自動で英数にしたゲームで，設定がオンのときだけ．ふつうのアプリでは Enter と Esc でモードを変えない")
    func returnsToDirectOnlyInGames() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        let keys = Self.characters("kana") + [.space, .enter, .enter, .escape] + Self.characters("kana") + [.space, .enter]
        #expect(try play(keys, application: "notepad.exe", mode: .japanese).committed == "仮名仮名")
        // 除外設定に登録したゲームは，決まりに従う
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: game, profile: .imeOn)] }
        #expect(try play(keys, application: game).committed == "仮名仮名")
        try settings.update {
            $0.profileRules = []
            $0.returnsToDirectInGames = false
        }
        #expect(try play(keys, application: game, mode: .japanese).committed == "仮名仮名")
        try settings.update { $0.returnsToDirectInGames = true }
        #expect(try play(keys, application: game, mode: .japanese).committed == "仮名")
    }

    @Test("ゲームからほかのアプリに移ると，ゲームに移る前のモードに戻る．ゲームの中でモードを変えても，ほかのアプリには引き継がない",
          arguments: [WireInputMode.japanese, .direct], [[], [WireKey.hankakuZenkaku]])
    func leavingGameRestoresMode(before: WireInputMode, inGame: [WireKey]) throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        _ = try play([], application: "notepad.exe", mode: before)
        _ = try play(Self.gameKeys + inGame, application: game)
        let played = try play(Self.characters("kana") + [.space, .enter], application: "browser.exe")
        #expect(played.committed == (before == .japanese ? "仮名" : ""))
        #expect(played.destinations == Array(repeating: before == .japanese ? .engine : .application, count: 6))
    }

    @Test("ウィンドウのクラス名も合う Java のゲームでは英数になり，同じ実行ファイルのほかのウィンドウでは日本語のまま打てる")
    func javaGame() throws {
        let game = try #require(DefaultSettings.knownGameWindows.first)
        _ = try play([], application: "notepad.exe", mode: .japanese)
        let played = try play(Self.gameKeys, application: game.application, windowClass: game.windowClass)
        #expect(played.destinations == Array(repeating: .application, count: Self.gameKeys.count))
        for windowClass in [nil, "SunAwtFrame"] {
            let tool = try play(Self.characters("kana") + [.space, .enter], application: game.application, windowClass: windowClass)
            #expect(tool.committed == "仮名")
        }
    }

    @Test("ゲームを自動で英数にする設定をオフにすると，既知のゲームでもモードを変えない")
    func knownGameKeepsModeWhenDisabled() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        try settings.update { $0.autoDirectModeInGames = false }
        _ = try play([], application: "notepad.exe", mode: .japanese)
        let played = try play(Self.characters("kana") + [.space, .enter], application: game)
        #expect(played.destinations == Array(repeating: .engine, count: 6))
        #expect(played.committed == "仮名")
    }

    @Test("除外設定で IME をオンにしたゲームでは，決まりに従って日本語のモードにする")
    func knownGameFollowsUserRule() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        try settings.update { $0.profileRules = [ProfileRule(applicationPrefix: game, profile: .imeOn)] }
        _ = try play([], application: "notepad.exe", mode: .direct)
        let played = try play(Self.characters("kana") + [.space, .enter], application: game)
        #expect(played.committed == "仮名")
    }

    @Test("activate で DLL が知らせた入力先の種類を覚える．知らせない DLL(古い版・Linux)では覚えない．受け取れないクラス名は捨てる")
    func recordsTargetInfo() throws {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else { return }
        _ = service.handle(WireRequest(id: 3, body: .activate(session: session, context: WireFieldContext(applicationId: "old.exe", isSecure: false))), from: id)
        #expect(service.targetLog.records.isEmpty)
        let target = WireTargetInfo(windowClass: "GameWindow", hasContext: true, keyboardDisabled: false, emptyContext: true, dynamicFlags: 1, staticFlags: 4, activeFlags: 2)
        _ = service.handle(WireRequest(id: 3, body: .activate(session: session, context: WireFieldContext(applicationId: "game.exe", isSecure: false, target: target))), from: id)
        #expect(service.targetLog.records == [TargetRecord(application: "game.exe", windowClass: "GameWindow", hasContext: true, keyboardDisabled: false,
                                                           emptyContext: true, dynamicFlags: 1, staticFlags: 4, activeFlags: 2)])
        // 設定の画面には新しいものから渡す．入力先のアプリからの接続には渡さない
        let settingsApp = service.connect(isSettingsApp: true)
        _ = service.handle(WireRequest(id: 4, body: .hello(protocolVersion: WireProtocol.version)), from: settingsApp)
        #expect(service.handle(WireRequest(id: 5, body: .readTargets), from: settingsApp).body
            == .targets(targets: [WireTargetEntry(applicationId: "game.exe", target: target)]))
        #expect(service.handle(WireRequest(id: 5, body: .readTargets), from: id).body == .error(code: .malformed))
        let invalid = WireTargetInfo(windowClass: "a\u{0}b", hasContext: false, keyboardDisabled: false, emptyContext: false)
        _ = service.handle(WireRequest(id: 3, body: .activate(session: session, context: WireFieldContext(applicationId: "odd.exe", isSecure: false, target: invalid))), from: id)
        #expect(service.targetLog.records.last?.windowClass == nil)
        #expect(service.targetLog.records.last?.application == "odd.exe")
    }
}
