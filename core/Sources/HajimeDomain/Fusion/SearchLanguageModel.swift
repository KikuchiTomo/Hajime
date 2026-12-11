import Foundation

/// 可変長(1 字から DefaultSettings.searchTableOrder 字まで)の文字の並びの回数の表．
/// 変換の探索の中で，経路の表記に点を付けるのに使う(回数の比の対数．長い並びが無ければ短い並びに下げて点を引く)．
/// ファイルの形(リトルエンディアン): 印「HJVT1」+ 0 が 3 バイト，項目の数 UInt64，数えた文の全体の字数 UInt64，
/// 並びの UTF-8 の FNV-1a(64 ビット．昇順)UInt64 × 項目の数，回数 UInt32 × 項目の数
public struct VariableNGramTable: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    private let data: Data
    private let count: Int
    private let totalCharacters: Double
    private static let magic = Array("HJVT1".utf8) + [0, 0, 0]
    private static let headerSize = 24
    private static let start = UInt8(ascii: "^")
    private static let end = "$"

    public init(data: Data) throws(FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        let count = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
        let total = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 16, as: UInt64.self)) }
        guard count <= UInt64(data.count / 12), data.count == Self.headerSize + Int(count) * 12, total > 0 else { throw .invalid }
        self.data = data
        self.count = Int(count)
        self.totalCharacters = Double(total)
    }

    private func occurrences(of bytes: ArraySlice<UInt8>, in raw: UnsafeRawBufferPointer) -> Double {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + middle * 8, as: UInt64.self)) < key { low = middle + 1 } else { high = middle }
        }
        guard low < count, UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + low * 8, as: UInt64.self)) == key else { return 0 }
        return Double(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + count * 8 + low * 4, as: UInt32.self)))
    }

    /// history のあとに word を足したときの，word の各文字の点の合計(自然対数)
    /// - Parameter history: 直前の文字．末尾の「次数 − 1」文字までを使う
    /// - Parameter startsSentence: history が文の始まりからの全部か．true なら文の始まりの印を前に置く
    /// - Parameter word: 足す語．nil なら文の終わり
    public func logProbability(of word: String?, after history: [Unicode.Scalar], startsSentence: Bool) -> Float {
        let order = DefaultSettings.searchTableOrder
        var bytes: [UInt8] = []
        var offsets: [Int] = []
        if startsSentence, history.count < order - 1 {
            offsets.append(0)
            bytes.append(Self.start)
        }
        for scalar in history.suffix(order - 1) {
            offsets.append(bytes.count)
            bytes.append(contentsOf: String(scalar).utf8)
        }
        let first = offsets.count
        for scalar in (word ?? Self.end).unicodeScalars {
            offsets.append(bytes.count)
            bytes.append(contentsOf: String(scalar).utf8)
        }
        offsets.append(bytes.count)
        let backoff = log(DefaultSettings.searchTableBackoff)
        var total = 0.0
        data.withUnsafeBytes { raw in
            for position in first..<(offsets.count - 1) {
                var found = false
                for length in stride(from: min(order, position + 1), through: 1, by: -1) {
                    let start = position - length + 1
                    let occurrence = occurrences(of: bytes[offsets[start]..<offsets[position + 1]], in: raw)
                    let minimum = length >= DefaultSettings.searchTableLongLength ? DefaultSettings.searchTableLongMinimumCount : 1
                    guard occurrence >= Double(minimum) else { continue }
                    let context = length == 1 ? totalCharacters : occurrences(of: bytes[offsets[start]..<offsets[position]], in: raw)
                    guard context > 0 else { continue }
                    total += log(occurrence / context) + Double(order - length) * backoff
                    found = true
                    break
                }
                if !found { total += log(1 / (totalCharacters + DefaultSettings.searchTableVocabulary)) + Double(order) * backoff }
            }
        }
        return Float(total)
    }
}

/// 漢字のまとまりと，2 字以上のカタカナのまとまりの，組の共起の点の表．文全体の候補の再ランキングに使う．
/// ファイルの形(リトルエンディアン): 印「HJPT1」+ 0 が 3 バイト，項目の数 UInt64，
/// 「前のまとまり + タブ + 後ろのまとまり」の UTF-8 の FNV-1a(64 ビット．昇順)UInt64 × 項目の数，点 Float32 × 項目の数
public struct RunPairTable: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    private let data: Data
    private let count: Int
    private static let magic = Array("HJPT1".utf8) + [0, 0, 0]
    private static let headerSize = 16

    public init(data: Data) throws(FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        let count = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
        guard count <= UInt64(data.count / 12), data.count == Self.headerSize + Int(count) * 12 else { throw .invalid }
        self.data = data
        self.count = Int(count)
    }

    private enum Kind {
        case kanji, katakana, other
    }

    private static func kind(of scalar: Unicode.Scalar) -> Kind {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3005, 0x3006: .kanji
        case 0x30A1...0x30FA, 0x30FC: .katakana
        default: .other
        }
    }

    /// 文の中の，漢字のまとまりと 2 字以上のカタカナのまとまり
    static func runs(in text: String) -> [String] {
        var result: [String] = []
        var current = String.UnicodeScalarView()
        var currentKind = Kind.other
        func close() {
            if currentKind == .kanji || (currentKind == .katakana && current.count >= 2) { result.append(String(current)) }
            current = String.UnicodeScalarView()
        }
        for scalar in text.unicodeScalars {
            let kind = kind(of: scalar)
            if kind != currentKind {
                close()
                currentKind = kind
            }
            if kind != .other { current.append(scalar) }
        }
        close()
        return result
    }

    /// 文の中のまとまりの組(DefaultSettings.pairReach 個先まで)の点の合計．表に無い組は 0
    public func score(of text: String) -> Float {
        let runs = Self.runs(in: text)
        guard runs.count >= 2 else { return 0 }
        var total: Float = 0
        data.withUnsafeBytes { raw in
            for first in runs.indices {
                for second in (first + 1)..<min(runs.count, first + DefaultSettings.pairReach + 1) {
                    var key: UInt64 = 0xcbf2_9ce4_8422_2325
                    for byte in runs[first].utf8 { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
                    key = (key ^ UInt64(UInt8(ascii: "\t"))) &* 0x0000_0100_0000_01b3
                    for byte in runs[second].utf8 { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
                    var low = 0
                    var high = count
                    while low < high {
                        let middle = (low + high) / 2
                        if UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + middle * 8, as: UInt64.self)) < key { low = middle + 1 } else { high = middle }
                    }
                    if low < count, UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + low * 8, as: UInt64.self)) == key {
                        total += Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + count * 8 + low * 4, as: UInt32.self)))
                    }
                }
            }
        }
        return total
    }
}

/// 探索の中で使う言語モデルの表の組(試作．既定では使わない)
public struct SearchLanguageModel: Sendable {
    public var table: VariableNGramTable
    /// 文全体の候補の再ランキングに使う共起の表．nil なら再ランキングしない
    public var pairs: RunPairTable?
    /// 文の終わりの点を，どの候補にも足すか．false なら句点などで終わる候補にだけ足す(DefaultSettings.languageModelSentenceEnds)
    public var alwaysCountsEnd: Bool

    public init(table: VariableNGramTable, pairs: RunPairTable? = nil, alwaysCountsEnd: Bool = true) {
        self.table = table
        self.pairs = pairs
        self.alwaysCountsEnd = alwaysCountsEnd
    }
}
