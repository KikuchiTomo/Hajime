import HajimeApplication
import HajimeDomain

extension KeyEvent {
    public init?(_ wire: WireKeyInput) {
        let key: Key
        switch wire.key {
        case .character(let text):
            guard text.count == 1, let character = text.first else { return nil }
            key = .character(character)
        case .space: key = .space
        case .enter: key = .enter
        case .backspace: key = .backspace
        case .delete: key = .delete
        case .escape: key = .escape
        case .tab: key = .tab
        case .up: key = .up
        case .down: key = .down
        case .left: key = .left
        case .right: key = .right
        case .home: key = .home
        case .end: key = .end
        case .pageUp: key = .pageUp
        case .pageDown: key = .pageDown
        case .eisu: key = .eisu
        case .kana: key = .kana
        case .yen: key = .yen
        case .function(let number): key = .function(Int(number))
        case .hankakuZenkaku: key = .hankakuZenkaku
        case .henkan: key = .henkan
        case .muhenkan: key = .muhenkan
        case .leftAlt: key = .leftOption
        case .rightAlt: key = .rightOption
        case .capsLock: key = .capsLock
        }
        var modifiers: Modifiers = []
        if wire.modifiers.shift { modifiers.insert(.shift) }
        if wire.modifiers.control { modifiers.insert(.control) }
        if wire.modifiers.alt { modifiers.insert(.option) }
        self.init(key, modifiers: modifiers, keyLabel: wire.keyLabel, isKeypad: wire.isKeypad,
                  pressedAt: wire.pressedAt, isRepeat: wire.isRepeat ?? false)
    }
}

extension InputContext {
    public init(_ wire: WireFieldContext, settings: Settings) {
        self.init(
            profile: settings.profile(forApplication: wire.applicationId),
            isSecure: wire.isSecure,
            precedingText: wire.isSecure ? nil : wire.precedingText,
            applicationID: wire.applicationId,
            // 入力位置の前の文字を置き換えられる DLL だけが知らせる(古い DLL は setComposition の replacedLength を読まない)
            canReplacePrecedingText: wire.canReplacePrecedingText ?? false,
            // 入力メニューを出せる DLL と，選んでいる文字を読んで単語の登録に渡せる DLL だけが知らせる(古い DLL は新しい操作を読めない)
            canOpenMenu: wire.canShowMenu ?? false,
            canReadSelectionForRegistration: wire.canRequestWordRegistration ?? false,
            isPrivate: wire.isPrivate ?? false,
            windowID: wire.windowId,
            canSendKeys: wire.canSendKeys ?? false
        )
    }
}

extension TargetRecord {
    /// DLL が知らせた入力先の種類．受け取れないクラス名(長すぎる・制御文字を含む)は捨てる
    public init(_ wire: WireTargetInfo, application: String?) {
        self.init(application: application, windowClass: wire.windowClass.flatMap { TargetRecord.isValidWindowClass($0) ? $0 : nil },
                  hasContext: wire.hasContext, keyboardDisabled: wire.keyboardDisabled, emptyContext: wire.emptyContext,
                  dynamicFlags: wire.dynamicFlags, staticFlags: wire.staticFlags, activeFlags: wire.activeFlags,
                  exclusiveFullScreen: wire.exclusiveFullScreen)
    }
}

extension WireTargetEntry {
    public init(_ record: TargetRecord) {
        self.init(applicationId: record.application,
                  target: WireTargetInfo(windowClass: record.windowClass, hasContext: record.hasContext, keyboardDisabled: record.keyboardDisabled,
                                         emptyContext: record.emptyContext, dynamicFlags: record.dynamicFlags, staticFlags: record.staticFlags,
                                         activeFlags: record.activeFlags, exclusiveFullScreen: record.exclusiveFullScreen))
    }
}

extension WireTargetInfo {
    /// アプリが候補を自分で描くと宣言してスレッドを有効にしたか(TF_TMF_UIELEMENTENABLEDONLY)
    public var drawsCandidates: Bool { (activeFlags ?? 0) & Self.uiElementEnabledOnly != 0 }
    private static let uiElementEnabledOnly: UInt32 = 4
}

extension WireUiCommand {
    /// パレットのウィンドウへの指示か
    var isForPalette: Bool {
        switch self {
        case .showPalette, .hidePalette: true
        default: false
        }
    }

