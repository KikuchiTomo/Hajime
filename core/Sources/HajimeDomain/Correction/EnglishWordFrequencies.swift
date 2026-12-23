import Foundation

/// 日本語の文の中に英単語が出る回数のデータ(data/english/word-counts.txt)．
/// ローマ字として読めてしまう英単語(「gitwotukau」の git)を英単語とみなすかを，日本語として読んだ文と同じ物差しで比べるのに使う(R-02)．
///
/// データは 1 行に「語，タブ，回数」で，語はすべて小文字，バイトの順に並んでいる(tools/english/count_words.py が作る)．
/// 同じ綴りの日本語の語(kawasaki と 川崎)の書き方のほうが多い語には，3 列目にその回数が付いている(tools/english/japanese_spellings.py)．
/// 「=noun」の行は，物差しにする名詞(DefaultSettings.englishWordPlaceholder)が同じ文の中に出た回数．「=action」の行は，動作の名詞(englishActionPlaceholder)の回数．
/// 「=impossible」の行は，ローマ字として読んだ読みが日本語の書き方としてありえない語(file → ふぃぇ)を，空白で区切って並べたもの(tools/english/impossible_readings.py)．
/// 「=unseen5」の行は，5 文字の語のうち 1 回も出なかったものの回数の見積もり．「#」で始まる行は注記
public struct EnglishWordFrequencies: Sendable {
    private let bytes: [UInt8]
    /// 語の行の始まりの位置
    private let starts: [Int]
    private let nounCount: Double
    /// 名詞の回数を動作の名詞の回数で割った値の対数．動作の名詞の回数が無ければ 0(名詞と同じ回数とみなす)
    public let actionNounLogRatio: Double
    /// 1 回も出なかった語の回数の見積もり(語の長さごと)
    private let unseen: [Int: Double]
    private let impossibleReadings: Set<String>

    private static let newline = UInt8(ascii: "\n")
    private static let tab = UInt8(ascii: "\t")
    private static let comment = UInt8(ascii: "#")
    private static let parameter = UInt8(ascii: "=")

    /// 物差しにする名詞の回数か，出なかった語の見積もりが無ければ nil
    public init?(bytes: [UInt8]) {
        var starts: [Int] = []
        var noun: Double?
        var action: Double?
        var unseen: [Int: Double] = [:]
        var impossible: Set<String> = []
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
            if end > start, bytes[start] == Self.parameter {
                let columns = String(decoding: bytes[(start + 1)..<end], as: UTF8.self).split(separator: "\t")
                if columns.count == 2, columns[0] == "impossible" {
                    impossible.formUnion(columns[1].split(separator: " ").map(String.init))
                } else if columns.count == 2, let value = Double(columns[1]) {
                    if columns[0] == "noun" { noun = value }
                    if columns[0] == "action", value > 0 { action = value }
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
        self.actionNounLogRatio = action.map { log(noun / $0) } ?? 0
        self.unseen = unseen
        self.impossibleReadings = impossible
    }

    /// word をローマ字として読んだ読みに，辞書のよく使う語の読みに 1 度も出てこないかなの並びがあるか(file → ふぃぇ)
    public func hasImpossibleReading(_ word: String) -> Bool { impossibleReadings.contains(word.lowercased()) }

    /// 日本語の文の中で，物差しにする名詞の代わりに word が出る割合の対数．大文字と小文字は区別しない．
    /// 1 回も出なかった語にも，長さごとの見積もりから低い値を返す
    public func logRatio(of word: String) -> Double {
        let typed = word.lowercased()
        let count = columns(of: Array(typed.utf8))?.english ?? 0
        return log((count > 0 ? count : unseenCount(length: typed.count)) / nounCount)
    }

    /// word をローマ字として読むと，日本語の文で英字の word より多く使われる漢字かひらがなの語(川崎・侍)になるか
    public func isOftenerJapanese(_ word: String) -> Bool {
        columns(of: Array(word.lowercased().utf8)).map { ($0.japanese ?? 0) > $0.english } ?? false
    }

    private func unseenCount(length: Int) -> Double {
        if let value = unseen[length] { return value }
        // 見積もりの無い長さは，いちばん近い長さの値にする
        let nearest = unseen.keys.min { (abs($0 - length), $0) < (abs($1 - length), $1) }
        return nearest.flatMap { unseen[$0] } ?? 1
    }

    /// 語の行の，英字の回数と，日本語の書き方の回数
    private func columns(of word: [UInt8]) -> (english: Double, japanese: Double?)? {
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
            if index == word.count, byte == Self.tab { return values(at: position + 1) }
            // 行の語が先に終われば，行の語が前．タブはどの英字よりも小さい
            if index < word.count, byte < word[index] { low = middle + 1 } else { high = middle }
        }
        return nil
    }

    private func values(at start: Int) -> (english: Double, japanese: Double?)? {
        let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
        let columns = String(decoding: bytes[start..<end], as: UTF8.self).split(separator: "\t").map { Double($0) }
        guard let first = columns.first, let english = first else { return nil }
        return (english, columns.count > 1 ? columns[1] : nil)
    }
}
