/// 同時打鍵の配列の行が出すもの．行の出力の文字列の中に，「{名前}」で操作を書く(「「」{left}」「{enter}」「{shift+left*7}」)．
/// 名前でない「{」は，そのままの文字として読む
public struct ChordOutput: Sendable, Equatable {
    public enum Step: Sendable, Equatable {
        case text(String)
        /// 開き括弧を入れ，組の閉じ括弧をその後ろに置く(「「」{left}」)
        case pair(open: String, close: String)
        case key(KeyEvent.Key, KeyEvent.Modifiers)
        /// 打ったキーを，配列が無いときと同じに扱う(「{key}」)
        case ownKey
        /// この文字のキーを打ったのと同じに扱う(「{6}」)．数字や記号の全角・半角は設定に従う
        case type(Character)
        /// 組み立て中の文字を確定する．組み立てていなければ何もしない(「{commit}」)
        case commit
        /// 組み立て中の文字を取り消す．組み立てていなければ何もしない(「{cancel}」)
        case cancel
        /// 日本語のモードか英数のモードにする(「{on}」「{off}」)
        case mode(InputMode)
    }

    public let steps: [Step]

    /// 打ったキーをそのまま使う出力(Step.ownKey だけ)
    static let ownKey = "{key}"
    /// 1 行に書ける操作の数の上限(くり返しも数える)
    static let maximumSteps = 24
    /// 「{名前*回数}」の回数の上限
    static let maximumRepeats = 9

    /// 空・長すぎる文字列・制御文字を含むものは nil
    public init?(_ text: String) {
        var steps: [Step] = []
        var literal = ""
        var length = 0
        func flush() {
            if !literal.isEmpty { steps.append(.text(literal)) }
            literal = ""
        }
        var rest = Substring(text)
        while let first = rest.first {
            if first == "{", let end = rest.dropFirst(2).firstIndex(of: "}"), let step = Self.steps(named: rest[rest.index(after: rest.startIndex)..<end]) {
                flush()
                steps += step
                rest = rest[rest.index(after: end)...]
            } else {
                guard !first.unicodeScalars.contains(where: Self.isForbidden) else { return nil }
                literal.append(first)
                length += 1
                rest = rest.dropFirst()
            }
        }
        flush()
        guard !steps.isEmpty, steps.count <= Self.maximumSteps, length <= DefaultSettings.maximumChordOutputLength else { return nil }
        self.steps = Self.pairing(steps)
    }

    /// 入れる文字(操作は除く)
    public var text: String {
        steps.map { step in
            switch step {
            case .text(let text): text
            case .pair(let open, let close): open + close
            default: ""
            }
        }.joined()
    }

    /// 最初の操作がキーか．押し続けたときにくり返すキー(Backspace・矢印)を見分ける
    public var startsWithKey: Bool {
        if case .key = steps.first { true } else { false }
    }

    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        [.control, .format, .unassigned, .privateUse, .surrogate].contains(scalar.properties.generalCategory)
    }

    /// 2 文字の括弧のすぐ後ろの「{left}」は，括弧の組を置く操作にまとめる
    private static func pairing(_ steps: [Step]) -> [Step] {
        var result: [Step] = []
        for step in steps {
            if step == .key(.left, []), case .text(let text)? = result.last, text.count == 2, let open = text.first, let close = text.last,
               SymbolTable.closingBracket(for: open) == close {
                result[result.count - 1] = .pair(open: String(open), close: String(close))
            } else {
                result.append(step)
            }
        }
        return result
    }

    private static let keys: [Substring: KeyEvent.Key] = [
        "backspace": .backspace, "delete": .delete, "escape": .escape, "enter": .enter, "left": .left, "right": .right, "up": .up, "down": .down,
        "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown, "henkan": .henkan, "hiragana": .function(6), "katakana": .function(7),
    ]

    /// 「{」と「}」の間の名前の操作．知らない名前は nil
    private static func steps(named name: Substring) -> [Step]? {
        switch name {
        case "key": return [.ownKey]
        case "commit": return [.commit]
        case "cancel": return [.cancel]
        case "on": return [.mode(.japanese)]
        case "off": return [.mode(.direct)]
        default: break
        }
        if name.count == 1, let character = name.first, character != "{", character != "}" {
            // ASCII でない文字は，アプリにその文字のキーとして送る(前に送ったキーが働いたあとに入れる全角の空白など)
            return character.isASCII ? [.type(character)] : [.key(.character(character), [])]
        }
        let parts = name.split(separator: "*", omittingEmptySubsequences: false)
        guard parts.count <= 2, let count = parts.count == 2 ? Int(parts[1]) : 1, (1...maximumRepeats).contains(count) else { return nil }
        var modifiers = KeyEvent.Modifiers()
        var key = parts[0]
        while let plus = key.firstIndex(of: "+") {
            switch key[..<plus] {
            case "shift": modifiers.insert(.shift)
            case "ctrl": modifiers.insert(.control)
            default: return nil
            }
            key = key[key.index(after: plus)...]
        }
        if let named = keys[key] { return Array(repeating: .key(named, modifiers), count: count) }
        // 文字のキーは Ctrl との組み合わせだけ(「{ctrl+c}」)
        guard modifiers.contains(.control), key.count == 1, let character = key.first, character.isASCII, character.isLowercase else { return nil }
        return Array(repeating: .key(.character(character), modifiers), count: count)
    }
}

extension ChordOutput: CustomStringConvertible, CustomDebugStringConvertible {
    // 入れる文字は入力内容なので，ログには操作の数だけを出す
    public var description: String { "ChordOutput(steps: \(steps.count))" }
    public var debugDescription: String { description }
}
