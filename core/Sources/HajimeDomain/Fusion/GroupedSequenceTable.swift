import Foundation

/// 文字の並びのデータ(HJCT2)．直前の 2 字が同じ並びを 1 か所に集めてある．
///
/// 探索は，同じ文字のあとに続く語を何通りも調べる．並びの場所をハッシュだけで決めると(FingerprintTable)，続けて引く並びがファイル全体に散り，
/// 使うページがほぼ全部メモリーに載る．集めておくと，続けて引くものが同じページに入る．
/// 短い並びから順に引き，無ければそこで止める．長い並びがデータにあれば，最初の字を除いた並びも，最後の字を除いた並びも必ずあるため．
/// 2 字までの並びは字の番号で確かめ，3 字以上は同じ 2 字のあとの並びの中で指紋を比べる(データに無い並びでも，同じ区画に同じ指紋があればその値が返る)．
/// 引いて外れるのはほとんどが 3 字なので，3 字の指紋を長くし，4 字以上は短くする．
/// 指紋が合った値は，回数の決まりに合うかを確かめる．並びの回数は「最後の字を除いた並びの回数 × 値」で，
/// 最初の字を除いた並びの回数を超えず，データに入れる下限も下回らない．合わなければ，別の並びの値を拾ったとみなす
///
/// 値の番号は，8 ビットまでなら 1 バイト，それより多ければ 2 バイトで持つ．2 バイトのとき 0xFFFF は「続く並びだけがあり，その並び自体は無い」
///
/// ファイルの形(リトルエンディアン): ヘッダー 160 バイト(印のあとの 3 バイトは，3 字，4 字，5 字以上の並びを入れた回数の下限．0 なら回数を確かめない)，字の番号(u16)，符号表(f32)と 1 字の値の番号(u8)，先頭の字ごとの 2 字の並びの始まり(u32)，
/// 2 字の並び(16 個ずつ: 3 字と 4 字以上のまとまりの始まり u32 × 2，次の字 u16，3 字と 4 字以上のまとまりの大きさ u8 × 2，値の番号 u8)，
/// 続いて 3 字と 4 字以上のそれぞれの，255 以上のまとまりの大きさ，区画 256 個ごとの始まり(u32)，かたまり(項目の数 u16，区画の境目のビット列，項目)
public struct GroupedSequenceTable: Sendable {
    public let total: Double
    public let vocabulary: Double
    public let backoff: Double
    public let order: Int
    private let data: Data
    private let valueBits: UInt64
    /// 1 字と 2 字の並びの値の番号のバイト数
    private let valueSize: Int
    private let pairBlockSize: Int
    private let characterCount: Int
    private let pairCount: Int
    private let characterIDs: Int
    private let codes: Int
    private let singles: Int
    private let firstPairs: Int
    private let pairs: Int
    private let triples: Entries
    private let longer: Entries
    /// 3 字，4 字，5 字以上の並びを入れた回数の下限の対数．回数を確かめないなら空
    private let minimumCounts: [Float]
    /// 値の番号ごとの，丸める前の値の範囲
    private let valueRanges: [LogRange]
    private static let magic = Array("HJCT2".utf8)
    private static let headerSize = 160
    private static let scalarLimit = 0x30000
    private static let pairsPerBlock = 16
    private static let bucketsPerChunk = 256
    /// まとまりの大きさがこれなら，本当の大きさは別に持つ
    private static let bigGroup = 255

    /// 値(対数)や，回数の対数が取りうる範囲
    private struct LogRange {
        var low: Float
        var high: Float

        static func + (left: LogRange, right: LogRange) -> LogRange {
            LogRange(low: left.low + right.low, high: left.high + right.high)
        }
    }

    /// 3 字，または 4 字以上の並びの置き場所
    private struct Entries {
        let fingerprintBits: UInt64
        /// 2 字の並びのかたまりの中での，まとまりの始まりと大きさの位置
        let startOffset: Int
        let sizeOffset: Int
        let bigGroups: Int
        let bigGroupCount: Int
        let marks: Int
        let marksEnd: Int
        let chunks: Int
    }

