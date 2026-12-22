/// 見出しと説明の折り返し．1 行に収まらなければ，文ごとに行を分け，まだ収まらない文は語の切れ目で折り返す．
/// 最後の行に 1〜2 文字だけが残らないよう，前の行の終わりの語を下ろす．OS の折り返しは字の数で切るので，語の途中で切れる．
/// Windows と Linux の settings::onboarding::lines と同じ規則で，同じ行になることを design/onboarding/lines.json で確かめる
public enum OnboardingLines {
    /// 最後の行の，いちばん短い幅(行の幅に掛ける)
    private static let shortestLast = 0.2
    /// 行の頭に置けない字(前の語に付ける)
    private static let closing: Set<Character> = ["、", "。", "・", "」", "』", "）", ")", "？", "！", "ー", "〜", "～", " "]
    /// 語の終わりになる仮名(助詞と活用の終わり)．「切り替え」「取り消し」「割り当て」のような語の中では切らない
    private static let particles = Set<Character>("はがをにでとものへやらてたるいなくす")

    /// text を幅 width に収まる行に分ける．measure は 1 行の幅
    public static func lines(_ text: String, width: Double, measure: (String) -> Double) -> [String] {
        if measure(text) <= width { return [text] }
        return sentences(text).flatMap { sentenceLines($0, width: width, measure: measure) }
    }

    private static func isHiragana(_ letter: Character) -> Bool {
        ("ぁ"..."ゖ").contains(letter)
    }

    private static func breaks(previous: Character?, before: Character, after: Character) -> Bool {
        if closing.contains(after) { return false }
        switch before {
        case "、", "。", "・", "」": return true
        // 「2 種類」の数と，「Shift で」の助詞は離さない
        case " ": return !isHiragana(after) && !(previous.map { $0.isASCII && $0.isNumber } ?? false)
        // 「この機能」は離さない
        case "の" where previous == "こ": return false
        default: return particles.contains(before) && !isHiragana(after)
        }
    }

    /// 語(行を変えられる所で切ったもの)．つなぐと元の文になる
    private static func phrases(_ text: String) -> [String] {
        let letters = Array(text)
        var phrases = [""]
        for (index, letter) in letters.enumerated() {
            if index > 0, breaks(previous: index > 1 ? letters[index - 2] : nil, before: letters[index - 1], after: letter) { phrases.append("") }
            phrases[phrases.count - 1].append(letter)
        }
        return phrases
    }

    /// 文(「。」で終わる)ごとに分ける
    private static func sentences(_ text: String) -> [String] {
        var sentences = [""]
        for letter in text {
            if sentences[sentences.count - 1].last == "。" { sentences.append("") }
            sentences[sentences.count - 1].append(letter)
        }
        return sentences.map { trimmed($0[...]) }
    }

    private static func trimmed(_ text: Substring) -> String {
        var text = text
        while text.first == " " { text.removeFirst() }
        while text.last == " " { text.removeLast() }
        return String(text)
    }

    private static func sentenceLines(_ text: String, width: Double, measure: (String) -> Double) -> [String] {
        func shown(_ line: [String]) -> String { trimmed(line.joined()[...]) }
        var lines: [[String]] = [[]]
        for phrase in phrases(text) {
            let candidate = lines[lines.count - 1] + [phrase]
            if candidate.count == 1 || measure(shown(candidate)) <= width {
                lines[lines.count - 1] = candidate
            } else {
                lines.append([phrase])
            }
        }
        // 短い最後の行に，前の行の終わりの語を下ろす
        while lines.count > 1 {
            let last = lines.count - 1
            if measure(shown(lines[last])) >= width * shortestLast || lines[last - 1].count < 2 { break }
            lines[last].insert(lines[last - 1].removeLast(), at: 0)
        }
        return lines.map(shown)
    }
}
