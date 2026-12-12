/// 日本語のモードで記号のキーを押したときに読みに入れる文字．
public enum SymbolTable {
    /// 通常のプロファイルだけで全角にする記号．プログラミングでは半角のまま使う(R-06)
    private static let standardOnly: [Character: String] = [
        "~": "〜",
        "!": "！", "?": "？", "(": "（", ")": "）",
        ":": "：", ";": "；", "{": "｛", "}": "｝",
        "<": "＜", ">": "＞", "\"": "”", "'": "’",
        "&": "＆", "%": "％", "#": "＃", "$": "＄",
        "@": "＠", "*": "＊", "+": "＋", "=": "＝",
        "^": "＾", "_": "＿", "|": "｜", "`": "｀",
    ]

    /// 入れる文字を利用者が 1 つずつ変えられる記号のキー(SymbolRule の .key)．設定の画面に並べる順．
    /// 「-」(長音とハイフン)と「\」(¥ キーの設定)は，ほかの決まりで文字が決まるので入れない
    public static let keys: [Character] = [
        "!", "?", "(", ")", "[", "]", "{", "}", "<", ">", ",", ".", "/", ":", ";", "~", "\"", "'", "`", "&", "%", "#", "$", "@", "*", "+", "=", "^", "_", "|",
    ]

    public static func text(for character: Character, profile: AppProfile, settings: Settings) -> String {
        // 句読点はプロファイルによらず設定の文字にする．日本語の文の中でしか使わないため
        guard character == "," || character == "." || !profile.prefersHalfwidthSymbols else { return String(character) }
        if let rule = settings.symbolRules.last(where: { $0.kind == .key && $0.input == String(character) }) {
            return rule.isEnabled ? rule.output : String(character)
        }
        return defaultText(for: character, settings: settings)
    }

    /// 利用者が半角のままにした記号のキーか(エディタとターミナルでは，利用者の決まりによらず半角なので false)
    public static func isHalfwidthByRule(_ character: Character, profile: AppProfile, settings: Settings) -> Bool {
        !profile.prefersHalfwidthSymbols && settings.symbolRules.contains { $0.kind == .key && $0.input == String(character) }
            && text(for: character, profile: profile, settings: settings) == String(character)
    }

    /// 利用者が記号のキーの文字を変えていないときの文字．句読点・括弧・「/」は，それぞれの設定の文字
    public static func defaultText(for character: Character, settings: Settings) -> String {
        switch character {
        case ",": settings.punctuation.comma
        case ".": settings.punctuation.period
        case "[": settings.brackets.open
        case "]": settings.brackets.close
        case "/": settings.slash.text
        default: standardOnly[character] ?? String(character)
        }
    }

    /// 開き括弧と，対応する閉じ括弧．「＜」は不等号や矢印(「<-」)にも打つので入れない
    private static let bracketPairs: [Character: Character] = [
        "「": "」", "『": "』", "（": "）", "［": "］", "｛": "｝", "【": "】", "〔": "〕", "〈": "〉", "《": "》",
    ]

    /// 開き括弧に対応する閉じ括弧．開き括弧でなければ nil
    public static func closingBracket(for character: Character) -> Character? {
        bracketPairs[character]
    }

    /// 句読点か(設定の句読点の文字か)
    public static func isPunctuation(_ text: String, settings: Settings) -> Bool {
        text == self.text(for: ",", profile: .standard, settings: settings) || text == self.text(for: ".", profile: .standard, settings: settings)
    }

    /// 打った記号まで確定するか．「句読点で確定」(punctuationCommits)と「？と！で確定」(questionExclamationCommits)の設定に従う
    public static func commitsComposition(after text: String, settings: Settings) -> Bool {
        (settings.punctuationCommits && isPunctuation(text, settings: settings))
            || (settings.questionExclamationCommits && sentenceEndMarks.contains(text))
    }

