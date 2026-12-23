import Foundation
@testable import HajimeDomain

/// テスト用の，文字の並びのデータ(GroupedSequenceTable．HJCT2)の書き出し．
/// values には，長い並びを入れるなら，最初の字を除いた並びと，最後の字を除いた並びも入れる(引く側は短い並びから順に引き，どちらかが無ければ止める)
public enum GroupedSequenceTableWriter {
    /// valueBits が 8 より大きければ，値を付けない(nil の)1 字と 2 字の並びも置ける(続く並びだけがあるもの)
    public static func data(_ values: [String: Double?], fingerprintBits: Int = 32, valueBits: Int = 6, order: Int = 5, total: Double = 1000, vocabulary: Double = 100,
                            backoff: Double = -1, minimumCounts: [UInt8] = [0, 0, 0]) -> Data {
        let codes = Array(Set(values.values.compactMap(\.self))).sorted()
        precondition(codes.count <= 1 << valueBits)
        /// 値の番号．無ければ 0xFFFF
        func number(_ value: Double?) -> Int { value.map { codes.firstIndex(of: $0)! } ?? 0xFFFF }
        func valueBytes(_ number: Int) -> Data { valueBits > 8 ? bytes(UInt16(number)) : Data([UInt8(number)]) }
        let sequences = values.map { (scalars: Array($0.key.unicodeScalars), code: number($0.value)) }
        let characters = sequences.filter { $0.scalars.count == 1 }.map { $0.scalars[0] }.sorted { $0.value < $1.value }
        let ids = Dictionary(uniqueKeysWithValues: characters.enumerated().map { ($0.element, $0.offset) })
        func numbers(_ scalars: [Unicode.Scalar]) -> [Int] { scalars.map { ids[$0]! } }
        let pairs = sequences.filter { $0.scalars.count == 2 }.map { (key: numbers($0.scalars), code: $0.code) }.sorted { ($0.key[0], $0.key[1]) < ($1.key[0], $1.key[1]) }
        let pairNumbers = Dictionary(uniqueKeysWithValues: pairs.enumerated().map { ($0.element.key, $0.offset) })
        // 3 字と，4 字以上
        var groups = [[[(hash: UInt64, code: Int)]]](repeating: Array(repeating: [], count: pairs.count), count: 2)
        for sequence in sequences where sequence.scalars.count >= 3 {
            let key = Array(numbers(sequence.scalars).reversed())
            var hash = FingerprintTable.mix(UInt64(key[0]) << 16 + 1)
            for id in key.dropFirst(3) { hash = FingerprintTable.mix(hash ^ (UInt64(id) &+ 0x9e37_79b9_7f4a_7c15)) }
            groups[key.count == 3 ? 0 : 1][pairNumbers[[key[2], key[1]]]!].append((hash, sequence.code))
        }
        var characterIDs = [UInt16](repeating: 0, count: 0x30000)
        for (scalar, id) in ids { characterIDs[Int(scalar.value)] = UInt16(id + 1) }
        var singles = Data()
        for index in 0..<(1 << valueBits) { singles += bytes(Float(index < codes.count ? codes[index] : 0).bitPattern) }
        for scalar in characters { singles += valueBytes(number(values[String(Character(scalar))]!)) }
        var firstPairs = Data()
        for id in 0...characters.count { firstPairs += bytes(UInt32(pairs.count { $0.key[0] < id })) }
        let starts = groups.map { groups in groups.indices.map { index in groups[..<index].reduce(0) { $0 + $1.count } } }
        var pairBlocks = Data()
        for block in stride(from: 0, to: pairs.count, by: 16) {
            let members = block..<min(block + 16, pairs.count)
            for start in starts { pairBlocks += bytes(UInt32(start[block])) }
            for index in block..<(block + 16) { pairBlocks += bytes(UInt16(members.contains(index) ? pairs[index].key[1] : 0)) }
            for groups in groups {
                for index in block..<(block + 16) { pairBlocks.append(members.contains(index) ? UInt8(min(groups[index].count, 255)) : 0) }
            }
            for index in block..<(block + 16) { pairBlocks += valueBytes(members.contains(index) ? pairs[index].code : 0) }
        }
        let bigGroups = groups.map { groups in
            groups.enumerated().filter { $0.element.count >= 255 }.reduce(into: Data()) { $0 += bytes(UInt32($1.offset)) + bytes(UInt32($1.element.count)) }
        }
        let parts = groups.map { chunks($0, fingerprintBits: fingerprintBits, valueBits: valueBits) }
        var body = Data(), offsets: [UInt64] = []
        for section in [characterIDs.withUnsafeBytes { Data($0) }, singles, firstPairs, pairBlocks] + bigGroups + parts.map(\.marks) + parts.map(\.chunks) {
            offsets.append(UInt64(160 + body.count))
            body += section
        }
        var header = Data("HJCT2".utf8) + Data(minimumCounts)
        for value in [fingerprintBits, fingerprintBits, valueBits, order, characters.count, pairs.count] { header += bytes(UInt32(value)) }
        for groups in groups { header += bytes(UInt32(groups.reduce(0) { $0 + $1.count })) }
        for big in bigGroups { header += bytes(UInt32(big.count / 8)) }
        for value in [total, vocabulary, backoff] { header += bytes(value.bitPattern) }
        for offset in offsets { header += bytes(offset) }
        header += bytes(UInt64(160 + body.count))
        return header + body
    }

    private static func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    /// 項目を区画に分けて詰める
    private static func chunks(_ groups: [[(hash: UInt64, code: Int)]], fingerprintBits: Int, valueBits: Int) -> (marks: Data, chunks: Data) {
        var buckets: [[(hash: UInt64, code: Int)]] = []
        for group in groups {
            var own = [[(hash: UInt64, code: Int)]](repeating: [], count: group.count)
            for entry in group { own[Int(entry.hash.multipliedFullWidth(by: UInt64(group.count)).high)].append(entry) }
            buckets += own
        }
        var marks = Data(), chunks = Data()
        for first in stride(from: 0, to: buckets.count, by: 256) {
            marks += bytes(UInt32(chunks.count))
            let members = first..<min(first + 256, buckets.count)
            let count = members.reduce(0) { $0 + buckets[$1].count }
            var bits: [Bool] = [], entries: [Bool] = []
            for index in first..<(first + 256) {
                for entry in members.contains(index) ? buckets[index] : [] {
                    bits.append(true)
                    let packed = entry.hash & (1 << UInt64(fingerprintBits) - 1) | UInt64(entry.code) << UInt64(fingerprintBits)
                    for bit in 0..<(fingerprintBits + valueBits) { entries.append(packed >> UInt64(bit) & 1 == 1) }
                }
                bits.append(false)
            }
            chunks += bytes(UInt16(count))
            for part in [bits, entries] {
                for byte in stride(from: 0, to: part.count, by: 8) {
                    chunks.append((byte..<min(byte + 8, part.count)).reduce(UInt8(0)) { $0 | (part[$1] ? 1 << UInt8($1 - byte) : 0) })
                }
            }
        }
        marks += bytes(UInt32(chunks.count))
        return (marks, chunks + Data(count: 8))
    }
}
