/// JIS かな配列．キーの刻印(英数のときに入る文字．JIS キーボードの位置)から，かなを引く(R-05)．
///
/// キーの刻印で引くのは，キーボードの配列の設定(US・JIS)によらず，同じ位置のキーから同じかなを入れるため．
/// 刻印はアダプタがキーの位置から決める(macOS は仮想キーコード)．
///
/// US 配列のキーボードには「ろ」と「ー」のキーが無いので，「`」のキー(JIS の 半角/全角 の位置)を「ろ」，
/// Shift+「-」を「ー」にする(ほかの記号は，JIS と同じ位置のキーで打てる)
public enum KanaLayout {
    /// 刻印と，Shift なし・Shift ありのかな
    private static let jis: [String: (normal: String, shifted: String?)] = [
        "1": ("ぬ", nil), "2": ("ふ", nil), "3": ("あ", "ぁ"), "4": ("う", "ぅ"), "5": ("え", "ぇ"),
        "6": ("お", "ぉ"), "7": ("や", "ゃ"), "8": ("ゆ", "ゅ"), "9": ("よ", "ょ"), "0": ("わ", "を"),
        "-": ("ほ", nil), "^": ("へ", nil), "¥": ("ー", nil),
        "q": ("た", nil), "w": ("て", nil), "e": ("い", "ぃ"), "r": ("す", nil), "t": ("か", nil),
        "y": ("ん", nil), "u": ("な", nil), "i": ("に", nil), "o": ("ら", nil), "p": ("せ", nil),
        "@": ("゛", nil), "[": ("゜", "「"),
        "a": ("ち", nil), "s": ("と", nil), "d": ("し", nil), "f": ("は", nil), "g": ("き", nil),
        "h": ("く", nil), "j": ("ま", nil), "k": ("の", nil), "l": ("り", nil), ";": ("れ", nil),
        ":": ("け", nil), "]": ("む", "」"),
        "z": ("つ", "っ"), "x": ("さ", nil), "c": ("そ", nil), "v": ("ひ", nil), "b": ("こ", nil),
        "n": ("み", nil), "m": ("も", nil), ",": ("ね", "、"), ".": ("る", "。"), "/": ("め", "・"), "_": ("ろ", nil),
        "`": ("ろ", nil),
    ]
    /// JIS 配列で Shift+「-」が入れる文字．ほかの文字が入る配列(US など)には「¥」のキーが無い
    private static let shiftedHyphenInJIS: Character = "="

    public static func kana(forKey key: String, shift: Bool) -> String? {
        guard let entry = jis[key] else { return nil }
        return shift ? (entry.shifted ?? entry.normal) : entry.normal
    }

    /// 打ったキーのかな．かなの無いキーは nil
    public static func text(for event: KeyEvent, settings: Settings) -> String? {
        let shift = event.modifiers.contains(.shift)
        switch event.key {
        case .character(let character):
            guard let label = event.keyLabel else { return nil }
            if label == "-", shift, character != shiftedHyphenInJIS { return text(forKey: "¥", shift: false, settings: settings) }
            return text(forKey: label, shift: shift, settings: settings)
        case .yen:
            return text(forKey: "¥", shift: false, settings: settings)
        default:
            return nil
        }
    }

    /// 設定に合わせた文字．句読点・中黒・括弧は，ローマ字入力と同じく設定の文字にする
    public static func text(forKey key: String, shift: Bool, settings: Settings) -> String? {
        guard let kana = kana(forKey: key, shift: shift) else { return nil }
        switch kana {
        case "、": return settings.punctuation.comma
        case "。": return settings.punctuation.period
        case "・": return settings.slash.text
        case "「": return settings.brackets.open
        case "」": return settings.brackets.close
        default: return kana
        }
    }

    /// 濁点(゛)・半濁点(゜)を前のかなと合わせる．合わせられなければ nil
    public static func combine(_ base: Character, with mark: Character) -> Character? {
        switch mark {
        case "゛": voiced[base]
        case "゜": semiVoiced[base]
        default: nil
        }
    }

    private static let voiced: [Character: Character] = {
        var table: [Character: Character] = [:]
        for (plain, marked) in zip("かきくけこさしすせそたちつてとはひふへほ", "がぎぐげござじずぜぞだぢづでどばびぶべぼ") {
            table[plain] = marked
        }
        table["う"] = "ゔ"
        return table
    }()

    private static let semiVoiced: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("はひふへほ", "ぱぴぷぺぽ"))
}