    /// 候補のウィンドウへの指示から，アプリに描いてもらう候補の文字を作る．候補に関わらない指示では変えない．
    /// 分岐図は，選んでいる文節の候補(語の候補のあとに，カタカナなどの種類)にする(Linux の Fcitx 5 の候補の一覧と同じ)
    func updateAppCandidates(_ candidates: inout WireAppCandidates?) {
        switch self {
        case .showCandidates(let list, _):
            candidates = WireAppCandidates(texts: list.entries.map(\.text), selected: list.selectedEntry)
        case .showBranchMap(let map, _):
            candidates = map.columns.first(where: \.isFocused).map { column in
                WireAppCandidates(texts: column.alternatives + column.variants,
                                  selected: column.selectedVariant.map { UInt32(column.alternatives.count) + $0 } ?? column.selectedAlternative)
            }
        case .hide:
            candidates = nil
        default:
            break
        }
        if candidates?.texts.isEmpty == true { candidates = nil }
    }
}

extension WireCustomTheme {
    /// 保存したカスタムテーマを候補ウィンドウに渡す形にする．元のテーマは名前(ThemePreference の値)で渡す
    public init(_ theme: CustomTheme) {
        self.init(base: theme.base.rawValue, surface: WireColor(theme.surface), text: WireColor(theme.text),
                  textDetail: WireColor(theme.textDetail), textMuted: WireColor(theme.textMuted),
                  selection: WireColor(theme.selection), selectionText: WireColor(theme.selectionText), correction: WireColor(theme.correction),
                  line: WireColor(theme.line), fontName: theme.fontName, cornerRadius: theme.cornerRadius,
                  straightBranches: theme.branchStyle == .straight)
    }
}

extension WireContrastPair {
    public init(_ pair: CustomTheme.ContrastPair) {
        switch pair {
        case .text: self = .text
        case .textDetail: self = .textDetail
        case .textMuted: self = .textMuted
        case .selectionText: self = .selectionText
        case .correction: self = .correction
        }
    }
}

extension WireColor {
    public init(_ color: HexColor) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}

extension InputMode {
    public init(_ wire: WireInputMode) {
        switch wire {
        case .japanese: self = .japanese
        case .direct: self = .direct
        }
    }
}

extension WireInputMode {
    public init(_ mode: InputMode) {
        switch mode {
        case .japanese: self = .japanese
        case .direct: self = .direct
        }
    }
}

extension WireKey {
    /// アプリに送るキー(ClientAction.sendKey)．送れるのは，文字・Enter・消すキー・Esc・矢印など
    init?(sending key: KeyEvent.Key) {
        switch key {
        case .character(let character): self = .character(text: String(character))
        case .enter: self = .enter
        case .backspace: self = .backspace
        case .delete: self = .delete
        case .escape: self = .escape
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .home: self = .home
        case .end: self = .end
        case .pageUp: self = .pageUp
        case .pageDown: self = .pageDown
        default: return nil
        }
    }
}

extension WireKeyChord {
    public init?(_ stroke: KeyStroke) {
        guard !stroke.command else { return nil }
        let key: WireKey
        switch stroke.key {
        case .character(let text): key = .character(text: text)
        case .space: key = .space
        case .enter: key = .enter
        case .tab: key = .tab
        case .backspace: key = .backspace
        case .delete: key = .delete
        case .escape: key = .escape
        case .up: key = .up
        case .down: key = .down
        case .left: key = .left
        case .right: key = .right
        case .home: key = .home
        case .end: key = .end
        case .pageUp: key = .pageUp
        case .pageDown: key = .pageDown
        case .function(let number): key = .function(number: UInt8(clamping: number))
        case .eisu: key = .eisu
        case .kana: key = .kana
        case .hankakuZenkaku: key = .hankakuZenkaku
        case .henkan: key = .henkan
        case .muhenkan: key = .muhenkan
        case .leftOption: key = .leftAlt
        case .rightOption: key = .rightAlt
        case .capsLock: key = .capsLock
        // ⌘ は macOS にだけある
        case .leftCommand, .rightCommand: return nil
        }
        self.init(key: key, modifiers: WireModifiers(shift: stroke.shift, control: stroke.control, alt: stroke.option))
    }
}

