/// キー設定の表のファイルを読み書きする(R-17)．
///
/// 読める形式は，ファイルの中身から見分ける．
/// - Hajime IME の表: 先頭の行が「# hajime-keymap」．「状態<タブ>キー<タブ>コマンド」の行(Keymap.rows(from:) と同じ形)．
///   `#` で始まる行はコメント．書き出すのもこの形
/// - Google 日本語入力(Mozc)の形式: 先頭の行が「status<タブ>key<タブ>command」．「状態<タブ>キー<タブ>コマンド」の行で，
///   キーは「Ctrl Shift a」のように空白で区切る．公開されている形式の説明に合わせて，こちらの状態・キー・コマンドに対応づけられる行だけを取り込む
///
/// ほかの IME のコードや表は写していない．対応づけられなかった行は，行の番号・内容・理由を返す(KeymapFile.Skipped)
public struct KeymapFile: Sendable, Equatable {
    public enum Format: String, Sendable, Equatable, CaseIterable {
        case hajime
        case mozc
    }

    /// 取り込めなかった理由
    public enum Reason: String, Sendable, Equatable, CaseIterable {
        /// 列の数や形が合わない
        case malformedRow
        /// こちらにない状態の行(予測の状態など)
        case unsupportedState
        /// こちらにないキー(ON・OFF・文字入力など)
        case unsupportedKey
        /// こちらにないコマンド(読みの中のカーソル移動など)
        case unsupportedCommand
        /// 状態では効かないコマンド
        case unavailableCommand
        /// 行数の上限を超えた
        case overLimit

        /// 利用者に見せる理由
        public var label: String {
            switch self {
            case .malformedRow: "形式が正しくない"
            case .unsupportedState: "対応していない状態"
            case .unsupportedKey: "対応していないキー"
            case .unsupportedCommand: "対応していないコマンド"
            case .unavailableCommand: "その状態では使えないコマンド"
            case .overLimit: "行数の上限を超えた"
            }
        }
    }

    /// 取り込めなかった行．line は 1 から数えたファイルの行の番号，text は行の内容(キー設定の行なので入力した文字は含まない)
    public struct Skipped: Sendable, Equatable {
        public var line: Int
        public var text: String
        public var reason: Reason

        public init(line: Int, text: String, reason: Reason) {
            self.line = line
            self.text = text
            self.reason = reason
        }
    }

    public static let hajimeHeader = "# hajime-keymap"

    public var format: Format
    public var entries: [KeymapEntry] = []
    public var skipped: [Skipped] = []

    public init(format: Format) {
        self.format = format
    }

    /// 取り込めなかった行の理由と数を「理由 n 行，…」の 1 つの文にする．無ければ空
    public var note: String {
        Reason.allCases.compactMap { reason in
            let count = skipped.filter { $0.reason == reason }.count
            return count == 0 ? nil : "\(reason.label) \(count) 行"
        }.joined(separator: "、")
    }

    // MARK: 読む

