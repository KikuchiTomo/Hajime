import Foundation

/// 変換マクロ．変換中に選んでいる語を，決まった形に整える(「東京」→「【東京】」「東京(とうきょう)」)．
/// 連想変換のキーで出す一覧の「整形」のまとまりに並ぶ(AssociationFinder)．形は TextTemplate の書き方で，`{text}` が選んでいる語，`{reading}` がその読み．
/// 日時・乱数・変換(`{reading|romaji}`)など，動的なユーザー辞書と同じ書き方をすべて使える
public struct ConversionMacro: Sendable, Equatable, Codable, Hashable, Identifiable {
    public var id: String
    public var pattern: String
    public var isEnabled: Bool
    /// このマクロを変換中に直接使うショートカット．押すと，選んでいる文節の選んでいる候補にこのマクロをかけた結果を，その文節に採る．
    /// 文字を打てなくなるキー(修飾キーの無い文字)と，修飾キーだけのキーは割り当てられない(canBind)
    public var shortcut: KeyStroke?

    public init(id: String = UUID().uuidString, pattern: String, isEnabled: Bool = true, shortcut: KeyStroke? = nil) {
        self.id = id
        self.pattern = pattern
        self.isEnabled = isEnabled
        self.shortcut = shortcut
    }

    /// ショートカットに割り当てられるキーか．修飾キーの無い文字のキーは，その文字を打てなくなるので割り当てられない
    public static func canBind(_ stroke: KeyStroke) -> Bool {
        !stroke.isPlainCharacter && !stroke.isSolo
    }

    /// 割り当てられないショートカット(canBind を満たさないキー)を外したマクロ
    public var droppingUnusableShortcut: ConversionMacro {
        guard let shortcut, !Self.canBind(shortcut) else { return self }
        var result = self
        result.shortcut = nil
        return result
    }

    /// 形の正しいマクロか．`{text}` か `{reading}` を含み，上限の長さ以内で，改行とタブを含まない
    public var isValid: Bool {
        UUID(uuidString: id) != nil && pattern.count <= DefaultSettings.maximumMacroPatternLength
            && (pattern.contains("{text") || pattern.contains("{reading"))
            && !pattern.contains(where: { $0.isNewline || $0 == "\t" })
    }

    /// 選んでいる語に当てはめた文字列．values は日時と乱数の作り方(語と読みは text と reading にする)
    public func apply(text: String, reading: String, values: TextTemplate.Values = .init()) -> String {
        var values = values
        values.text = text
        values.reading = reading
        return TextTemplate.expand(pattern, values: values)
    }

    /// 語と読みを並べる形(ルビ・読みを添える形)か．かなの語では語と読みが同じになるので出さないことがある(ConversionMacros.results)
    public var annotatesReading: Bool {
        let names = TextTemplate.names(in: pattern)
        return names.contains("text") && names.contains("reading")
    }
}

extension [ConversionMacro] {
    /// マクロを足すか，id のマクロの形を書き換える．同じ形のマクロは重ねず，書き換えたほう(足すときは元からあるほう)だけを残す．
    /// 残すマクロの id・ショートカットは変えない．形が誤っているか上限を超えるなら，変えずに false を返す
    public mutating func save(pattern: String, replacing id: String?) -> Bool {
        let macro = ConversionMacro(pattern: pattern)
        guard macro.isValid else { return false }
        if let index = firstIndex(where: { $0.id == id }) {
            self[index].pattern = pattern
            let kept = self[index].id
            removeAll { $0.pattern == pattern && $0.id != kept }
        } else if let index = firstIndex(where: { $0.pattern == pattern }) {
            self[index].isEnabled = true
        } else {
            guard count < DefaultSettings.maximumMacros else { return false }
            append(macro)
        }
        return true
    }
}

extension ConversionMacro {
    private enum CodingKeys: String, CodingKey {
        case id, pattern, isEnabled, shortcut
    }

    /// Windows の設定の画面は一覧の行を id なしで足すので，id が無ければ作る．
    /// ショートカットは，空の文字列(画面で空にした)と読めない書き方を「無し」にする
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let notation = try? container.decodeIfPresent(String.self, forKey: .shortcut)
        self.init(id: try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
                  pattern: try container.decode(String.self, forKey: .pattern),
                  isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
                  shortcut: notation.flatMap { KeyStroke(notation: $0) })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(pattern, forKey: .pattern)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encodeIfPresent(shortcut, forKey: .shortcut)
    }
}

extension ConversionMacro: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "ConversionMacro(patternLength: \(pattern.count))" }
    public var debugDescription: String { description }
}

/// マクロのショートカットが効かなくなる理由
public enum MacroShortcutConflict: Sendable, Equatable {
    /// キー設定の表の，変換中に効く行が先に使われる
    case keymap(KeymapCommand)
    /// 一覧の上にある，オンの別のマクロが先に使われる
    case macro(id: String)
}

public enum ConversionMacros {
    /// 変換中に stroke を押したときに使うマクロ．ショートカットを割り当てたオンのマクロのうち，一覧の上にあるもの
    public static func macro(for stroke: KeyStroke, in macros: [ConversionMacro]) -> ConversionMacro? {
        macros.first { $0.isEnabled && $0.isValid && $0.shortcut == stroke }
    }

    /// macro のショートカットが，ほかに負けて効かないか．キー設定の表の変換中の行を先に使い(表は利用者がすべてのキー操作を決めるものなので，
    /// マクロのショートカットで確定や取り消しのキーを奪わない)，次に一覧の上にあるオンのマクロを使う．負けなければ nil
    public static func conflict(of macro: ConversionMacro, in macros: [ConversionMacro], keymap: Keymap) -> MacroShortcutConflict? {
        guard let shortcut = macro.shortcut else { return nil }
        if let command = keymap.command(for: shortcut, in: .converting) { return .keymap(command) }
        let earlier = macros.prefix { $0.id != macro.id }
        if let other = earlier.first(where: { $0.isEnabled && $0.isValid && $0.shortcut == shortcut }) { return .macro(id: other.id) }
        return nil
    }

    /// 選んでいる語に，使えるマクロをすべて当てはめた文字列(元の語と同じもの・重なるものは除く)．
    /// skipsSameReading なら，語が読みと同じ(かなの語)ときに語と読みを並べる形を除く(「とうきょう(とうきょう)」を出さない)
    public static func results(text: String, reading: String, macros: [ConversionMacro], values: TextTemplate.Values = .init(),
                               skipsSameReading: Bool = false) -> [String] {
        var seen: Set<String> = [text]
        let sameReading = skipsSameReading && KanaWidth.hiragana(from: text) == KanaWidth.hiragana(from: reading)
        return macros.filter { $0.isEnabled && $0.isValid && !(sameReading && $0.annotatesReading) }
            .map { $0.apply(text: text, reading: reading, values: values) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
