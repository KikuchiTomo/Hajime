/// 親指シフト入力の配列「NICOLA」．日本語入力コンソーシアムの「NICOLA配列規格書」
/// (http://nicola.sunicom.co.jp/spec/kikaku.htm)の図 1 と「4. 文字の選択」を読み，このプロジェクトで表に起こした．
///
/// 文字のキー 1 つに 3 つまでの文字を割り当て，左右の親指キーと同時に打って選ぶ．
/// 文字のキーは，かな入力(KanaLayout)と同じくキーの位置(JIS キーボードの刻印)で引くので，OS のキーボードの配列によらない．
/// 表に無いキー(数字・ほかの記号・テンキー)は，ローマ字入力と同じに扱う．
/// NICOLA をもとにした配列(ChordPreset の表のうち，単打・左右の親指・Shift の面だけのもの)も，この形にして同じ判定で使う
public struct ThumbShiftLayout: Sendable {
    /// 左右の親指キー
    public enum Thumb: Sendable, Equatable, CaseIterable {
        case left
        case right
    }

    private struct Entry {
        var plain: String?
        var left: String?
        var right: String?
    }

    private let entries: [String: Entry]
    /// Shift を押しながら打つキーの文字
    private let shifted: [String: String]

    private init(entries: [String: Entry], shifted: [String: String] = [:]) {
        self.entries = entries
        self.shifted = shifted
    }

    /// 配列の表から作る．単打・左右の親指・Shift の面のほかの行は使わない
    init(_ sheet: LayoutSheet) {
        var entries: [String: Entry] = [:]
        var shifted: [String: String] = [:]
        for rule in sheet.rules {
            switch (rule.kind, rule.keys.count, rule.keys.last) {
            case (.held, _, let key?): shifted[key] = rule.output
            case (_, 2, ChordLayout.leftThumbName): entries[rule.keys[0], default: Entry()].left = rule.output
            case (_, 2, ChordLayout.rightThumbName): entries[rule.keys[0], default: Entry()].right = rule.output
            default: entries[rule.keys[0], default: Entry()].plain = rule.output
            }
        }
        self.init(entries: entries, shifted: shifted)
    }

    /// 規格書が割り当てを決めていない組み合わせは nil．親指キーと同時に打っても単独の文字にする
    public static let nicola: ThumbShiftLayout = {
        let rows: [(key: String, plain: String, left: String?, right: String?)] = [
            // D 段
            ("q", "。", "ぁ", nil), ("w", "か", "え", "が"), ("e", "た", "り", "だ"), ("r", "こ", "ゃ", "ご"), ("t", "さ", "れ", "ざ"),
            ("y", "ら", "ぱ", "よ"), ("u", "ち", "ぢ", "に"), ("i", "く", "ぐ", "る"), ("o", "つ", "づ", "ま"), ("p", "，", "ぴ", "ぇ"),
            ("@", "、", nil, nil), ("[", "゛", "゜", "゜"),
            // C 段．「う゛」は規格書の備考(C01 の左上に配置する)に従う
            ("a", "う", "を", "ゔ"), ("s", "し", "あ", "じ"), ("d", "て", "な", "で"), ("f", "け", "ゅ", "げ"), ("g", "せ", "も", "ぜ"),
            ("h", "は", "ば", "み"), ("j", "と", "ど", "お"), ("k", "き", "ぎ", "の"), ("l", "い", "ぽ", "ょ"), (";", "ん", nil, "っ"),
            // B 段
            ("z", "．", "ぅ", nil), ("x", "ひ", "ー", "び"), ("c", "す", "ろ", "ず"), ("v", "ふ", "や", "ぶ"), ("b", "へ", "ぃ", "べ"),
            ("n", "め", "ぷ", "ぬ"), ("m", "そ", "ぞ", "ゆ"), (",", "ね", "ぺ", "む"), (".", "ほ", "ぼ", "わ"), ("/", "・", nil, "ぉ"),
        ]
        return ThumbShiftLayout(entries: Dictionary(uniqueKeysWithValues: rows.map { ($0.key, Entry(plain: $0.plain, left: $0.left, right: $0.right)) }))
    }()

    /// 表にあるキーか(キーの刻印で)
    public func uses(_ key: String) -> Bool { entries[key] != nil }

    /// キーの刻印と，同時に打った親指キー(単独なら nil)の出力．表に無いキーは nil
    public func output(forKey key: String, thumb: Thumb?) -> String? {
        guard let entry = entries[key] else { return nil }
        return switch thumb {
        case nil: entry.plain
        case .left: entry.left ?? entry.plain
        case .right: entry.right ?? entry.plain
        }
    }

    /// Shift を押しながら打ったキーの出力．行が無ければ nil
    public func shiftedOutput(for event: KeyEvent) -> String? {
        guard event.modifiers == .shift, let key = Self.key(of: event) else { return nil }
        return shifted[key]
    }

    /// 打ったキーの刻印
    public static func key(of event: KeyEvent) -> String? {
        event.keyLabel ?? (event.key == .yen ? ChordLayout.yenName : nil)
    }
}

/// 親指キーに使うキー．英語と日本語のキーボードで刻印が違うので，同じ位置のキーを組にする
public enum ThumbShiftKeys: String, Sendable, Equatable, Codable, CaseIterable {
    /// 左が無変換(macOS の JIS キーボードでは英数)，右が変換(かな)
    case muhenkanHenkan
    /// 左が Space，右が変換(かな)
    case spaceHenkan
    /// 左が無変換(英数)，右が Space
    case muhenkanSpace

    /// キーが親指キーなら左右のどちらか．親指キーでなければ nil
    public func thumb(for key: KeyEvent.Key) -> ThumbShiftLayout.Thumb? {
        switch key {
        case .muhenkan, .eisu: self == .spaceHenkan ? nil : .left
        case .henkan, .kana: self == .muhenkanSpace ? nil : .right
        case .space:
            switch self {
            case .muhenkanHenkan: nil
            case .spaceHenkan: .left
            case .muhenkanSpace: .right
            }
        default: nil
        }
    }

    /// 左右の親指キーの，同時打鍵の配列(ChordLayout)でのキーの名前
    public var names: (left: String, right: String) {
        switch self {
        case .muhenkanHenkan: (ChordLayout.muhenkanName, ChordLayout.henkanName)
        case .spaceHenkan: (ChordLayout.spaceName, ChordLayout.henkanName)
        case .muhenkanSpace: (ChordLayout.muhenkanName, ChordLayout.spaceName)
        }
    }

    /// 親指キーになるキー(入力していないときにも IME が受け取るキーの表に入れる)
    public var keys: [KeyEvent.Key] {
        [.muhenkan, .eisu, .henkan, .kana, .space].filter { thumb(for: $0) != nil }
    }
}
