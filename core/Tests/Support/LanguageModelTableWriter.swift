import Foundation
import HajimeDomain

/// テスト用に，同梱の形(HJLM1)の言語モデルの表を，文字の並びと条件付き確率の対数から作る
public enum LanguageModelTableWriter {
    public static func model(order: UInt32 = 3, _ entries: [String: Float], unknown: Float = -12, backoff: Float = -1) throws -> CharacterNGramModel {
        let pairs = entries.map { (key($0.key), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(order.littleEndian)
        append(UInt32(pairs.count).littleEndian)
        append(unknown.bitPattern.littleEndian)
        append(backoff.bitPattern.littleEndian)
        for pair in pairs { append(pair.0.littleEndian) }
        for pair in pairs { append(pair.1.bitPattern.littleEndian) }
        return try CharacterNGramModel(data: data)
    }

    /// 並びのキー．文字の数(1 バイト)に UTF-8 を続けたものの FNV-1a
    private static func key(_ sequence: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in [UInt8(sequence.unicodeScalars.count)] + Array(sequence.utf8) { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return hash
    }
}