extension WireSessionState {
    /// undoablePrediction は予測の確定を，undoableCommit は確定(予測も含む)を取り消せるか．取り消すキー(入力文字なしの Backspace・
    /// Ctrl+Backspace など)は，取り消せるときだけ送ってもらう(いつも送ってもらうと，ふだんの Backspace もエンジンを通る)
    /// profile が IME を使わない(除外設定の direct)のアプリでは，InputSession は IME の機能を呼ぶキー(設定を開くなど)しか受け取らない．
    /// DLL が同じ答えを出せるよう，モードは英数と伝え，受け取るキーの表もそのキーだけにする
    /// (受け取ると答えたキーをエンジンが受け取らないと，アプリにキーが届かないことがある)
    /// 入力していないときの Space(Shift+Space)で半角の空白を入れるときも，InputSession は Space そのものをアプリに渡すので，表に入れない
    /// (spaceWidth は設定のスペース幅)．ターミナルでは行の中身を数えるのに Space を使うので，これまでどおり送ってもらう．
    /// typesLetters は英字のまま打つ入力方式(英字入力・英字入力(自動))か．入力していないときの InputSession は，
    /// 表を入力モードの切り替えと IME の機能にだけ使う(lookUp)ので，表もそのキーだけにする．
    /// returnsToDirect は，日本語のモードで入力していないときの Enter と Esc のあとで英数に戻すか(ゲーム)．DLL はキーをアプリに渡し，
    /// そのあとで自分からモードを変える(受け取ると答えると，チャットを送る Enter がゲームに届かない)
    /// thumbKeys は親指シフト入力の親指キー．日本語のモードでは，入力していないときも文字のキーとの同時打鍵を判定するために受け取る．
    /// wantsKeyReleases は，決まっていない打鍵があるあいだ，キーを離したことも知らせてもらうか．
    /// candidates は，候補を自分で描くアプリに渡す候補の文字．
    /// takesToolKeysInDirectMode は，英数のときと IME を使わないアプリでも IME の機能のキーを受け取るか(DefaultSettings.takesToolKeysInDirectMode)．
    /// offers は，今の設定で使えるコマンドか．使えないコマンドのキー(パレットをオフにしているときの Ctrl+Alt+E など)は表に入れない
    public init(mode: InputMode, isComposing: Bool, keymap: Keymap, wakeAfterMilliseconds: UInt32?, keyboardLayout: String? = nil,
                undoablePrediction: Bool = false, undoableCommit: Bool = false, profile: AppProfile = .standard,
                spaceWidth: CharacterWidth = DefaultSettings.settings.spaceWidth, typesLetters: Bool = false, returnsToDirect: Bool = false,
                thumbKeys: [KeyEvent.Key] = [], wantsKeyReleases: Bool = false, candidates: WireAppCandidates? = nil,
                takesToolKeysInDirectMode: Bool = true, offers: (KeymapCommand) -> Bool = { _ in true }) {
        let state: KeymapState = mode == .direct ? .direct : .idle
        let passesKeysThrough = profile == .direct && !isComposing
        // 英数のときと IME を使わないアプリで，アプリに譲るキーの行(InputSession.lookUp と同じ決まり)
        func isYielded(_ entry: KeymapEntry) -> Bool {
            !takesToolKeysInDirectMode && (mode == .direct || profile == .direct) && entry.state == .anywhere && entry.command.yieldsKeyInDirectMode
        }
        var chords: [WireKeyChord] = []
        // 単独で押したときに知らせてもらう修飾キー．組み立て中かによらず，表にあるものを知らせる(今の状態で効かないキーは，エンジンが受け取らない)．
        // 古い DLL の知らないキーなので，受け取るキーの表(consumedKeys)には入れない
        var soloKeys: [WireKey] = []
        for entry in keymap.entries where entry.stroke.isSolo && (!passesKeysThrough || entry.command.isTool) && !isYielded(entry) && offers(entry.command) {
            guard let key = WireKeyChord(entry.stroke)?.key, !soloKeys.contains(key) else { continue }
            soloKeys.append(key)
        }
        if !isComposing {
            for entry in keymap.entries where (entry.state == state || entry.state == .anywhere) && entry.command.isAvailable(in: state)
                && (undoablePrediction || entry.command != .undoPrediction) && (undoableCommit || entry.command != .undoCommit)
                && (!passesKeysThrough || entry.command.isTool) && !isYielded(entry)
                && (profile == .terminal || !entry.command.passesSpaceKey(entry.stroke, spaceWidth: spaceWidth, profile: profile))
                && (!typesLetters || entry.command.changesMode || entry.command.isTool) && offers(entry.command) {
                guard !entry.stroke.isSolo, let chord = WireKeyChord(entry.stroke), !chords.contains(chord) else { continue }
                chords.append(chord)
            }
            if !passesKeysThrough, mode == .japanese {
                for key in thumbKeys {
                    guard let chord = KeyStroke(KeyEvent(key)).flatMap(WireKeyChord.init), !chords.contains(chord) else { continue }
                    chords.append(chord)
                }
            }
            if !passesKeysThrough {
                chords.append(WireKeyChord(key: .yen, modifiers: WireModifiers(shift: false, control: false, alt: false)))
            }
        }
        // 英字のまま打つ入力方式では，打ち始めの数字と記号はそのままアプリに渡すので，受け取らないでもらう．
        // ターミナルでは，行の中身を数えるのに送ってもらう
        let consumesOnlyLetters = typesLetters && mode == .japanese && !passesKeysThrough && !isComposing && profile != .terminal
        // 打ち始めのときだけ，入力位置の前の文字列を頼む(macOS と同じ．毎キー読まないため)．組み立て中は頼まない
        let precedingTextLength = isComposing ? nil : UInt32(DefaultSettings.maximumLeftContextLength)
        // 英数のモードでは，表に無いキーはどれもアプリに渡すので，送らなくてよい(ゲームの操作のキーを待たせない)．
        // ターミナルでは，あとで日本語に切り替えたときのために，行に打った文字をエンジンが数える．
        // 来てもらう用事(手書きのウィンドウで選んだ文字を渡すなど)があるあいだは，次の用事を知らせるために送ってもらう
        let passesUnlisted = (mode == .direct || passesKeysThrough) && !isComposing && profile != .terminal && wakeAfterMilliseconds == nil
        self.init(mode: passesKeysThrough ? .direct : WireInputMode(mode), isComposing: isComposing, consumedKeys: chords, wakeAfterMilliseconds: wakeAfterMilliseconds,
                  precedingTextLength: precedingTextLength, keyboardLayout: keyboardLayout,
                  directAfterKeys: returnsToDirect && mode == .japanese && !isComposing ? Self.directAfterKeys.filter { !chords.contains($0) } : nil,
                  wantsKeyReleases: wantsKeyReleases ? true : nil, soloKeys: soloKeys.isEmpty ? nil : soloKeys,
                  candidates: candidates,
                  passesUnlistedKeys: passesUnlisted ? true : nil,
                  consumesOnlyLetters: consumesOnlyLetters ? true : nil)
    }

