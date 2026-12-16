/// 親指シフト入力の配列「NICOLA」．日本語入力コンソーシアムの「NICOLA配列規格書」
/// (http://nicola.sunicom.co.jp/spec/kikaku.htm)の図 1 と「4. 文字の選択」を読み，このプロジェクトで表に起こした．
///
/// 文字のキー 1 つに 3 つまでの文字を割り当て，左右の親指キーと同時に打って選ぶ．
/// 文字のキーは，かな入力(KanaLayout)と同じくキーの位置(JIS キーボードの刻印)で引くので，OS のキーボードの配列によらない．
/// 表に無いキー(数字・ほかの記号・テンキー)は，ローマ字入力と同じに扱う
public enum ThumbShiftLayout {
    /// 左右の親指キー
    public enum Thumb: Sendable, Equatable, CaseIterable {
        case left
        case right
    }

    private struct Entry {
        let plain: String
        let left: String?
        let right: String?
    }

    /// 規格書が割り当てを決めていない組み合わせは nil．親指キーと同時に打っても単独の文字にする
    private static let nicola: [String: Entry] = {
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
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.key, Entry(plain: $0.plain, left: $0.left, right: $0.right)) })
    }()

    /// キーの刻印と，同時に打った親指キー(単独なら nil)の文字．表に無いキーは nil
    public static func kana(forKey key: String, thumb: Thumb?) -> String? {
        guard let entry = nicola[key] else { return nil }
        switch thumb {
        case nil: return entry.plain
        case .left: return entry.left ?? entry.plain
        case .right: return entry.right ?? entry.plain
        }
    }

    /// 設定に合わせた文字．「、」と「。」，「・」は，ローマ字入力・かな入力と同じく設定の文字にする．
    /// 規格書の「，」と「．」のキーは，設定の句読点に無いほうを打てるよう，そのまま「，」「．」を入れる
    public static func text(forKey key: String, thumb: Thumb?, settings: Settings) -> String? {
        guard let kana = kana(forKey: key, thumb: thumb) else { return nil }
        switch kana {
        case "、": return settings.punctuation.comma
        case "。": return settings.punctuation.period
        case "・": return settings.slash.text
        default: return kana
        }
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
        case .muhenkanHenkan: ("muhenkan", "henkan")
        case .spaceHenkan: ("space", "henkan")
        case .muhenkanSpace: ("muhenkan", "space")
        }
    }

    /// 親指キーになるキー(入力していないときにも IME が受け取るキーの表に入れる)
    public var keys: [KeyEvent.Key] {
        [.muhenkan, .eisu, .henkan, .kana, .space].filter { thumb(for: $0) != nil }
    }
}
