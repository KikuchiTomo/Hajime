import Foundation

/// 指紋つきの回数の表(HJFT1)．キーの文字列は持たず，キーのハッシュから決めた区画の中で，同じ指紋の項目を探す．
/// 文字の並び，まとまりの組，まとまりの表を同じ形で読む．
/// ファイルの形(リトルエンディアン): ヘッダー 128 バイト(印「HJFT1」+ 0 が 3 バイト，種類，指紋のビット数，値のビット数，目印の間隔，
/// 項目の数，区画の数，値の刻み，値の基点，p0，p1，p2，並びの最大の字数，符号表の値の数，目印・ビット列・項目の列の始まり，ファイルの大きさ，符号表の始まり)．
/// 区画の境目は 1 本のビット列(区画ごとに，項目の数だけ 1，最後に 0)．目印は，間隔ごとの区画の最初のビットの位置
public struct FingerprintTable: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    public enum Kind: UInt32, Sendable {
        case sequences = 1, pairs = 2, runs = 3, readingContext = 4
    }

    public let kind: Kind
    /// 並び: 数えた文の全体の字数．組とまとまり: 全体の行数
    public let total: Double
    /// 並び: 表に無い文字の分母に足す数
    public let vocabulary: Double
    /// 並び: 1 字短い並びに下りるたびに足す値
    public let backoff: Double
    /// 並びの最大の字数
    public let order: Int
    private let data: Data
    private let fingerprintBits: UInt64
    private let valueBits: UInt64
    private let interval: UInt64
    private let bucketCount: UInt64
    private let step: Double
    private let base: Double
    private let marks: Int
    private let bits: Int
    private let entries: Int
    private let codes: Int
    private static let magic = Array("HJFT1".utf8) + [0, 0, 0]
    private static let headerSize = 128

    public init(data: Data) throws(FormatError) {
        guard data.count >= Self.headerSize, Array(data.prefix(Self.magic.count)) == Self.magic else { throw .invalid }
        func number32(_ offset: Int) -> UInt64 { UInt64(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }) }
        func number64(_ offset: Int) -> UInt64 { data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) } }
        func double(_ offset: Int) -> Double { Double(bitPattern: number64(offset)) }
        let size = UInt64(data.count)
        let count = number64(24)
        let buckets = number64(32)
        let width = number32(12) + number32(16)
        let codeCount = number32(84)
        guard let kind = Kind(rawValue: UInt32(number32(8))), number64(112) == size,
              (1...32).contains(number32(12)), (1...8).contains(number32(16)), number32(20) > 0, buckets > 0,
              count < size, buckets < size * 8, count + buckets < UInt64(UInt32.max) else { throw .invalid }
        let marks = number64(88)
        let bits = number64(96)
        let entries = number64(104)
        let codes = number64(120)
        // 目印は (区画の数 / 間隔 + 2) 個，ビット列は (項目 + 区画) ビットと 0 の語が 2 つ，項目の列は後ろに 8 バイトの余りがある
        guard marks >= UInt64(Self.headerSize), marks + (buckets / number32(20) + 2) * 4 <= size,
              bits >= UInt64(Self.headerSize), bits + ((count + buckets) / 64 + 2) * 8 <= size,
              entries >= UInt64(Self.headerSize), entries + (count * width + 7) / 8 + 8 <= size,
              codeCount == 0 || (codeCount == 1 << number32(16) && codes >= UInt64(Self.headerSize) && codes + codeCount * 4 <= size) else { throw .invalid }
        self.kind = kind
        self.data = data
        self.fingerprintBits = number32(12)
        self.valueBits = number32(16)
        self.interval = number32(20)
        self.bucketCount = buckets
        self.step = double(40)
        self.base = double(48)
        self.total = double(56)
        self.vocabulary = double(64)
        self.backoff = double(72)
        self.order = Int(number32(80))
        self.marks = Int(marks)
        self.bits = Int(bits)
        self.entries = Int(entries)
        self.codes = codeCount == 0 ? 0 : Int(codes)
    }

    static func mix(_ value: UInt64) -> UInt64 {
        var x = value
        x ^= x >> 33
        x = x &* 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x = x &* 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return x
    }

    /// 文字列の UTF-8 の FNV-1a(64 ビット)
    static func key(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return key
    }

    /// 前後のまとまりのキーから，組のキーを作る
    static func pairKey(_ first: UInt64, _ second: UInt64) -> UInt64 {
        mix(first ^ (mix(second) &+ 0x9e37_79b9_7f4a_7c15 &+ (first << 6) &+ (first >> 2)))
    }

    /// キーの値．無ければ nil(表に無いキーでも，同じ区画に同じ指紋の項目があればその値が返る)
    public func value(for key: UInt64) -> Double? {
        data.withUnsafeBytes { raw in value(for: key, in: raw) }
    }

    func value(for key: UInt64, in raw: UnsafeRawBufferPointer) -> Double? {
        let mixed = Self.mix(key)
        let bucket = mixed.multipliedFullWidth(by: bucketCount).high
        let fingerprint = mixed & ((1 << fingerprintBits) - 1)
        func word(_ index: UInt64) -> UInt64 {
            let offset = bits + Int(index) * 8
            return offset + 8 <= raw.count ? UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) : 0
        }
        var position = UInt64(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: marks + Int(bucket / interval) * 4, as: UInt32.self)))
        var remaining = Int(bucket % interval)
        if remaining > 0 {
            // position から先へ，0 のビットを remaining 個とばす
            var index = position >> 6
            var zeros = ~word(index) >> (position & 63)
            var available = 64 - Int(position & 63)
            var start = position
            while true {
                if available < 64 { zeros &= (1 << UInt64(available)) - 1 }
                let count = zeros.nonzeroBitCount
                if count >= remaining {
                    for _ in 1..<remaining { zeros &= zeros - 1 }
                    position = start + UInt64(zeros.trailingZeroBitCount) + 1
                    break
                }
                remaining -= count
                index += 1
                guard Int(index) * 8 + bits < raw.count else { return nil }
                start = index << 6
                zeros = ~word(index)
                available = 64
            }
        }
        guard position >= bucket else { return nil }
        var item = position - bucket
        let width = fingerprintBits + valueBits
        while (word(position >> 6) >> (position & 63)) & 1 == 1 {
            let bit = item * width
            let offset = entries + Int(bit >> 3)
            guard offset + 8 <= raw.count else { return nil }
            let entry = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) >> (bit & 7)
            if entry & ((1 << fingerprintBits) - 1) == fingerprint {
                let number = Int((entry >> fingerprintBits) & ((1 << valueBits) - 1))
                if codes > 0 {
                    return Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: codes + number * 4, as: UInt32.self))))
                }
                return base + step * Double(number)
            }
            position += 1
            item += 1
        }
        return nil
    }

    func withBytes<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T {
        data.withUnsafeBytes(body)
    }
}

