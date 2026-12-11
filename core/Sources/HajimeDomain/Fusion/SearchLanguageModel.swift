import Foundation

/// 可変長(1 字から DefaultSettings.searchTableOrder 字まで)の文字の並びの回数の表．
/// 変換の探索の中で，経路の表記に点を付けるのに使う(回数の比の対数．長い並びが無ければ短い並びに下げて点を引く)．
/// ファイルの形(リトルエンディアン): 印「HJVT2」+ 0 が 3 バイト，項目の数 UInt64，数えた文の全体の字数 UInt64，区画の数 UInt64，
/// 区画の先頭の項目の番号 UInt32 ×(区画の数 + 1)，項目(並びの UTF-8 の FNV-1a(64 ビット)UInt64 + 回数 UInt32)× 項目の数．
/// 項目はキーの昇順．区画 = (キー × 区画の数) の上位 64 ビット．引くときは区画の中だけを見る
public struct VariableNGramTable: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    private let data: Data
    private let count: Int
    private let bucketCount: UInt64
    private let totalCharacters: Double
    private static let magic = Array("HJVT2".utf8) + [0, 0, 0]
    private static let headerSize = 32
    private static let entrySize = 12
    private static let start = UInt8(ascii: "^")
    private static let end = "$"
    /// 1 回の計算で並べる文字のバイト数の目安(足りなければ伸びる)
    private static let reservedBytes = 64

    public init(data: Data) throws(FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        func number(_ offset: Int) -> UInt64 { data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) } }
        let count = number(8)
        let total = number(16)
        let buckets = number(24)
        let limit = UInt64(data.count)
        guard total > 0, buckets > 0, count <= UInt64(UInt32.max), count <= limit, buckets <= limit,
              data.count == Self.headerSize + (Int(buckets) + 1) * 4 + Int(count) * Self.entrySize else { throw .invalid }
        self.data = data
        self.count = Int(count)
        self.bucketCount = buckets
        self.totalCharacters = Double(total)
    }

    private func occurrences(of bytes: ArraySlice<UInt8>, in raw: UnsafeRawBufferPointer) -> Double {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let bucket = Int(key.multipliedFullWidth(by: bucketCount).high)
        let low = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + bucket * 4, as: UInt32.self)))
        let high = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + (bucket + 1) * 4, as: UInt32.self)))
        guard low <= high, high <= count else { return 0 }
        let entries = Self.headerSize + (Int(bucketCount) + 1) * 4
        for index in low..<high {
            let found = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: entries + index * Self.entrySize, as: UInt64.self))
            if found == key {
                return Double(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: entries + index * Self.entrySize + 8, as: UInt32.self)))
            }
            if found > key { break }
        }
        return 0
    }

    /// history のあとに word を足したときの，word の各文字の点の合計(自然対数)
    /// - Parameter history: 直前の文字．末尾の「次数 − 1」文字までを使う
    /// - Parameter startsSentence: history が文の始まりからの全部か．true なら文の始まりの印を前に置く
    /// - Parameter word: 足す語．nil なら文の終わり
    public func logProbability(of word: String?, after history: [Unicode.Scalar], startsSentence: Bool) -> Float {
        let order = DefaultSettings.searchTableOrder
        var bytes: [UInt8] = []
        var offsets: [Int] = []
        bytes.reserveCapacity(Self.reservedBytes)
        offsets.reserveCapacity(Self.reservedBytes)
        if startsSentence, history.count < order - 1 {
            offsets.append(0)
            bytes.append(Self.start)
        }
        for scalar in history.suffix(order - 1) {
            offsets.append(bytes.count)
            UTF8.encode(scalar) { bytes.append($0) }
        }
        let first = offsets.count
        for scalar in (word ?? Self.end).unicodeScalars {
            offsets.append(bytes.count)
            UTF8.encode(scalar) { bytes.append($0) }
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

/// 漢字のまとまりと，2 字以上のカタカナのまとまりの，同じ文の中での共起の回数の表．文全体の候補の再ランキングに使う．
/// 組の点 = log((組の回数 + 0.5) / (前のまとまりの回数 × 後ろのまとまりの回数 / 行数 + 0.5))．表に無い組とまとまりは 0 回として扱う．
/// ファイルの形(リトルエンディアン): 印「HJPT2」+ 0 が 3 バイト，数えた文の行数 UInt64，まとまりの数 UInt64，組の数 UInt64，
/// まとまりのキー(UTF-8 の FNV-1a．昇順)UInt64 × まとまりの数，回数 UInt32 × まとまりの数，
/// 組のキー(前後のまとまりのキーを混ぜた値．昇順)UInt64 × 組の数，回数 UInt32 × 組の数
public struct RunPairTable: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    private let data: Data
    private let lineCount: Double
    private let runCount: Int
    private let pairCount: Int
    private static let magic = Array("HJPT2".utf8) + [0, 0, 0]
    private static let headerSize = 32
    private static let entrySize = 12

    public init(data: Data) throws(FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        func number(_ offset: Int) -> UInt64 { data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) } }
        let lines = number(8)
        let runs = number(16)
        let pairs = number(24)
        let limit = UInt64(data.count / Self.entrySize)
        guard lines > 0, runs <= limit, pairs <= limit, data.count == Self.headerSize + Int(runs + pairs) * Self.entrySize else { throw .invalid }
        self.data = data
        self.lineCount = Double(lines)
        self.runCount = Int(runs)
        self.pairCount = Int(pairs)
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

    static func runKey(_ run: String) -> UInt64 {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in run.utf8 { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return key
    }

    /// 表を作る道具と同じ混ぜ方
    static func pairKey(_ first: UInt64, _ second: UInt64) -> UInt64 {
        func mix(_ value: UInt64) -> UInt64 {
            var x = value
            x ^= x >> 33
            x = x &* 0xff51_afd7_ed55_8ccd
            x ^= x >> 33
            x = x &* 0xc4ce_b9fe_1a85_ec53
            x ^= x >> 33
            return x
        }
        return mix(first ^ (mix(second) &+ 0x9e37_79b9_7f4a_7c15 &+ (first << 6) &+ (first >> 2)))
    }

    /// 昇順のキーが count 個，続けて回数が count 個並ぶ区画から，キーの回数を引く
    private func occurrences(of key: UInt64, from start: Int, count: Int, in raw: UnsafeRawBufferPointer) -> Double {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: start + middle * 8, as: UInt64.self)) < key { low = middle + 1 } else { high = middle }
        }
        guard low < count, UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: start + low * 8, as: UInt64.self)) == key else { return 0 }
        return Double(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: start + count * 8 + low * 4, as: UInt32.self)))
    }

    /// 文の中のまとまりの組(DefaultSettings.pairReach 個先まで)の点の合計
    public func score(of text: String) -> Float {
        let keys = Self.runs(in: text).map(Self.runKey)
        guard keys.count >= 2 else { return 0 }
        let smoothing = DefaultSettings.pairSmoothing
        let limit = DefaultSettings.pairScoreLimit
        var total = 0.0
        data.withUnsafeBytes { raw in
            let pairStart = Self.headerSize + runCount * Self.entrySize
            let counts = keys.map { occurrences(of: $0, from: Self.headerSize, count: runCount, in: raw) }
            for first in keys.indices {
                for second in (first + 1)..<min(keys.count, first + DefaultSettings.pairReach + 1) {
                    let together = occurrences(of: Self.pairKey(keys[first], keys[second]), from: pairStart, count: pairCount, in: raw)
                    let expected = counts[first] * counts[second] / lineCount
                    total += min(limit, max(-limit, log((together + smoothing) / (expected + smoothing))))
                }
            }
        }
        return Float(total)
    }
}

/// 探索の中で使う言語モデルの表の組(試作．既定では使わない)
public struct SearchLanguageModel: Sendable {
    public var table: VariableNGramTable
    /// 文全体の候補の再ランキングに使う共起の表．nil なら再ランキングしない
    public var pairs: RunPairTable?
    /// 文の終わりの点を，どの候補にも足すか．false なら句点などで終わる候補にだけ足す(DefaultSettings.languageModelSentenceEnds)
    public var alwaysCountsEnd: Bool

    public init(table: VariableNGramTable, pairs: RunPairTable? = nil, alwaysCountsEnd: Bool = false) {
        self.table = table
        self.pairs = pairs
        self.alwaysCountsEnd = alwaysCountsEnd
    }
}