    private static let directAfterKeys = [WireKey.enter, .escape].map { WireKeyChord(key: $0, modifiers: WireModifiers(shift: false, control: false, alt: false)) }

    /// DLL が英字を打つときに使う配列(設定の「キー配列」)．macOS と同じく，ローマ字入力と英字入力のときだけ使う．
    /// OS の配列のままなら nil
    public static func keyboardLayout(for settings: Settings) -> String? {
        guard settings.typingLayout != .system, !settings.inputStyle.typesKana else { return nil }
        return settings.typingLayout.rawValue
    }
}

extension WireTextStyle {
    public init(_ style: MarkedText.Style) {
        switch style {
        case .reading: self = .reading
        case .converted: self = .converted
        case .focused: self = .focused
        case .correction: self = .correction
        }
    }
}

extension WireTextMark {
    public init(_ mark: MarkedText.Mark) {
        switch mark {
        case .disputed: self = .disputed
        case .agreed: self = .agreed
        }
    }
}

extension WireCandidateList {
    /// hints は足元のキーの案内(FooterHints)．キーの名前は OS の書き方なのでエンジンの側で作って渡す．
    /// 案内が無ければ送らない(案内を知らない前の版の候補ウィンドウとも話せるよう，省ける項目にしてある)
    public init(_ panel: CandidatePanel, hints: [WireKeyHint] = []) {
        self.init(
            variants: panel.variants.map { WireCandidateVariant(label: $0.label, isAvailable: $0.isAvailable) },
            selectedVariant: panel.selectedVariant.map(UInt32.init(clamping:)),
            entries: panel.entries.map { entry in
                // 直した部分の位置は，Rust の char と同じ Unicode のスカラー値の数で送る(core は書記素の数で持つ)
                let corrected = entry.corrected.map { range -> (start: Int, length: Int) in
                    let characters = Array(entry.text)
                    let scalars = { (slice: ArraySlice<Character>) in slice.reduce(0) { $0 + $1.unicodeScalars.count } }
                    let start = min(range.lowerBound, characters.count), end = min(range.upperBound, characters.count)
                    return (scalars(characters[..<start]), scalars(characters[start..<end]))
                }
                return WireCandidateEntry(text: entry.text, annotation: entry.annotation,
                                          correctedStart: corrected.map { UInt32(clamping: $0.start) },
                                          correctedLength: corrected.map { UInt32(clamping: $0.length) },
                                          command: entry.command.map(WireCommandKind.init),
                                          // コメントでなければ送らない
                                          hasComment: entry.hasComment ? true : nil, detail: entry.detail)
            },
            selectedEntry: panel.selectedEntry.map(UInt32.init(clamping:)),
            focus: panel.focus == .candidate ? .candidate : .variants,
            position: UInt32(clamping: panel.position),
            total: UInt32(clamping: panel.total),
            note: panel.note.map(WireNote.init),
            hints: hints.isEmpty ? nil : hints,
            association: panel.association.map(WireAssociationHeading.init),
            associationHint: panel.associationHint?.label,
            associationKey: panel.associationHint?.key,
            homophone: panel.homophone.map(WireHomophoneNote.init),
            // 振るとき(ふつうの一覧)は送らない
            showsNumbers: panel.showsNumbers ? nil : false,
            // 意味が無ければ送らない
            meaningPlacement: panel.homophone == nil ? nil : WireMeaningPlacement(panel.meaningPlacement),
            // 表に広げていなければ送らない(知らない候補ウィンドウは 1 列の一覧として出す)
            columnLength: panel.columnLength.map(UInt32.init(clamping:)),
            // 打ち直していなければ送らない(知らない候補ウィンドウはふつうの一覧として出す)
            isEditing: panel.isEditing ? true : nil
        )
    }
}

