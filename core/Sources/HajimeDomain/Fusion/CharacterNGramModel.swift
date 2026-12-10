import Foundation

/// 文字 n-gram の言語モデル．文のもっともらしさ(対数)を，文字のつながりの統計から求める．
///
/// 辞書の語のコストと品詞のつながりだけでは選べない同音の語(「学校に遅れる」と「学校に送れる」)を，
/// 前後の文字とのつながりで選ぶために使う．語の区切りに頼らないので，どの候補の文字列にも同じ基準で点が付く．
///
/// ファイルの形(リトルエンディアン): 印 8 バイト「HJLM1」，次数 UInt32，項目の数 UInt32，知らない文字の点 Float32，
/// 短い並びに下がるときの点 Float32，並びのハッシュ(FNV-1a 64 ビット．昇順)UInt64 × 項目の数，条件付き確率の対数 Float32 × 項目の数
public struct CharacterNGramModel: Sendable {
    public enum FormatError: Error { case invalid }

    public let order: Int
    private let keys: [UInt64]
    private let values: [Float]
    private let unknown: Float
    private let backoff: Float

    private static let magic: [UInt8] = Array("HJLM1".utf8) + [0, 0, 0]
    private static let headerSize = 24
    private static let start: Unicode.Scalar = "^"
    private static let end: Unicode.Scalar = "$"

    public init(data: Data) throws {
        guard data.count >= Self.headerSize, Array(data.prefix(8)) == Self.magic else { throw FormatError.invalid }
        func read<T>(_ offset: Int, as type: T.Type) -> T { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) } }
        let order = Int(UInt32(littleEndian: read(8, as: UInt32.self)))
        let count = Int(UInt32(littleEndian: read(12, as: UInt32.self)))
        guard (1...8).contains(order), data.count == Self.headerSize + count * 12 else { throw FormatError.invalid }
        self.order = order
        unknown = Float(bitPattern: UInt32(littleEndian: read(16, as: UInt32.self)))
        backoff = Float(bitPattern: UInt32(littleEndian: read(20, as: UInt32.self)))
        keys = (0..<count).map { UInt64(littleEndian: read(Self.headerSize + $0 * 8, as: UInt64.self)) }
        let valueStart = Self.headerSize + count * 8
        values = (0..<count).map { Float(bitPattern: UInt32(littleEndian: read(valueStart + $0 * 4, as: UInt32.self))) }
        guard zip(keys, keys.dropFirst()).allSatisfy({ $0 < $1 }) else { throw FormatError.invalid }
    }

    /// 文のもっともらしさ(自然対数)．長い並びが表に無ければ，短い並びに下げて点を引く
    public func logProbability(of text: String) -> Float {
        var scalars = Array(repeating: Self.start, count: order - 1)
        scalars.append(contentsOf: text.unicodeScalars)
        scalars.append(Self.end)
        var total: Float = 0
        for position in (order - 1)..<scalars.count {
            var penalty: Float = 0
            var found = false
            for length in stride(from: order, through: 1, by: -1) {
                if let value = value(for: Self.hash(scalars[(position - length + 1)...position])) {
                    total += value + penalty
                    found = true
                    break
                }
                penalty += backoff
            }
            if !found { total += unknown + penalty }
        }
        return total
    }

    private func value(for key: UInt64) -> Float? {
        var low = 0, high = keys.count
        while low < high {
            let middle = (low + high) / 2
            if keys[middle] < key { low = middle + 1 } else { high = middle }
        }
        return low < keys.count && keys[low] == key ? values[low] : nil
    }

    /// 並びの長さと UTF-8 のバイト列の FNV-1a(64 ビット)．表を作る道具(tools/language-model)と同じ計算にする
    static func hash(_ scalars: ArraySlice<Unicode.Scalar>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        mix(UInt8(scalars.count))
        for scalar in scalars { for byte in String(scalar).utf8 { mix(byte) } }
        return hash
    }
}
