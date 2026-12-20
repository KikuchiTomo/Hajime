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

    /// 文の中の，一覧に当たる箇所(左から順に，重ならない)
    public static func matches(in text: String) -> [Match] {
        let marker: [Character] = ["^", "^"]
        let end: [Character] = ["$", "$"]
        let characters = marker + Array(text) + end
        let count = characters.count - end.count
        var found: [Match] = []
        var position = marker.count
        while position < count {
            var hit: (length: Int, replacement: String)?
            for length in lengths.reversed() where position + length <= count {
                let word = String(characters[position ..< position + length])
                let after = position + length
                for (left, right) in contextSizes {
                    guard position - left >= 0, after + right <= characters.count else { continue }
                    let key = Key(word: word, left: String(characters[position - left ..< position]), right: String(characters[after ..< after + right]))
                    if let replacement = rules[key] { hit = (length, replacement); break }
                }
                if hit != nil { break }
            }
            if let hit {
                found.append(Match(range: (position - marker.count) ..< (position - marker.count + hit.length), replacement: hit.replacement))
                position += hit.length
            } else {
                position += 1
            }
        }
        return found
    }

    /// 左右の文字数の組(長い文脈を先に見る)
    private static let contextSizes = [(2, 2), (2, 1), (1, 2), (1, 1)]

    private struct Key: Hashable {
        let word: String
        let left: String
        let right: String
    }

    private static let rules: [Key: String] = {
        var result: [Key: String] = [:]
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4 else { continue }
            result[Key(word: parts[2], left: parts[0], right: parts[1])] = parts[3]
        }
        return result
    }()

    private static let lengths: [Int] = Set(rules.keys.map(\.word.count)).sorted()

    /// 左の文字 TAB 右の文字 TAB 直す前の書き方 TAB 直したあとの書き方(文の先頭は ^^，終わりは $$)
    private static let table = """
    ^^\t、\t折\tおり
    と再\tし\t開\t会
    を\tり\tとお\t通
    業\tの\t社\t者
    """
}