extension WireDictionaryEntry {
    public init(_ entry: UserDictionaryEntry) {
        self.init(reading: entry.reading, word: entry.word, wordClass: WireWordClass(rawValue: entry.wordClass.rawValue),
                  comment: entry.comment.isEmpty ? nil : entry.comment)
    }

    /// 品詞を送らない設定の画面(品詞を選べるようになる前のもの)から来た語は，登録するときの既定の品詞にする
    public var entry: UserDictionaryEntry {
        UserDictionaryEntry(reading: reading, word: word,
                            wordClass: wordClass.flatMap { WordClass(rawValue: $0.rawValue) } ?? DefaultSettings.userWordClass, comment: comment ?? "")
    }
}

extension WireCommandKind {
    public init(_ kind: LauncherCommand.Kind) {
        switch kind {
        case .openApplication: self = .openApplication
        case .openURL: self = .openURL
        case .openFile: self = .openFile
        case .runShortcut: self = .runShortcut
        }
    }
}

extension WireHomophoneNote {
    public init(_ note: HomophoneNote) {
        self.init(word: note.word, partOfSpeech: note.partOfSpeech.map(WirePartOfSpeech.init), senses: note.senses.map { WireHomophoneSense(meaning: $0.meaning, example: $0.example) },
                  others: note.others)
    }
}

extension WirePartOfSpeech {
    public init(_ partOfSpeech: PartOfSpeech) {
        switch partOfSpeech {
        case .noun: self = .noun
        case .verb: self = .verb
        case .adjective: self = .adjective
        case .adjectivalNoun: self = .adjectivalNoun
        case .adverb: self = .adverb
        case .prenominal: self = .prenominal
        case .conjunction: self = .conjunction
        case .interjection: self = .interjection
        case .pronoun: self = .pronoun
        case .prefix: self = .prefix
        case .suffix: self = .suffix
        }
    }
}

extension WireMeaningPlacement {
    public init(_ placement: MeaningPlacement) {
        switch placement {
        case .side: self = .side
        case .below: self = .below
        }
    }
}

extension WirePrediction {
    public init(_ prediction: Prediction) {
        self.init(typed: prediction.typed, completion: prediction.completion, key: prediction.key)
    }
}

extension WireAssociationHeading {
    public init(_ heading: AssociationHeading) {
        self.init(headword: heading.headword, label: heading.label,
                  group: UInt32(clamping: heading.group), groupCount: UInt32(clamping: heading.groupCount))
    }
}

