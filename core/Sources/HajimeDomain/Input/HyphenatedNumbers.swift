/// 読みの中の，「-」と数字の並び(「A-1」「2-3日」「-3度」)．
///
/// 変換の辞書は「-3」を「マイナス三」と読むので，型番や範囲の「-」まで「Aマイナス一」「2マイナス三日」になる．
/// 打ったとおりの数字は，変換しても変えない
public enum HyphenatedNumbers {
    private static let minus = "マイナス"
    private static let digits: [Character: Int] = ["〇": 0, "零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    private static let smallUnits: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
    private static let largeUnits: [Character: Int] = ["万": 10_000, "億": 100_000_000, "兆": 1_000_000_000_000]

    /// 読みの中の「-」と数字の並びを，出てくる順に返す(「A-1」→ -1)．半角のものだけ
    public static func runs(in reading: String) -> [String] {
        var runs: [String] = []
        var current: String?
        for character in reading {
            if character == "-" {
                if let current, current.count > 1 { runs.append(current) }
                current = "-"
            } else if let run = current, character.isASCII, character.isNumber {
                current = run + String(character)
            } else {
                if let current, current.count > 1 { runs.append(current) }
                current = nil
            }
        }
        if let current, current.count > 1 { runs.append(current) }
        return runs
    }

    /// 変換した文(text)の「マイナス三」を，打ったとおりの「-3」に戻したもの．戻すところが無いか，打った並びと対応しなければ nil
    public static func restored(_ text: String, reading: String) -> String? {
        let runs = runs(in: reading)
        guard !runs.isEmpty, text.contains(minus), !reading.contains("まいなす"), !containsDecimal(reading) else { return nil }
        var result = "", rest = Substring(text), used = 0
        while !rest.isEmpty {
            if rest.hasPrefix(minus) {
                // 値が打った数と同じところまで．「-3せん」の「マイナス三千」は「三」だけを戻して「千」を残す
                let numerals = rest.dropFirst(minus.count).prefix { digit($0) != nil || smallUnits[$0] != nil || largeUnits[$0] != nil }
                guard used < runs.count, let typed = Int(runs[used].dropFirst()),
                      let length = (0...numerals.count).reversed().first(where: { value(of: numerals.prefix($0)) == typed }) else { return nil }
                result += runs[used]
                used += 1
                rest = rest.dropFirst(minus.count + length)
            } else if used < runs.count, rest.hasPrefix(runs[used]) {
                // 打ったとおりに残っている並び
                result += runs[used]
                rest = rest.dropFirst(runs[used].count)
                used += 1
            } else {
                result.append(rest.removeFirst())
            }
        }
        return used == runs.count ? result : nil
    }

    /// 「-3.5」のような小数を含むか．小数点より後ろの対応が分からないので，変えない
    private static func containsDecimal(_ reading: String) -> Bool {
        let characters = Array(reading)
        return characters.indices.dropFirst().dropLast().contains {
            [".", "．"].contains(characters[$0]) && digit(characters[$0 - 1]) != nil && digit(characters[$0 + 1]) != nil
        }
    }

    private static func digit(_ character: Character) -> Int? { digits[character] ?? character.wholeNumberValue.flatMap { $0 < 10 ? $0 : nil } }

    /// 数字と漢数字の並びの値(「千二百三十四」「一二三四」「1234」)．空か，大きすぎるときは nil
    private static func value(of numerals: Substring) -> Int? {
        guard !numerals.isEmpty, numerals.count <= DefaultSettings.maximumNumberFormDigits else { return nil }
        var total = 0, section = 0, current: Int?
        for character in numerals {
            if let unit = largeUnits[character] {
                let count = section + (current ?? 0)
                // 万・億・兆の前は 4 桁まで．それより大きい数は読み違いか，桁があふれる
                guard count < 10_000 else { return nil }
                total += max(count, 1) * unit
                (section, current) = (0, nil)
            } else if let unit = smallUnits[character] {
                section += (current ?? 1) * unit
                current = nil
            } else if let digit = digit(character) {
                current = (current ?? 0) * 10 + digit
            }
        }
        return total + section + (current ?? 0)
    }
}
