import Foundation

/// 前後の文字で書き方が決まる語の直し(左右 1〜2 字 + 表記 → 表記)．
///
/// 文の集まり(Tatoeba・Web・Wikipedia)で，同じ前後の文字に囲まれた同じ意味の語が 99% 以上同じ書き方で出るのに，
/// 変換が別の書き方を選ぶことがあるものだけを一覧にした(折 → おり，とお → 通 など)．
/// 一覧は，2 つの別々の文の集まりのどちらでも，その前後の文字で 10 回以上，合わせて 50 回以上出ることを条件にした．
/// 検証の文で，直して悪くなる文が 0 のものだけを残した．
public enum ContextWriting {
    /// 直す箇所: 文字の位置(Character の数え方で，文の先頭が 0)の範囲と，直したあとの書き方
    public struct Match: Equatable, Sendable {
        public let range: Range<Int>
        public let replacement: String
    }

    /// 一覧に，この語を直す行があるか．無い語だけの文は，文全体を調べなくてよい
    public static func hasRule(for word: String) -> Bool {
        guard let first = word.unicodeScalars.first else { return false }
        // 互換漢字(U+F900 以降)は，同じ字の普通の漢字と等しいとみなされるので，先頭の文字だけでは外さず語として比べる
        guard firstScalars.contains(first) || first.value >= 0xF900 else { return false }
        return words.contains(word)
    }

    /// 文の中の，一覧に当たる箇所(左から順に，重ならない)
    public static func matches(in text: String) -> [Match] {
        let marker: [Character] = ["^", "^"]
        let end: [Character] = ["$", "$"]
        let characters = marker + Array(text) + end
        let count = characters.count - end.count
        var found: [Match] = []
        var position = marker.count
        while position < count {
            if let rule = rulesByFirst[characters[position]]?.first(where: { $0.matches(characters, at: position, before: count) }) {
                found.append(Match(range: (position - marker.count) ..< (position - marker.count + rule.word.count), replacement: rule.replacement))
                position += rule.word.count
            } else {
                position += 1
            }
        }
        return found
    }

    /// 左右の文字数の組(長い文脈を先に見る)
    private static let contextSizes = [(2, 2), (2, 1), (1, 2), (1, 1)]

    private struct Rule {
        let word: [Character]
        let left: [Character]
        let right: [Character]
        let replacement: String

        /// position から始まる語と，その前後の文字が，この行と同じか．語は end より前で終わる
        func matches(_ characters: [Character], at position: Int, before end: Int) -> Bool {
            let after = position + word.count
            guard after <= end, position >= left.count, after + right.count <= characters.count else { return false }
            return characters[position ..< after].elementsEqual(word)
                && characters[(position - left.count) ..< position].elementsEqual(left)
                && characters[after ..< (after + right.count)].elementsEqual(right)
        }
    }

    private static let rules: [Rule] = table.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, !parts[2].isEmpty else { return nil }
        return Rule(word: Array(parts[2]), left: Array(parts[0]), right: Array(parts[1]), replacement: parts[3])
    }

    /// 語の先頭の文字ごとの行．長い語を先に，同じ長さの語は contextSizes の順に見る
    private static let rulesByFirst: [Character: [Rule]] = {
        var result: [Character: [Rule]] = [:]
        for length in Set(rules.map(\.word.count)).sorted(by: >) {
            for (left, right) in contextSizes {
                for rule in rules where rule.word.count == length && rule.left.count == left && rule.right.count == right {
                    result[rule.word[0], default: []].append(rule)
                }
            }
        }
        return result
    }()

    private static let words = Set(rules.map { String($0.word) })
    private static let firstScalars = Set(words.compactMap(\.unicodeScalars.first))

    /// 左の文字 TAB 右の文字 TAB 直す前の書き方 TAB 直したあとの書き方(文の先頭は ^^，終わりは $$)
    private static let table = """
    ^^\t、\t折\tおり
    と再\tし\t開\t会
    を\tり\tとお\t通
    業\tの\t社\t者
    """
}