extension WireBranchMap {
    /// hints は足元の案内(前の版の候補ウィンドウが使う)．placedHints は操作する場所に置く案内(新しい分岐図)．
    /// 足した項目(文節へ移るキー・文字種にするキー・畳んだ枝・置き場所ごとの案内)は省ける項目にしてあり，前の版の DLL とも話せる
    public init(_ panel: LatticePanel, hints: [WireKeyHint], placedHints: WireBranchHints? = nil) {
        // 長い文をまとまりに区切って出すときも，文節は文の全体を送り，出すまとまりの範囲(groupStart..<groupEnd)を添える．
        // 新しい候補ウィンドウは範囲だけを出し，押した文節は文の全体の位置で返す．まとまりを知らない前の版の候補ウィンドウは，
        // 範囲を読まずに今までどおり文の全体を出すので，押した文節の位置もずれない
        let shown = panel.shownGroup()
        let range = shown.panel.columns.count < panel.columns.count ? shown.offset..<(shown.offset + shown.panel.columns.count) : nil
        self.init(
            columns: panel.columns.map { column in
                WireBranchColumn(
                    text: column.text,
                    alternatives: column.alternatives,
                    selectedAlternative: column.selectedAlternative.map(UInt32.init(clamping:)),
                    variants: column.variants,
                    selectedVariant: column.selectedVariant.map(UInt32.init(clamping:)),
                    isFocused: column.isFocused,
                    isUncertain: column.isUncertain,
                    isDecided: column.isDecided,
                    isCorrected: column.isCorrected ? true : nil,
                    preview: column.preview,
                    shorter: column.shorter,
                    longer: column.longer,
                    usageNote: column.usageNote,
                    homophone: column.homophone.map(WireHomophoneNote.init),
                    alternativeNotes: column.alternativeNotes,
                    alternativeCommands: column.alternativeCommands.isEmpty ? nil : column.alternativeCommands.map { $0.map(WireCommandKind.init) },
                    alternativeComments: column.alternativeComments.isEmpty ? nil : column.alternativeComments,
                    alternativeDetails: column.alternativeDetails.isEmpty ? nil : column.alternativeDetails,
                    sourceName: column.sourceName,
                    split: column.split.map { WireBranchSplit(pieces: $0.pieces) },
                    // 打ち直していなければ送らない
                    isEditing: column.isEditing ? true : nil,
                    jumpKey: column.jumpKey,
                    // キーが 1 つも無ければ送らない
                    variantKeys: column.variantKeys.contains { $0 != nil } ? column.variantKeys : nil
                )
            },
            position: UInt32(clamping: panel.position),
            total: UInt32(clamping: panel.total),
            note: panel.note.map(WireNote.init),
            hints: hints,
            association: panel.association.map(WireAssociationHeading.init),
            associationHint: panel.associationHint?.label,
            associationKey: panel.associationHint?.key,
            // 注目している文節に意味が無ければ送らない
            meaningPlacement: panel.columns.contains { $0.homophone != nil } ? WireMeaningPlacement(panel.meaningPlacement) : nil,
            // 畳んでいなければ送らない
            collapsesVariants: panel.collapsesVariants ? true : nil,
            collapsesDetail: panel.collapsesDetail ? true : nil,
            placedHints: placedHints,
            // 幹の上にいなければ・1 ページの数が分からなければ・常に出す設定なら送らない
            trunkFocused: panel.trunkFocused ? true : nil,
            pageSize: panel.pageSize > 0 ? UInt32(clamping: panel.pageSize) : nil,
            hintsOnHold: panel.hintsOnHold ? true : nil,
            // まとまりに区切っていなければ・続いていなければ・中身に合わせる設定なら送らない
            groupStart: range.map { UInt32(clamping: $0.lowerBound) },
            groupEnd: range.map { UInt32(clamping: $0.upperBound) },
            continuesBefore: shown.panel.continuesBefore ? true : nil,
            continuesAfter: shown.panel.continuesAfter ? true : nil,
            keepsWidth: panel.keepsWidth ? true : nil,
            // 先の枝を別々の丸として出す作り(branchStations)のときだけ送る
            detail: panel.detail.map(WireBranchDetail.init),
            // 変換を数えていなければ送らない
            conversionId: panel.conversionID > 0 ? panel.conversionID : nil
        )
    }
}

extension WireBranchDetail {
    public init(_ detail: BranchDetail) {
        self.init(
            stations: detail.stations.map { WireBranchStation(kind: WireBranchStationKind($0.kind), title: $0.title) },
            current: detail.current.map(UInt32.init(clamping:)),
            items: detail.items,
            selectedItem: detail.selectedItem.map(UInt32.init(clamping:)),
            label: detail.label,
            group: UInt32(clamping: detail.group),
            groupCount: UInt32(clamping: detail.groupCount),
            position: UInt32(clamping: detail.position),
            total: UInt32(clamping: detail.total),
            pageSize: UInt32(clamping: detail.pageSize),
            candidates: detail.candidates,
            selectedCandidate: detail.selectedCandidate.map(UInt32.init(clamping:))
        )
    }
}

extension WireBranchStationKind {
    public init(_ kind: BranchDetail.Kind) {
        switch kind {
        case .meaning: self = .meaning
        case .association: self = .association
        case .macro: self = .macro
        }
    }
}