    public init(data: Data) throws(FingerprintTable.FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        func number32(_ offset: Int) -> Int { Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }) }
        func number64(_ offset: Int) -> UInt64 { data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) } }
        func double(_ offset: Int) -> Double { Double(bitPattern: number64(offset)) }
        let fingerprintBits = [number32(8), number32(12)], valueBits = number32(16), order = number32(20)
        let characterCount = number32(24), pairCount = number32(28)
        let entryCounts = [number32(32), number32(36)], bigGroupCounts = [number32(40), number32(44)]
        guard fingerprintBits.allSatisfy((1...32).contains), (1...16).contains(valueBits), (3...8).contains(order), characterCount <= Int(UInt16.max),
              number64(152) == UInt64(data.count) else { throw .invalid }
        let markSizes = entryCounts.map { (($0 + Self.bucketsPerChunk - 1) / Self.bucketsPerChunk + 1) * 4 }
        let valueSize = valueBits > 8 ? 2 : 1, pairBlockSize = 72 + Self.pairsPerBlock * valueSize
        // 節の大きさ．かたまりは，後ろに 8 バイトの余りがある
        let sizes = [Self.scalarLimit * 2, (1 << valueBits) * 4 + characterCount * valueSize, (characterCount + 1) * 4,
                     (pairCount + Self.pairsPerBlock - 1) / Self.pairsPerBlock * pairBlockSize]
            + bigGroupCounts.map { $0 * 8 } + markSizes + [8, 8]
        var starts: [Int] = []
        for (index, size) in sizes.enumerated() {
            let start = number64(72 + index * 8)
            guard start >= UInt64(Self.headerSize), start <= UInt64(data.count), UInt64(size) <= UInt64(data.count) - start else { throw .invalid }
            starts.append(Int(start))
        }
        self.data = data
        self.valueBits = UInt64(valueBits)
        self.valueSize = valueSize
        self.pairBlockSize = pairBlockSize
        self.order = order
        self.total = double(48)
        self.vocabulary = double(56)
        self.backoff = double(64)
        self.characterCount = characterCount
        self.pairCount = pairCount
        characterIDs = starts[0]
        codes = starts[1]
        singles = starts[1] + (1 << valueBits) * 4
        firstPairs = starts[2]
        pairs = starts[3]
        func entries(_ kind: Int) -> Entries {
            Entries(fingerprintBits: UInt64(fingerprintBits[kind]), startOffset: kind * 4, sizeOffset: 40 + kind * 16, bigGroups: starts[4 + kind],
                    bigGroupCount: bigGroupCounts[kind], marks: starts[6 + kind], marksEnd: starts[6 + kind] + markSizes[kind], chunks: starts[8 + kind])
        }
        triples = entries(0)
        longer = entries(1)
        let minimums = Array(data.dropFirst(Self.magic.count).prefix(3))
        minimumCounts = minimums.contains(0) ? [] : minimums.map { log(Float($0)) }
        valueRanges = minimumCounts.isEmpty ? [] : Self.ranges(of: (0..<(1 << valueBits)).map { Float(bitPattern: UInt32(number32(starts[1] + $0 * 4))) })
    }

    func withBytes<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T {
        data.withUnsafeBytes(body)
    }

    /// 並び(window)の最後の文字の点．どの並びも無ければ nil
    func term(ofLastIn window: UnsafeBufferPointer<Unicode.Scalar>, in raw: UnsafeRawBufferPointer) -> Double? {
        longest(in: window, raw).map { Double($0.value) + Double(order - $0.length) * backoff }
    }

    /// 並び(window)の最後の文字で終わる，データにあるいちばん長い並びの値と字数．どの並びも無ければ nil
    func longest(in window: UnsafeBufferPointer<Unicode.Scalar>, _ raw: UnsafeRawBufferPointer) -> (value: Float, length: Int)? {
        guard let last = window.last, let lastID = characterID(last, in: raw), let single = number(singles, lastID, in: raw) else { return nil }
        guard window.count >= 2, let previousID = characterID(window[window.count - 2], in: raw), let pair = self.pair(previousID, lastID, in: raw),
              var number = number(pairs + pair / Self.pairsPerBlock * pairBlockSize + 72, pair % Self.pairsPerBlock, in: raw)
        else { return (value(single, in: raw), 1) }
        var length = 2
        guard window.count >= 3, let firstID = characterID(window[window.count - 3], in: raw), let context = self.pair(firstID, previousID, in: raw)
        else { return (value(number, in: raw), length) }
        var hash = Self.hash(lastID)
        var count: LogRange?
        while true {
            guard let found = entry(hash, after: context, in: length == 2 ? triples : longer, raw, where: { _ in true }) else { break }
            if minimumCounts.isEmpty {
                number = found
            } else {
                // 指紋が合ったときだけ，前の並びの回数を求めて確かめる
                guard let shorter = count ?? self.count(of: window, length: 2, in: raw),
                      let prefix = self.count(of: UnsafeBufferPointer(rebasing: window.dropLast()), length: length, in: raw),
                      let checked = entry(hash, after: context, in: length == 2 ? triples : longer, raw,
                                          where: { isPossible(prefix + valueRanges[$0], shorter: shorter, length: length + 1) }) else { break }
                number = checked
                count = prefix + valueRanges[checked]
            }
            length += 1
            guard length < min(order, window.count), let id = characterID(window[window.count - length - 1], in: raw) else { break }
            hash = Self.hash(id, adding: hash)
        }
        return (value(number, in: raw), length)
    }

    /// 並びの回数が，最初の字を除いた並びの回数を超えず，データに入れる下限を下回らないか
    private func isPossible(_ count: LogRange, shorter: LogRange, length: Int) -> Bool {
        count.low <= shorter.high && count.high >= minimumCounts[min(length, 5) - 3]
    }

    /// 並び(window)の最後の length 字が出る回数の対数．データに無ければ nil
    private func count(of window: UnsafeBufferPointer<Unicode.Scalar>, length: Int, in raw: UnsafeRawBufferPointer) -> LogRange? {
        guard window.count >= length, let last = window.last, let lastID = characterID(last, in: raw) else { return nil }
        if length == 1 {
            let total = Float(log(self.total))
            return number(singles, lastID, in: raw).map { valueRanges[$0] + LogRange(low: total, high: total) }
        }
        let before = UnsafeBufferPointer(rebasing: window.dropLast())
        guard let prefix = count(of: before, length: length - 1, in: raw), let previousID = characterID(window[window.count - 2], in: raw) else { return nil }
        if length == 2 {
            return pair(previousID, lastID, in: raw).flatMap { number(pairs + $0 / Self.pairsPerBlock * pairBlockSize + 72, $0 % Self.pairsPerBlock, in: raw) }
                .map { prefix + valueRanges[$0] }
        }
        guard let shorter = count(of: window, length: length - 1, in: raw), let firstID = characterID(window[window.count - 3], in: raw),
              let context = pair(firstID, previousID, in: raw) else { return nil }
        var hash = Self.hash(lastID)
        for index in 3..<max(length, 3) {
            guard let id = characterID(window[window.count - index - 1], in: raw) else { return nil }
            hash = Self.hash(id, adding: hash)
        }
        return entry(hash, after: context, in: length == 3 ? triples : longer, raw,
                     where: { isPossible(prefix + valueRanges[$0], shorter: shorter, length: length) }).map { prefix + valueRanges[$0] }
    }

    /// 値の番号ごとに，その番号に丸められる値の範囲(隣の番号の値との真ん中まで)．いちばん低い値には，それより低い値も全部入っている
    private static func ranges(of values: [Float]) -> [LogRange] {
        let margin: Float = 0.01
        let sorted = Set(values).sorted()
        return values.map { value in
            let index = sorted.firstIndex(of: value)!
            return LogRange(low: index == 0 ? -.infinity : (sorted[index - 1] + value) / 2 - margin,
                            high: index == sorted.count - 1 ? max(0, value) : (sorted[index + 1] + value) / 2 + margin)
        }
    }

    /// 1 字か 2 字の並びの，値の番号．その並び自体は無いなら nil
    private func number(_ start: Int, _ index: Int, in raw: UnsafeRawBufferPointer) -> Int? {
        guard valueSize == 2 else { return Int(raw[start + index]) }
        let number = Int(number16(start + index * 2, in: raw))
        return number < 1 << valueBits ? number : nil
    }

    private func value(_ number: Int, in raw: UnsafeRawBufferPointer) -> Float {
        Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: codes + number * 4, as: UInt32.self)))
    }

    /// よく出る順の，字の番号．データに無い字なら nil
    private func characterID(_ scalar: Unicode.Scalar, in raw: UnsafeRawBufferPointer) -> Int? {
        guard scalar.value < Self.scalarLimit else { return nil }
        let number = Int(number16(characterIDs + Int(scalar.value) * 2, in: raw))
        return number == 0 || number > characterCount ? nil : number - 1
    }

    /// 2 字の並びの番号．データに無ければ nil
    private func pair(_ first: Int, _ second: Int, in raw: UnsafeRawBufferPointer) -> Int? {
        var low = number32(firstPairs + first * 4, in: raw)
        var high = min(number32(firstPairs + first * 4 + 4, in: raw), pairCount)
        while low < high {
            let middle = (low + high) / 2
            let found = Int(number16(pairs + middle / Self.pairsPerBlock * pairBlockSize + 8 + middle % Self.pairsPerBlock * 2, in: raw))
            if found == second { return middle }
            if found < second { low = middle + 1 } else { high = middle }
        }
        return nil
    }

    private static func hash(_ last: Int) -> UInt64 {
        FingerprintTable.mix(UInt64(last) << 16 + 1)
    }

    private static func hash(_ id: Int, adding hash: UInt64) -> UInt64 {
        FingerprintTable.mix(hash ^ (UInt64(id) &+ 0x9e37_79b9_7f4a_7c15))
    }

    /// 2 字の並びのあとに続く並びの，始まりと数
    private func group(_ pair: Int, in entries: Entries, _ raw: UnsafeRawBufferPointer) -> (start: Int, count: Int) {
        let block = pairs + pair / Self.pairsPerBlock * pairBlockSize
        func size(_ index: Int) -> Int {
            let size = Int(raw[block + entries.sizeOffset + index])
            return size == Self.bigGroup ? bigGroupSize(pair / Self.pairsPerBlock * Self.pairsPerBlock + index, in: entries, raw) : size
        }
        var start = number32(block + entries.startOffset, in: raw)
        for index in 0..<(pair % Self.pairsPerBlock) { start += size(index) }
        return (start, size(pair % Self.pairsPerBlock))
    }

    private func bigGroupSize(_ pair: Int, in entries: Entries, _ raw: UnsafeRawBufferPointer) -> Int {
        var low = 0, high = entries.bigGroupCount
        while low < high {
            let middle = (low + high) / 2
            if number32(entries.bigGroups + middle * 8, in: raw) < pair { low = middle + 1 } else { high = middle }
        }
        return low < entries.bigGroupCount ? number32(entries.bigGroups + low * 8 + 4, in: raw) : 0
    }

    /// 2 字の並び(pair)のまとまりの中の，指紋が合って accepts も満たす並びの，値の番号．無ければ nil
    private func entry(_ hash: UInt64, after pair: Int, in entries: Entries, _ raw: UnsafeRawBufferPointer,
                       where accepts: (Int) -> Bool) -> Int? {
        let group = group(pair, in: entries, raw)
        guard group.count > 0 else { return nil }
        let fingerprintBits = entries.fingerprintBits, entryBits = fingerprintBits + valueBits
        let bucket = group.start + Int(hash.multipliedFullWidth(by: UInt64(group.count)).high)
        let mark = entries.marks + bucket / Self.bucketsPerChunk * 4
        guard mark + 4 <= entries.marksEnd else { return nil }
        let chunk = entries.chunks + number32(mark, in: raw)
        guard chunk + 2 <= raw.count else { return nil }
        let itemCount = Int(number16(chunk, in: raw))
        let bits = chunk + 2
        let items = bits + (itemCount + Self.bucketsPerChunk + 7) / 8
        guard items + (itemCount * Int(entryBits) + 7) / 8 + 8 <= raw.count else { return nil }
        // 前にある区画の終わり(0)を，区画の数だけとばす
        var remaining = bucket % Self.bucketsPerChunk
        var word = 0
        var zeros = ~number64(bits, in: raw)
        while zeros.nonzeroBitCount <= remaining {
            remaining -= zeros.nonzeroBitCount
            word += 1
            guard word * 64 < itemCount + Self.bucketsPerChunk else { return nil }
            zeros = ~number64(bits + word * 8, in: raw)
        }
        for _ in 0..<remaining { zeros &= zeros &- 1 }
        // zeros の最下位の 0 が，この区画の終わり．前の区画の終わりの次から，そこまでが，この区画の項目
        let end = word * 64 + zeros.trailingZeroBitCount - bucket % Self.bucketsPerChunk
        guard end <= itemCount else { return nil }
        var item = end
        let fingerprint = hash & (1 << fingerprintBits - 1)
        var position = word * 64 + zeros.trailingZeroBitCount - 1
        while position >= 0, number64(bits + position / 64 * 8, in: raw) >> UInt64(position % 64) & 1 == 1 {
            item -= 1
            position -= 1
        }
        while item < end {
            let bit = UInt64(item) * entryBits
            let entry = number64(items + Int(bit >> 3), in: raw) >> (bit & 7)
            if entry & (1 << fingerprintBits - 1) == fingerprint {
                let number = Int(entry >> fingerprintBits & (1 << valueBits - 1))
                if accepts(number) { return number }
            }
            item += 1
        }
        return nil
    }

    private func number16(_ offset: Int, in raw: UnsafeRawBufferPointer) -> UInt16 {
        UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    private func number32(_ offset: Int, in raw: UnsafeRawBufferPointer) -> Int {
        Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }

    private func number64(_ offset: Int, in raw: UnsafeRawBufferPointer) -> UInt64 {
        UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }
}

