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
    /// ファイルの中身．配列に写さず，マップしたまま引く(73MB の表を起動のたびに読み直さない．メモリも OS のページキャッシュと共有する)
    private let data: Data
    private let count: Int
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
        self.data = data
        self.count = count
        var sorted = true
        data.withUnsafeBytes { bytes in
            var previous: UInt64 = 0
            for index in 0..<count {
                let key = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + index * 8, as: UInt64.self))
                if index > 0, key <= previous { sorted = false; break }
                previous = key
            }
        }
        guard sorted else { throw FormatError.invalid }
    }

    /// 文のもっともらしさ(自然対数)．長い並びが表に無ければ，短い並びに下げて点を引く
    /// - Parameter leftContext: 文の前にある文字．並びの履歴にだけ使い，点は数えない(末尾の「次数 − 1」文字まで)．空なら文の始まりとして扱う
    /// - Parameter countsEnd: 文の終わりの点を足すか．打っている途中の文は続きがあるので，足さない
    public func logProbability(of text: String, after leftContext: String = "", countsEnd: Bool = true) -> Float {
        var scalars = Array(repeating: Self.start, count: order - 1)
        scalars.append(contentsOf: leftContext.unicodeScalars.suffix(order - 1))
        let first = scalars.count
        scalars.append(contentsOf: text.unicodeScalars)
        if countsEnd { scalars.append(Self.end) }
        var total: Float = 0
        data.withUnsafeBytes { bytes in
            for position in first..<scalars.count {
                var penalty: Float = 0
                var found = false
                for length in stride(from: order, through: 1, by: -1) {
                    if let value = value(for: Self.hash(scalars[(position - length + 1)...position]), in: bytes) {
                        total += value + penalty
                        found = true
                        break
                    }
                    penalty += backoff
                }
                if !found { total += unknown + penalty }
            }
        }
        return total
    }

    /// 昇順のキーを二分探索で引く
    private func value(for key: UInt64, in bytes: UnsafeRawBufferPointer) -> Float? {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            let candidate = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + middle * 8, as: UInt64.self))
            if candidate < key { low = middle + 1 } else { high = middle }
        }
        guard low < count,
              UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + low * 8, as: UInt64.self)) == key else { return nil }
        return Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + count * 8 + low * 4, as: UInt32.self)))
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