    /// 「？と！で確定」で確定する記号．エディタとターミナルでは半角のまま読みに入るので，半角も含める
    private static let sentenceEndMarks: Set<String> = ["？", "！", "?", "!"]

    /// 数字のあとの「.」「,」(小数点と桁区切り．「3.14」「1,000」)．設定(numberSeparators)がオンで直前の文字が数字なら，
    /// その数字と同じ幅の「.」「,」(全角なら「．」「，」)．そうでなければ nil で，句読点にする
    public static func numberSeparator(for character: Character, after previous: Character?, settings: Settings) -> String? {
        guard settings.numberSeparators, character == "." || character == ",", let previous, let width = digitWidth(previous) else { return nil }
        return width == .fullwidth ? KanaWidth.fullwidthASCII(from: String(character)) : String(character)
    }

    /// 数字のあとに打った「/」「:」か(設定 numberSeparators がオンのとき)．続けて数字を打つと日付・時刻の区切りになる
    /// (separatorBetweenDigits)ので，ローマ字の表に同じキーの行(AZIK の「:」→「ー」)があっても，表より先にこちらを使う
    public static func mayJoinDigits(_ character: Character, after previous: Character?, settings: Settings) -> Bool {
        guard settings.numberSeparators, character == "/" || character == ":", let previous else { return false }
        return digitWidth(previous) != nil
    }

    /// 数字のあいだの「/」「:」(日付・時刻・分数．「2026/09/30」「12:30」「1/2」)．数字のあとに打った「/」「:」は，続く文字が決まるまで
    /// いつもの記号(・や：)にしておき，続けて数字を打ったら，前の数字と同じ幅の「/」「:」に置き換える(数字が続かなければそのまま)．
    /// - Parameter tail: 読みの末尾の 2 文字(数字と，そのあとに打った記号)
    /// - Returns: 記号の代わりに置く文字．置き換えないとき(設定がオフ・数字のあとでない・もう同じ文字)は nil
    public static func separatorBetweenDigits(tail: [Character], settings: Settings) -> String? {
        guard settings.numberSeparators, tail.count == 2, let width = digitWidth(tail[0]) else { return nil }
        let mark: Character
        switch String(tail[1]) {
        case text(for: "/", profile: .standard, settings: settings), "/", "／": mark = "/"
        case text(for: ":", profile: .standard, settings: settings), ":": mark = ":"
        default: return nil
        }
        let separator = width == .fullwidth ? KanaWidth.fullwidthASCII(from: String(mark)) : String(mark)
        return separator == String(tail[1]) ? nil : separator
    }

    /// 英数字のあとの「-」(ハイフン．「A-1」「3-4」)．設定(alphanumericHyphen)がオンで直前の文字が英数字なら，
    /// その文字と同じ幅の「-」(全角なら「－」)．そうでなければ nil で，長音にする
    public static func hyphen(after previous: Character?, settings: Settings) -> String? {
        guard settings.alphanumericHyphen, let previous, Composition.isAlphanumeric(previous) else { return nil }
        return previous.isASCII ? "-" : KanaWidth.fullwidthASCII(from: "-")
    }

    /// 読みの先頭に「-」で打った長音に数字を続けたとき(「-3」)，長音の代わりに置く符号．数字と同じ幅の「-」．
    /// 先頭の「-」は続く文字が決まるまで長音にしておく(「->」を「→」に，「--」を「ーー」にするため)．設定がオフなら nil
    public static func sign(before digit: Character, settings: Settings) -> String? {
        guard settings.alphanumericHyphen, let width = digitWidth(digit) else { return nil }
        return width == .fullwidth ? KanaWidth.fullwidthASCII(from: "-") : "-"
    }

    /// 数字(半角か全角)の幅．数字でなければ nil
    private static func digitWidth(_ character: Character) -> CharacterWidth? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x30...0x39: return .halfwidth
        case 0xFF10...0xFF19: return .fullwidth
        default: return nil
        }
    }
}