/// 文字の並びのデータ．集めた形(HJCT2)と，ハッシュで散らした形(HJFT1)の両方を読む
public enum SequenceTable: Sendable {
    case grouped(GroupedSequenceTable)
    case hashed(FingerprintTable)

    public init(data: Data) throws(FingerprintTable.FormatError) {
        if let grouped = try? GroupedSequenceTable(data: data) { self = .grouped(grouped) } else { self = .hashed(try FingerprintTable(data: data)) }
    }

    public var order: Int {
        switch self {
        case .grouped(let table): table.order
        case .hashed(let table): table.order
        }
    }

    /// データに無い字の点
    var unknown: Double {
        let (total, vocabulary, backoff) = switch self {
        case .grouped(let table): (table.total, table.vocabulary, table.backoff)
        case .hashed(let table): (table.total, table.vocabulary, table.backoff)
        }
        return log(1 / (total + vocabulary)) + Double(order) * backoff
    }

    func withBytes<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T {
        switch self {
        case .grouped(let table): table.withBytes(body)
        case .hashed(let table): table.withBytes(body)
        }
    }

    /// 並び(window)の最後の文字の点．どの並びも無ければ nil
    func term(ofLastIn window: UnsafeBufferPointer<Unicode.Scalar>, in raw: UnsafeRawBufferPointer) -> Double? {
        switch self {
        case .grouped(let table): return table.term(ofLastIn: window, in: raw)
        case .hashed(let table):
            // 長い並びから順にデータを引き，無ければ 1 字ずつ短くして点を引く
            for length in stride(from: window.count, through: 1, by: -1) {
                var key = FingerprintTable.emptyKey
                for scalar in window[(window.count - length)...] {
                    UTF8.encode(scalar) { key = FingerprintTable.key(key, adding: $0) }
                }
                if let value = table.value(for: key, in: raw) { return value + Double(table.order - length) * table.backoff }
            }
            return nil
        }
    }
}