public enum HostAction: Sendable, Equatable {
    case selectInputStyle(InputStyle)
    case openSettings
    /// 設定のユーザー辞書の画面を開き，語と読みを登録の欄に入れる(空なら入れない)
    case openWordRegistration(word: String, reading: String)
    case openUserDictionary
    case toggleLiveConversion
    case showHandwriting
    /// コマンドを動かす(エンジンのプロセスで．DLL には送らない)
    case runCommand(LauncherCommand)
}

public struct RoutedActions: Sendable, Equatable {
    public var edits: [WireEditOperation] = []
    public var ui: [WireUiCommand] = []
    public var host: [HostAction] = []

    public init(edits: [WireEditOperation] = [], ui: [WireUiCommand] = [], host: [HostAction] = []) {
        self.edits = edits
        self.ui = ui
        self.host = host
    }

    /// composition は組み立て中の文字全体の位置(予測のウィンドウを置く基準)．知らせない DLL では nil．
    /// hints と listHints は分岐図と一覧の足元のキーの案内(FooterHints)．paletteCellSize は設定のパレットのマスの大きさ，paletteScale は倍率(パレットを出すときに添える)
    public init(_ actions: [ClientAction], anchor: WireRect?, composition: WireRect? = nil, hints: (LatticePanel) -> [WireKeyHint] = { _ in [] },
                listHints: (CandidatePanel) -> [WireKeyHint] = { _ in [] }, placedHints: (LatticePanel) -> WireBranchHints? = { _ in nil },
                paletteCellSize: Double = DefaultSettings.paletteCellSize, paletteScale: Double = DefaultSettings.paletteScale,
                learningPaused: Bool = false) {
        // 次の組み立て中の文字で置き換える，入力位置の前の文字の長さ(予測の確定の取り消し)
        var replacedLength: UInt32?
        for action in actions {
            switch action {
            case .commit(let text):
                edits.append(.commit(text: text))
            case .setMarkedText(let marked):
                edits.append(.setComposition(segments: marked.segments.map { WireTextSegment(text: $0.text, style: WireTextStyle($0.style), mark: $0.mark.map(WireTextMark.init)) },
                                             caret: marked.caret.map { _ in UInt32(marked.textBeforeCaret.utf16.count) },
                                             panelAnchor: nil, replacedLength: replacedLength))
                replacedLength = nil
            case .replacePrecedingText(let length):
                replacedLength = UInt32(clamping: length)
            case .selectMode(let mode):
                edits.append(.selectMode(mode: WireInputMode(mode)))
            case .showCandidates(let panel):
                ui.append(.showCandidates(list: WireCandidateList(panel, hints: listHints(panel)), anchor: anchor))
            case .showLattice(let panel):
                ui.append(.showBranchMap(map: WireBranchMap(panel, hints: hints(panel), placedHints: placedHints(panel)), anchor: anchor))
            case .hideCandidates:
                ui.append(.hide)
            case .showModeIndicator(let mode):
                // 学習を一時停止しているあいだは，モード表示に「学習停止中」を添えて，止めていることを分かるようにする
                ui.append(.showMode(mode: WireInputMode(mode), anchor: anchor, label: learningPaused ? IndicatorLabels.label(for: mode, learningPaused: true) : nil))
            case .showNote(let note):
                ui.append(.showNote(note: WireNote(note), anchor: anchor))
            case .showPrediction(let prediction):
                // 予測のウィンドウは組み立て中の文字の右に置く．組み立て中の文字の位置を知らせない古い DLL では，候補のウィンドウと同じ基準を使う
                ui.append(.showPrediction(prediction: prediction.map(WirePrediction.init), anchor: composition ?? anchor))
            case .showReading(let reading):
                // 読みのウィンドウは組み立て中の文字の行の上に，頭をそろえて置く．組み立て中の文字の位置を知らせない DLL では，候補のウィンドウと同じ基準を使う
                ui.append(.showReading(reading: reading, anchor: composition ?? anchor))
            case .selectInputStyle(let style):
                host.append(.selectInputStyle(style))
            case .awaitCorrections:
                // 訂正を別のところで求める作り(typoService)のときだけ出る．エンジンのプロセスは EngineService が受けて訂正を待つので，ここには来ない
                break
            case .requestReconversion:
                // 入力先の選んでいる文字は DLL が読むので，読んで reconvert で送ってもらう
                edits.append(.requestReconversion(maximumLength: UInt32(DefaultSettings.maximumReconversionLength)))
            case .openSettings:
                host.append(.openSettings)
            case .openWordRegistration(let word, let reading):
                // 入力先の選んでいる文字は DLL が読むので，読んで openWordRegistration で送ってもらう(InputSession は読める DLL のときだけ nil にする)
                if let word {
                    host.append(.openWordRegistration(word: word, reading: reading ?? ""))
                } else {
                    edits.append(.requestWordRegistration(maximumLength: UInt32(DefaultSettings.maximumUserDictionaryWordLength)))
                }
            case .openUserDictionary:
                host.append(.openUserDictionary)
            case .openMenu:
                edits.append(.showMenu)
            case .sendKey(let event):
                guard let key = WireKey(sending: event.key) else { break }
                edits.append(.sendKey(key: key, modifiers: WireModifiers(shift: event.modifiers.contains(.shift), control: event.modifiers.contains(.control), alt: false)))
            case .toggleLiveConversion:
                host.append(.toggleLiveConversion)
            case .showHandwriting:
                host.append(.showHandwriting)
            case .showPalette(let panel):
                ui.append(.showPalette(panel: WirePalettePanel(panel, cellSize: paletteCellSize, scale: paletteScale), anchor: anchor))
            case .hidePalette:
                ui.append(.hidePalette)
            case .runCommand(let command):
                host.append(.runCommand(command))
            }
        }
        // 候補のウィンドウは 1 つで，モードの表示は一覧や分岐図と同じウィンドウに出す．一覧か分岐図を出したままモードを切り替えたとき
        // (文節を打ち直しているあいだの かな・英数 の切り替え)は，モードの表示で一覧や分岐図を消さない(macOS はモードの表示が別のウィンドウ)
        var panelShown = false
        ui = ui.filter { command in
            switch command {
            case .showBranchMap, .showCandidates: panelShown = true
            case .hide: panelShown = false
            case .showMode: return !panelShown
            default: break
            }
            return true
        }
        // 候補のウィンドウを組み立て中の文字の途中(今打っている文節・選んでいる文節)にそろえるときは，その位置を組み立て中の文字の
        // 書き換えに添える．画面の上の位置は入力先のアプリにしか分からないので，DLL がその字の位置を求めて送り直す(macOS は panelAnchor)
        let panelAnchor = actions.lazy.compactMap { action -> Int? in
            if case .showCandidates(let panel) = action { return panel.anchor }
            return nil
        }.first
        if let panelAnchor, let index = edits.lastIndex(where: { if case .setComposition = $0 { true } else { false } }),
           case .setComposition(let segments, let caret, _, let replaced) = edits[index] {
            edits[index] = .setComposition(segments: segments, caret: caret, panelAnchor: UInt32(clamping: panelAnchor), replacedLength: replaced)
        }
    }
}

