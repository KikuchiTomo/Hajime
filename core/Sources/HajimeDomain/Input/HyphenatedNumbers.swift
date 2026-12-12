/// 読みの中の，「-」と数字の並び(「A-1」「2-3日」「-3度」)．
///
/// 変換の辞書は「-3」を「マイナス三」と読むので，型番や範囲の「-」まで「Aマイナス一」「2マイナス三日」になる．
/// 打ったとおりの数字は，変換しても変えない
public enum HyphenatedNumbers {
    private static let minus = "マイナス"
    private static let kanjiDigits: Set<Character> = Set("〇零一二三四五六七八九十百千万")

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
        guard !runs.isEmpty, text.contains(minus), !reading.contains("まいなす") else { return nil }
        var result = "", rest = Substring(text), used = 0
        while !rest.isEmpty {
            if rest.hasPrefix(minus) {
                let digits = rest.dropFirst(minus.count).prefix { kanjiDigits.contains($0) || $0.isNumber }
                guard !digits.isEmpty, used < runs.count else { return nil }
                result += runs[used]
                used += 1
                rest = rest.dropFirst(minus.count + digits.count)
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
}