/// 探索の中で使う言語モデルの表の組(試作．既定では使わない)
public struct SearchLanguageModel: Sendable {
    public enum FormatError: Error, Equatable {
        case wrongKind
    }

    /// 文字の並びの表．値は log(並びの回数 / 最後の 1 字を除いた並びの回数)
    public let sequences: FingerprintTable
    /// 文全体の候補の再ランキングに使う，まとまりの組の表と，まとまりの表．nil なら再ランキングしない
    public let pairs: FingerprintTable?
    public let runs: FingerprintTable?
    /// 読みの文脈の表．前後の読みから，同じ読みの語のどれが出やすいかの点を出す．nil なら足さない
    public let readingContext: FingerprintTable?
    /// 文全体の候補を選び直す，学習した重み．nil なら共起の点だけで再ランキングする(使うには共起の表が要る)
    public let ranking: SentenceRankingWeights?
    /// 文の終わりの点を，どの候補にも足すか．false なら句点などで終わる候補にだけ足す(DefaultSettings.languageModelSentenceEnds)
    public var alwaysCountsEnd: Bool
    private static let start = UInt8(ascii: "^")
    private static let end = "$"
    /// 1 回の計算で並べる文字のバイト数の目安(足りなければ伸びる)
    private static let reservedBytes = 64

    public init(sequences: FingerprintTable, pairs: FingerprintTable? = nil, runs: FingerprintTable? = nil,
                readingContext: FingerprintTable? = nil, ranking: SentenceRankingWeights? = nil,
                alwaysCountsEnd: Bool = false) throws(FormatError) {
        guard sequences.kind == .sequences, sequences.order >= 1, (pairs == nil) == (runs == nil),
              pairs.map({ $0.kind == .pairs }) ?? true, runs.map({ $0.kind == .runs }) ?? true,
              readingContext.map({ $0.kind == .readingContext }) ?? true, ranking == nil || pairs != nil else { throw .wrongKind }
        self.sequences = sequences
        self.pairs = pairs
        self.runs = runs
        self.readingContext = readingContext
        self.ranking = ranking
        self.alwaysCountsEnd = alwaysCountsEnd
    }

    /// history のあとに word を足したときの，word の各文字の点の合計(自然対数)
    /// - Parameter history: 直前の文字．末尾の「次数 − 1」文字までを使う
    /// - Parameter startsSentence: history が文の始まりからの全部か．true なら文の始まりの印を前に置く
    /// - Parameter word: 足す語．nil なら文の終わり
    public func logProbability(of word: String?, after history: [Unicode.Scalar], startsSentence: Bool) -> Float {
        let order = sequences.order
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
        let unknown = log(1 / (sequences.total + sequences.vocabulary)) + Double(order) * sequences.backoff
        var total = 0.0
        sequences.withBytes { raw in
            for position in first..<(offsets.count - 1) {
                var found = false
                for length in stride(from: min(order, position + 1), through: 1, by: -1) {
                    let key = FingerprintTable.key(bytes[offsets[position - length + 1]..<offsets[position + 1]])
                    if let value = sequences.value(for: key, in: raw) {
                        total += value + Double(order - length) * sequences.backoff
                        found = true
                        break
                    }
                }
                if !found { total += unknown }
            }
        }
        return Float(total)
    }