extension WireLearnedEntry {
    public init(_ entry: LearnedEntry) {
        let rejected: String? = if case .correction(let rejected) = entry.kind { rejected } else { nil }
        self.init(reading: entry.reading, text: entry.text, rejected: rejected, count: UInt32(clamping: entry.count))
    }

    /// 消すものを指す値．日は一覧に送らないので 0 にする(LearnedContents.remove は比べない)
    var entry: LearnedEntry {
        LearnedEntry(kind: rejected.map { .correction(rejected: $0) } ?? .phrase, reading: reading, text: text, count: Int(count), lastDay: 0)
    }
}

extension SymbolRule.Kind {
    public init(_ kind: WireSymbolKind) {
        switch kind {
        case .sequence: self = .sequence
        case .reading: self = .reading
        case .key: self = .key
        }
    }
}

extension WireSymbolItem {
    public init(_ item: SymbolRuleEditing.Item) {
        let origin: WireSymbolOrigin = switch item.origin {
        case .standard: .standard
        case .changed: .changed
        case .added: .added
        }
        self.init(input: item.input, output: item.output, isEnabled: item.isEnabled, origin: origin)
    }
}

extension WireDictionaryAddResult {
    public init(_ result: UserDictionaryEditing.AddResult) {
        switch result {
        case .added: self = .added
        case .alreadyRegistered: self = .alreadyRegistered
        case .invalid: self = .invalid
        case .full: self = .full
        }
    }
}

extension WireNote {
    init(_ note: Note) {
        let tone: WireNoteTone = switch note.tone {
        case .correction: .correction
        case .suggestion: .suggestion
        case .info: .info
        }
        self.init(tone: tone, title: note.title, subject: note.subject, key: note.key, keyAction: note.keyAction, text: note.text)
    }
}
