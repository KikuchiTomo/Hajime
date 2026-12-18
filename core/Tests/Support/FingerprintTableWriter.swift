import Foundation

/// テスト用に，指紋つきの回数のデータ(HJFT1)のファイルの中身を作る．値は 基点 + 刻み × 番号 で持つ(符号表なし)
public enum FingerprintTableWriter {
    public static func key(_ text: String) -> UInt64 {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return key
    }

    public static func pairKey(_ first: String, _ second: String) -> UInt64 {
        let a = key(first)
        return mix(a ^ (mix(key(second)) &+ 0x9e37_79b9_7f4a_7c15 &+ (a << 6) &+ (a >> 2)))
    }

    private static func mix(_ value: UInt64) -> UInt64 {
        var x = value
        x ^= x >> 33
        x = x &* 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x = x &* 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return x
    }

    /// - Parameter values: キーと値．値は base + step × (0...255 の番号) に丸める
    public static func data(kind: UInt32, values: [UInt64: Double], base: Double = -12, step: Double = 12.0 / 255, total: Double = 1000,
                            vocabulary: Double = 8000, backoff: Double = -1, order: UInt32 = 5, fingerprintBits: UInt32 = 16,
                            interval: UInt32 = 4) -> Data {
        let valueBits: UInt32 = 8
        let bucketCount = UInt64(max(values.count, 1))
        var buckets = Array(repeating: [(fingerprint: UInt64, number: UInt64)](), count: Int(bucketCount))
        for (key, value) in values {
            let mixed = mix(key)
            let number = UInt64(max(0, min(255, ((value - base) / step).rounded())))
            buckets[Int(mixed.multipliedFullWidth(by: bucketCount).high)].append((mixed & ((1 << UInt64(fingerprintBits)) - 1), number))
        }
        var marks: [UInt32] = []
        var bits: [UInt64] = [0]
        var position = 0
        var entries: [UInt8] = []
        var item = 0
        let width = Int(fingerprintBits + valueBits)
        func setBit(_ index: Int) {
            while bits.count <= index / 64 { bits.append(0) }
            bits[index / 64] |= 1 << UInt64(index % 64)
        }
        for (bucket, items) in buckets.enumerated() {
            if bucket % Int(interval) == 0 { marks.append(UInt32(position)) }
            for entry in items {
                setBit(position)
                position += 1
                let packed = entry.fingerprint | (entry.number << UInt64(fingerprintBits))
                for bit in 0..<width where (packed >> UInt64(bit)) & 1 == 1 {
                    let index = item * width + bit
                    while entries.count <= index / 8 { entries.append(0) }
                    entries[index / 8] |= 1 << UInt8(index % 8)
                }
                item += 1
            }
            position += 1
        }
        while marks.count < Int(bucketCount) / Int(interval) + 2 { marks.append(UInt32(position)) }
        bits = Array(bits.prefix((position + 63) / 64)) + Array(repeating: 0, count: max(0, (position + 63) / 64 - bits.count)) + [0, 0]
        while entries.count < (item * width + 7) / 8 { entries.append(0) }
        entries += Array(repeating: 0, count: 8)
        func padded(_ count: Int) -> Int { (count + 7) / 8 * 8 }
        let marksStart = 128
        let bitsStart = marksStart + padded(marks.count * 4)
        let entriesStart = bitsStart + bits.count * 8
        let size = entriesStart + padded(entries.count)
        var data = Data("HJFT1".utf8 + [0, 0, 0])
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(kind)
        append(fingerprintBits)
        append(valueBits)
        append(interval)
        append(UInt64(values.count))
        append(bucketCount)
        for value in [step, base, total, vocabulary, backoff] { append(value.bitPattern) }
        append(order)
        append(UInt32(0))
        append(UInt64(marksStart))
        append(UInt64(bitsStart))
        append(UInt64(entriesStart))
        append(UInt64(size))
        append(UInt64(0))
        for mark in marks { append(mark) }
        data.append(contentsOf: Array(repeating: 0, count: bitsStart - data.count))
        for word in bits { append(word) }
        data.append(contentsOf: entries)
        data.append(contentsOf: Array(repeating: 0, count: size - data.count))
        return data
    }
}
