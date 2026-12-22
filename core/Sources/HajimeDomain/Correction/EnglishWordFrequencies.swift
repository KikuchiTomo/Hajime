import Foundation

/// 日本語の文の中に英単語が出る回数のデータ(data/english/word-counts.txt)．
/// ローマ字として読めてしまう英単語(「gitwotukau」の git)を英単語とみなすかを，日本語として読んだ文と同じ物差しで比べるのに使う(R-02)．
///
/// データは 1 行に「語，タブ，回数」で，語はすべて小文字，バイトの順に並んでいる(tools/english/count_words.py が作る)．
/// 「=noun」の行は，物差しにする名詞(DefaultSettings.englishWordPlaceholder)が同じ文の中に出た回数．
/// 「=unseen5」の行は，5 文字の語のうち 1 回も出なかったものの回数の見積もり．「#」で始まる行は注記
public struct EnglishWordFrequencies: Sendable {
    private let bytes: [UInt8]
    /// 語の行の始まりの位置
    private let starts: [Int]
    private let nounCount: Double
    /// 1 回も出なかった語の回数の見積もり(語の長さごと)
    private let unseen: [Int: Double]

    private static let newline = UInt8(ascii: "\n")
    private static let tab = UInt8(ascii: "\t")
    private static let comment = UInt8(ascii: "#")
    private static let parameter = UInt8(ascii: "=")

    /// 物差しにする名詞の回数か，出なかった語の見積もりが無ければ nil
    public init?(bytes: [UInt8]) {
        var starts: [Int] = []
        var noun: Double?
        var unseen: [Int: Double] = [:]
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
            if end > start, bytes[start] == Self.parameter {
                let columns = String(decoding: bytes[(start + 1)..<end], as: UTF8.self).split(separator: "\t")
                if columns.count == 2, let value = Double(columns[1]) {
                    if columns[0] == "noun" { noun = value }
                    if columns[0].hasPrefix("unseen"), let length = Int(columns[0].dropFirst("unseen".count)) { unseen[length] = value }
                }
            } else if end > start, bytes[start] != Self.comment {
                starts.append(start)
            }
            start = end + 1
        }
        guard let noun, noun > 0, !starts.isEmpty, !unseen.isEmpty, unseen.values.allSatisfy({ $0 > 0 }) else { return nil }
        self.bytes = bytes
        self.starts = starts
        self.nounCount = noun
        self.unseen = unseen
    }

    /// 日本語の文の中で，物差しにする名詞の代わりに word が出る割合の対数．大文字と小文字は区別しない．
    /// 1 回も出なかった語にも，長さごとの見積もりから低い値を返す
    public func logRatio(of word: String) -> Double {
        let typed = word.lowercased()
        return log((count(of: Array(typed.utf8)) ?? unseenCount(length: typed.count)) / nounCount)
    }

    private func unseenCount(length: Int) -> Double {
        if let value = unseen[length] { return value }
        // 見積もりの無い長さは，いちばん近い長さの値にする
        let nearest = unseen.keys.min { (abs($0 - length), $0) < (abs($1 - length), $1) }
        return nearest.flatMap { unseen[$0] } ?? 1
    }

    private func count(of word: [UInt8]) -> Double? {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            var position = starts[middle]
            var index = 0
            while index < word.count, position < bytes.count, bytes[position] == word[index] {
                position += 1
                index += 1
            }
            let byte = position < bytes.count ? bytes[position] : Self.newline
            if index == word.count, byte == Self.tab { return value(at: position + 1) }
            // 行の語が先に終われば，行の語が前．タブはどの英字よりも小さい
            if index < word.count, byte < word[index] { low = middle + 1 } else { high = middle }
        }
        return nil
    }

    private func value(at start: Int) -> Double? {
        let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
        return Double(String(decoding: bytes[start..<end], as: UTF8.self)).flatMap { $0 > 0 ? $0 : nil }
    }
}