    public static func read(_ text: String) -> KeymapFile {
        var scalars = Substring(text).unicodeScalars
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        let lines = String(scalars).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let first = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? ""
        let format: Format = isMozcHeader(first) || (!first.hasPrefix("#") && isMozcRow(first)) ? .mozc : .hajime
        var file = KeymapFile(format: format)
        for (offset, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .newlines)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || (format == .mozc && isMozcHeader(trimmed)) { continue }
            switch format {
            case .hajime: file.add(hajimeRow: line, number: offset + 1)
            case .mozc: file.add(mozcRow: line, number: offset + 1)
            }
        }
        if file.entries.count > DefaultSettings.maximumKeymapEntries {
            for _ in DefaultSettings.maximumKeymapEntries..<file.entries.count { file.skipped.append(Skipped(line: 0, text: "", reason: .overLimit)) }
            file.entries = Array(file.entries.prefix(DefaultSettings.maximumKeymapEntries))
        }
        return file
    }

    private static func columns(_ line: String) -> [String] {
        line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isMozcHeader(_ line: String) -> Bool {
        columns(line).map { $0.lowercased() } == ["status", "key", "command"]
    }

    private static func isMozcRow(_ line: String) -> Bool {
        let columns = columns(line)
        return columns.count == 3 && mozcStates[columns[0]] != nil || mozcUnsupportedStates.contains(columns.first ?? "")
    }

    private mutating func add(hajimeRow line: String, number: Int) {
        let columns = Self.columns(line)
        guard columns.count == 3, let state = KeymapState(rawValue: columns[0]), let stroke = KeyStroke(notation: columns[1]) else {
            skipped.append(Skipped(line: number, text: line, reason: .malformedRow))
            return
        }
        guard let command = KeymapCommand(rawValue: columns[2]) else {
            skipped.append(Skipped(line: number, text: line, reason: .unsupportedCommand))
            return
        }
        guard command.isAvailable(in: state) else {
            skipped.append(Skipped(line: number, text: line, reason: .unavailableCommand))
            return
        }
        entries.append(KeymapEntry(state, stroke, command))
    }

    // MARK: Google 日本語入力(Mozc)の形式

    private static let mozcStates: [String: KeymapState] = [
        "DirectInput": .direct, "Precomposition": .idle, "Composition": .composing, "Conversion": .converting,
    ]
    /// 予測の窓の状態．入力中の予測と変換の窓はこちらでは入力中にまとまっているので，対応づけない
    private static let mozcUnsupportedStates: Set<String> = ["Suggestion", "Prediction", "ZeroQuerySuggestion"]

    private mutating func add(mozcRow line: String, number: Int) {
        let columns = Self.columns(line)
        guard columns.count == 3 else {
            skipped.append(Skipped(line: number, text: line, reason: .malformedRow))
            return
        }
        guard let state = Self.mozcStates[columns[0]] else {
            skipped.append(Skipped(line: number, text: line, reason: Self.mozcUnsupportedStates.contains(columns[0]) ? .unsupportedState : .malformedRow))
            return
        }
        guard let stroke = Self.mozcStroke(columns[1]) else {
            skipped.append(Skipped(line: number, text: line, reason: .unsupportedKey))
            return
        }
        guard let command = Self.mozcCommand(columns[2], in: state) else {
            skipped.append(Skipped(line: number, text: line, reason: .unsupportedCommand))
            return
        }
        guard command.isAvailable(in: state) else {
            skipped.append(Skipped(line: number, text: line, reason: .unavailableCommand))
            return
        }
        entries.append(KeymapEntry(state, stroke, command))
    }

    /// キーの名前．修飾キー(Ctrl・Alt・Shift．左右の区別は読み捨てる)と，キーを空白で並べる
    static func mozcStroke(_ text: String) -> KeyStroke? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let last = parts.last else { return nil }
        var stroke = KeyStroke(.space)
        for modifier in parts.dropLast() {
            switch modifier.lowercased() {
            case "ctrl", "leftctrl", "rightctrl": stroke.control = true
            case "alt", "leftalt", "rightalt": stroke.option = true
            case "shift", "leftshift", "rightshift": stroke.shift = true
            default: return nil
            }
        }
        let names: [String: KeyStroke.Key] = [
            "space": .space, "enter": .enter, "tab": .tab, "backspace": .backspace, "delete": .delete, "esc": .escape, "escape": .escape,
            "up": .up, "down": .down, "left": .left, "right": .right, "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown,
            "hankaku/zenkaku": .hankakuZenkaku, "kanji": .hankakuZenkaku, "henkan": .henkan, "muhenkan": .muhenkan, "eisu": .eisu, "kana": .kana,
        ]
        let lowered = last.lowercased()
        if let key = names[lowered] {
            stroke.key = key
        } else if lowered.count > 1, lowered.hasPrefix("f"), let number = Int(lowered.dropFirst()), KeyStroke.functionKeys.contains(number) {
            stroke.key = .function(number)
        } else if last.count == 1, let character = last.first, !character.isWhitespace {
            stroke.key = .character(lowered)
            if !character.isLetter { stroke.shift = false }
        } else {
            return nil
        }
        return stroke
    }

    /// コマンドの名前．状態によって同じ名前でも働きが違うもの(Convert)は状態で選ぶ．対応が無ければ nil
    static func mozcCommand(_ name: String, in state: KeymapState) -> KeymapCommand? {
        switch name {
        case "IMEOn": .japaneseMode
        case "IMEOff": .directMode
        case "ToggleAlphanumericMode": .toggleMode
        case "Commit": .commit
        case "CommitOnlyFirstSegment": .commitFirstSegment
        case "Cancel": .cancel
        case "Revert", "Undo": .undoCommit
        case "Convert", "PredictAndConvert": state == .converting ? .nextCandidate : .convert
        case "ConvertWithoutHistory": .convertWithoutLearning
        case "ConvertNext": .nextCandidate
        case "ConvertPrev": .previousCandidate
        case "ConvertNextPage": .nextCandidatePage
        case "ConvertPrevPage": .previousCandidatePage
        case "SegmentFocusLeft": .previousSegment
        case "SegmentFocusRight": .nextSegment
        case "SegmentFocusFirst": .firstSegment
        case "SegmentFocusLast": .lastSegment
        case "SegmentWidthExpand": .extendSegment
        case "SegmentWidthShrink": .shrinkSegment
        case "ConvertToHiragana": .toHiragana
        case "ConvertToFullKatakana": .toKatakana
        case "ConvertToHalfWidth": .toHalfwidthKatakana
        case "ConvertToFullAlphanumeric": .toFullwidthAlphanumeric
        case "ConvertToHalfAlphanumeric": .toHalfwidthAlphanumeric
        case "SwitchKanaType": .switchKanaType
        case "InsertSpace": .insertSpace
        case "InsertAlternateSpace": .insertAlternateSpace
        case "InsertHalfSpace": .insertHalfwidthSpace
        case "InsertFullSpace": .insertFullwidthSpace
        case "Backspace": .deleteBackward
        case "Reconvert": .reconvert
        case "DeleteSelectedCandidate": .forgetCandidate
        default: nil
        }
    }

    // MARK: 書く

    /// 書き出す内容．先頭に形式の印を付け，1 行が「状態<タブ>キー<タブ>コマンド」
    public static func text(for keymap: Keymap) -> String {
        let rows = keymap.entries.map { "\($0.state.rawValue)\t\($0.stroke.notation)\t\($0.command.rawValue)" }
        return ([hajimeHeader] + rows).joined(separator: "\n") + "\n"
    }
}