    /// 読み(reading)の range の位置にある語(word)の点: 重み × 文脈の点 + 重み × 読みごとの表記の出やすさの点．表が無ければ 0．
    /// 表のキーは「種類の 1 字，読み(カタカナ)，表記，特徴」をタブでつないだ文字列．表記が 1 つしか無い読みは表に無く，0 点
    public func readingScore(of word: String, reading: [Character], range: Range<Int>) -> Float {
        let scores = readingScores(of: word, reading: reading, range: range)
        return Float(DefaultSettings.readingContextWeight * scores.context + DefaultSettings.readingPriorWeight * scores.prior)
    }

    /// 読み(カタカナ)に対する表記(word)の出やすさ(自然対数)．表が無い，読みか表記が表に無いときは nil
    public func spellingLikelihood(of word: String, ruby: String) -> Double? {
        guard let readingContext else { return nil }
        return readingContext.withBytes { raw in
            func value(_ key: String) -> Double? { readingContext.value(for: FingerprintTable.key(key.utf8), in: raw) }
            // 表記の項目は「出やすさ」と「特徴が合わないときの点」の両方があるときだけ使う(片方だけなら指紋の取り違え)
            guard value("R\t\(ruby)") != nil, value("A\t\(ruby)\t\(word)") != nil else { return nil }
            return value("P\t\(ruby)\t\(word)")
        }
    }

    /// readingScore の内訳(重みを掛ける前): 文脈の点と，読みごとの表記の出やすさの点
    public func readingScores(of word: String, reading: [Character], range: Range<Int>) -> (context: Double, prior: Double) {
        guard let readingContext, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= reading.count else { return (0, 0) }
        func katakana(_ range: Range<Int>) -> String {
            var result = String.UnicodeScalarView()
            for character in reading[range] {
                for scalar in character.unicodeScalars {
                    result.append((0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar)
                }
            }
            return String(result)
        }
        return readingContext.withBytes { raw in
            func value(_ key: String) -> Double? { readingContext.value(for: FingerprintTable.key(key.utf8), in: raw) }
            let ruby = katakana(range)
            guard let unseen = value("R\t\(ruby)") else { return (0, 0) }
            let entry = "\(ruby)\t\(word)"
            // 表記の項目は「出やすさ」と「特徴が合わないときの点」の両方があるときだけ使う(片方だけなら指紋の取り違え)
            guard let prior = value("P\t\(entry)"), let absent = value("A\t\(entry)") else {
                return (0, unseen)
            }
            let start = range.lowerBound, end = range.upperBound, count = reading.count
            let reach = DefaultSettings.readingContextReach
            var features: [String] = []
            for length in 1...3 where start >= length { features.append("l\(length)\(katakana((start - length)..<start))") }
            for length in 1...3 where end + length <= count { features.append("r\(length)\(katakana(end..<(end + length)))") }
            if start == 0 { features.append("l^") }
            if end == count { features.append("r$") }
            for index in max(0, start - reach - 2)..<max(max(0, start - reach - 2), start - 3) { features.append("L\(katakana(index..<(index + 2)))") }
            for index in (end + 2)..<max(end + 2, min(count - 1, end + reach + 2)) { features.append("R\(katakana(index..<(index + 2)))") }
            var context = 0.0
            for feature in features where value("F\t\(ruby)\t\(feature)") != nil {
                context += value("X\t\(entry)\t\(feature)") ?? absent
            }
            return (context, prior)
        }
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

    /// 文の中のまとまりの組(DefaultSettings.pairReach 個先まで)の共起の点の合計．表が無ければ 0．
    /// まとまりの表に無いまとまりを含む組は 0 点．組の表に無い組は，0 回として両側のまとまりの回数から点を出す
    public func pairScore(of text: String) -> Float {
        guard let pairs, let runs else { return 0 }
        let keys = Self.runs(in: text).map { FingerprintTable.key($0.utf8) }
        guard keys.count >= 2 else { return 0 }
        let counts = runs.withBytes { raw in keys.map { runs.value(for: $0, in: raw) } }
        let smoothing = DefaultSettings.pairSmoothing
        let limit = DefaultSettings.pairScoreLimit
        var total = 0.0
        pairs.withBytes { raw in
            for first in keys.indices {
                guard let firstCount = counts[first] else { continue }
                for second in (first + 1)..<min(keys.count, first + DefaultSettings.pairReach + 1) {
                    guard let secondCount = counts[second] else { continue }
                    if let value = pairs.value(for: FingerprintTable.pairKey(keys[first], keys[second]), in: raw) {
                        total += value
                    } else {
                        // まとまりの表の値は log(回数)
                        total += min(limit, max(-limit, log(smoothing / (exp(firstCount + secondCount) / pairs.total + smoothing))))
                    }
                }
            }
        }
        return Float(total)
    }
}
