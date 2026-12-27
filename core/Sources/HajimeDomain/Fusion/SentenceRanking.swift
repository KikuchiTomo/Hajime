import Foundation

/// 文全体の候補を，学習した重みで選び直すための重み(試作．渡したときだけ働く)．
/// ファイルの形(リトルエンディアン): 密な特徴の数(48)，疎な重みの数のビット数，疎な重みの 1 段の幅(Float)，
/// 密な重み 48 個が 2 組(疎な重みを学習したときのものと，疎な重みの合計を特徴にして合わせ直したもの．使うのは 2 組目)，疎な重み(1 つ 8 ビット)
public struct SentenceRankingWeights: Sendable {
    public enum FormatError: Error, Equatable {
        case invalid
    }

    static let denseCount = 48
    private static let headerSize = 12
    private static let maximumBits = 28
    /// 密な特徴の重み(denseCount 個)
    let dense: [Double]
    private let data: Data
    private let mask: UInt64
    private let step: Double
    private let sparse: Int

    public init(data: Data) throws(FormatError) {
        let count = Self.denseCount
        let sparse = Self.headerSize + count * 8
        guard data.count > sparse else { throw .invalid }
        func number(_ offset: Int) -> UInt32 { data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) } }
        let bits = Int(number(4))
        guard number(0) == UInt32(count), (1...Self.maximumBits).contains(bits), data.count == sparse + (1 << bits) else { throw .invalid }
        let step = Double(Float(bitPattern: number(8)))
        let dense = (0..<count).map { Double(Float(bitPattern: number(Self.headerSize + (count + $0) * 4))) }
        guard step.isFinite, dense.allSatisfy(\.isFinite) else { throw .invalid }
        self.dense = dense
        self.data = data
        self.mask = (1 << UInt64(bits)) - 1
        self.step = step
        self.sparse = sparse
    }

    func withBytes<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T {
        data.withUnsafeBytes(body)
    }

    /// 疎な特徴(型の番号 5 ビット + ハッシュ 27 ビット)の重み
    func weight(of feature: UInt32, in raw: UnsafeRawBufferPointer) -> Double {
        let index = FingerprintTable.mix(UInt64(feature) &* 0x9e37_79b9_7f4a_7c15 &+ 0x0123_4567) & mask
        return Double(raw.load(fromByteOffset: sparse + Int(index), as: Int8.self)) * step
    }
}

/// 並べ直しの特徴に使う品詞の番号(辞書の品詞の表から．番号の付け方は辞書の土台ごとに違う)
public struct SentenceRankingClasses: Sendable, Equatable {
    /// 固有名詞の品詞(左の品詞がこの中の語を数える)
    public var properNouns: [ClosedRange<Int>]
    /// 文の終わりの品詞(最後の語の「次の語の左の品詞」の代わりに使う)
    public var end: Int

    public init(properNouns: [ClosedRange<Int>], end: Int) {
        self.properNouns = properNouns
        self.end = end
    }
}

/// 選び直す候補 1 つ．語の並びと，探索の点の内訳を持つ
public struct SentenceRankingCandidate: Sendable {
    public struct Word: Sendable {
        public let surface: String
        /// 読みの中の位置(字)
        public let range: Range<Int>
        /// 辞書の品詞の番号(左と右)
        public let leftClass: Int
        public let rightClass: Int
        /// 辞書の値
        public let value: Float

        public init(surface: String, range: Range<Int>, leftClass: Int, rightClass: Int, value: Float) {
            self.surface = surface
            self.range = range
            self.leftClass = leftClass
            self.rightClass = rightClass
            self.value = value
        }
    }

    public let text: String
    public let words: [Word]
    /// 探索の合計の点
    public let total: Float
    /// 合計に入っている点の内訳(重みを掛ける前): 同梱の言語モデル，可変長の並びのデータ，読みの文脈，読みごとの表記の出やすさ
    public let bundled: Float
    public let table: Float
    public let context: Float
    public let prior: Float
    /// 文節のつながりの点の合計
    public let connection: Float
    /// 文がここで終わる見込みを混ぜて動く点(SentenceEndMixture.adjustment)．混ぜなければ 0
    public var endAdjustment: Double

    public init(text: String, words: [Word], total: Float, bundled: Float, table: Float, context: Float, prior: Float, connection: Float,
                endAdjustment: Double = 0) {
        self.endAdjustment = endAdjustment
        self.text = text
        self.words = words
        self.total = total
        self.bundled = bundled
        self.table = table
        self.context = context
        self.prior = prior
        self.connection = connection
    }
}

/// 文全体の候補を，学習した重みで選び直す(試作)．
///
/// 候補ごとに特徴を作り，重みを掛けて足した点で並べる．特徴は 2 種類ある．
/// - 密な特徴: 探索の点の内訳，共起の点の内訳(正の分，負の分，隣どうしの組 など)，字種ごとの字数，語の数 など
/// - 疎な特徴: 語(表記と読み)と，前後の読み・隣の語・文の中のほかのまとまりとの組を，ハッシュで番号にしたもの．
///   重みの合計を 4 つの種類(語と読みだけ，隣の語，文の中のほかの語，助詞をはさむ語と漢字 1 字の語)に分けて，密な特徴に入れる
///
/// 特徴の作り方は重みを学習したときの計算と同じでなければならない(ハッシュの式と型の番号を変えると重みが合わなくなる)．
/// 学習のときにあった「同じ表記のいちばん高い辞書の値との差」の特徴は，辞書の全体が要るので作らない(0 のまま)
enum SentenceRanking {
    /// 辞書の値がこれより低い語を，まれな語として数える
    private static let rareWordValue: Float = -12
    /// まとまりの回数(自然対数)の境目: 20 回と 5 回
    private static let frequentRun = log(20.0)
    private static let rareRun = log(5.0)
    /// 語から見て，文の中のほかのまとまりを片側で何個まで組にするか
    private static let runsPerSide = 6
    /// 1 つの候補で使う疎な特徴の数の上限
    private static let maximumFeatures = 16384
    private static let seed: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let golden: UInt64 = 0x9e37_79b9_7f4a_7c15

    private static func feed(_ key: UInt64, _ bytes: some Sequence<UInt8>) -> UInt64 {
        var key = key
        for byte in bytes { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return key
    }

    private static func combine(_ first: UInt64, _ second: UInt64) -> UInt64 {
        FingerprintTable.mix(first &* golden &+ FingerprintTable.mix(second) &+ 0x632b_e59b_d9b4_e019)
    }

    /// まとまりを作る字種: 1 = 漢字，2 = カタカナ，0 = ほか(SearchLanguageModel のまとまりと同じ)
    private static func runKind(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3005, 0x3006: 1
        case 0x30A1...0x30FA, 0x30FC: 2
        default: 0
        }
    }

    private enum Script: UInt8 {
        case kanji = 0x4B, hiragana = 0x68, katakana = 0x6B, digit = 0x64, letter = 0x61, other = 0x6F
    }

    private static func script(_ scalar: Unicode.Scalar) -> Script {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3005, 0x3006, 0x3400...0x4DBF: .kanji
        case 0x3041...0x309F: .hiragana
        case 0x30A0...0x30FF: .katakana
        case 0x30...0x39, 0xFF10...0xFF19: .digit
        case 0x41...0x5A, 0x61...0x7A, 0xFF21...0xFF5A: .letter
        default: .other
        }
    }

    /// 文字列の UTF-8 と，文字(Unicode スカラー)ごとのバイトの位置(最後に全体の長さ)
    private struct Bytes {
        let bytes: [UInt8]
        let offsets: [Int]
        var count: Int { offsets.count - 1 }

        init(_ text: String) {
            var bytes: [UInt8] = []
            var offsets: [Int] = []
            for scalar in text.unicodeScalars {
                offsets.append(bytes.count)
                UTF8.encode(scalar) { bytes.append($0) }
            }
            offsets.append(bytes.count)
            self.bytes = bytes
            self.offsets = offsets
        }

        subscript(range: Range<Int>) -> ArraySlice<UInt8> { bytes[offsets[range.lowerBound]..<offsets[range.upperBound]] }
    }

    private struct Node {
        let start: Int
        let end: Int
        let leftClass: UInt64
        let rightClass: UInt64
        /// 表記と読みのキー，読みのキー，表記の字種の並びのキー
        let word: UInt64
        let reading: UInt64
        let pattern: UInt64
        let count: Int
        let hasRun: Bool
        let isKana: Bool
        let isSingleKanji: Bool
        let isCaseParticle: Bool
        let value: Float
    }

    private struct Run {
        let start: Int
        let end: Int
        let key: UInt64
        /// まとまりのデータの値(log 回数)．データに無ければ nil
        let value: Double?
        var best = -3.0
    }

    private static func node(_ word: SentenceRankingCandidate.Word, reading: Bytes) -> Node {
        let scalars = Array(word.surface.unicodeScalars)
        var pattern: [UInt8] = []
        for scalar in scalars {
            let kind = script(scalar).rawValue
            // 同じ字種が続く所は 1 つにまとめ，10 個までを使う
            if pattern.last != kind, pattern.count < 10 { pattern.append(kind) } else if pattern.last != kind { break }
        }
        let readingKey = feed(seed, reading[word.range])
        return Node(start: word.range.lowerBound, end: word.range.upperBound,
                    leftClass: UInt64(max(0, word.leftClass)), rightClass: UInt64(max(0, word.rightClass)),
                    word: combine(feed(seed, word.surface.utf8), readingKey), reading: readingKey, pattern: feed(seed, pattern),
                    count: scalars.count, hasRun: scalars.contains { runKind($0) != 0 },
                    isKana: scalars.allSatisfy { script($0) == .hiragana || script($0) == .katakana },
                    isSingleKanji: scalars.count == 1 && runKind(scalars[0]) == 1,
                    isCaseParticle: ["を", "に", "へ"].contains(word.surface), value: word.value)
    }

    /// 読みの [start, end) のキー．読みの外にはみ出す分には，文の始まり・終わりの印を付ける
    private static func readingKey(_ reading: Bytes, _ start: Int, _ end: Int, isRight: Bool) -> UInt64 {
        var key = seed
        var start = start
        let mark = [UInt8(ascii: isRight ? "$" : "^")]
        if start < 0 {
            key = feed(key, mark)
            start = 0
        }
        if end > reading.count { return feed(feed(key, reading[start..<reading.count]), mark) }
        return feed(key, reading[start..<end])
    }

    /// ひらがなをカタカナにした読み．重みはカタカナの読みで学習してあり，ひらがなのままでは特徴の番号が合わない
    static func katakana(_ reading: String) -> String {
        String(String.UnicodeScalarView(reading.unicodeScalars.map { scalar in
            (0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
        }))
    }

    /// 候補 1 つの特徴の値(denseCount 個)．語の並びが文や読みと合わなければ nil．
    /// recorded を渡すと，疎な特徴の番号を出した順に渡す(学習の材料を書き出すため．学習と推論で同じ計算を使う)
    static func features(of candidate: SentenceRankingCandidate, reading: String, model: SearchLanguageModel,
                         weights: SentenceRankingWeights, classes: SentenceRankingClasses,
                         recorded: ((UInt32) -> Void)? = nil) -> [Double]? {
        let reading = Bytes(katakana(reading))
        let text = Bytes(candidate.text)
        let words = candidate.words
        guard !words.isEmpty, words.first?.range.lowerBound == 0, words.last?.range.upperBound == reading.count,
              zip(words, words.dropFirst()).allSatisfy({ $0.range.upperBound == $1.range.lowerBound }),
              words.allSatisfy({ !$0.range.isEmpty }), words.map(\.surface).joined() == candidate.text else { return nil }
        let nodes = words.map { node($0, reading: reading) }
        guard nodes.reduce(0, { $0 + $1.count }) == text.count, let runTable = model.runs, let pairs = model.pairs else { return nil }
        var dense = [Double](repeating: 0, count: SentenceRankingWeights.denseCount)

        // まとまり(漢字の続きと，2 字以上のカタカナの続き)と，字種ごとの字数
        var runs: [Run] = []
        var scripts: [Script: Int] = [:]
        let scalars = Array(candidate.text.unicodeScalars)
        var runStart = 0
        var current = 0
        runTable.withBytes { raw in
            for index in 0...scalars.count {
                let kind = index < scalars.count ? runKind(scalars[index]) : 0
                if index < scalars.count { scripts[script(scalars[index]), default: 0] += 1 }
                if kind != current || index == scalars.count {
                    if current == 1 || (current == 2 && index - runStart >= 2) {
                        let key = feed(seed, text[runStart..<index])
                        runs.append(Run(start: runStart, end: index, key: key, value: runTable.value(for: key, in: raw)))
                    }
                    current = kind
                    runStart = index
                }
            }
        }

        // 共起の点とその内訳
        var pair = 0.0, absent = 0.0, positive = 0.0, negative = 0.0, adjacent = 0.0, long = 0.0, single = 0.0
        var largest = -3.0, smallest = 3.0
        var found = 0, frequentAbsent = 0, pairCount = 0
        let smoothing = DefaultSettings.pairSmoothing
        let limit = DefaultSettings.pairScoreLimit
        pairs.withBytes { raw in
            for first in runs.indices {
                guard let firstValue = runs[first].value else { continue }
                for second in (first + 1)..<min(runs.count, first + DefaultSettings.pairReach + 1) {
                    guard let secondValue = runs[second].value else { continue }
                    let value: Double
                    if let known = pairs.value(for: FingerprintTable.pairKey(runs[first].key, runs[second].key), in: raw) {
                        value = known
                        found += 1
                    } else {
                        value = min(limit, max(-limit, log(smoothing / (exp(firstValue) * exp(secondValue) / pairs.total + smoothing))))
                        absent += value
                        if firstValue >= frequentRun, secondValue >= frequentRun { frequentAbsent += 1 }
                    }
                    pair += value
                    pairCount += 1
                    if value > 0 { positive += value } else { negative += value }
                    if second == first + 1 { adjacent += value }
                    let firstLength = runs[first].end - runs[first].start, secondLength = runs[second].end - runs[second].start
                    if firstLength >= 2, secondLength >= 2 { long += value }
                    if firstLength == 1 || secondLength == 1 { single += value }
                    largest = max(largest, value)
                    smallest = min(smallest, value)
                    runs[first].best = max(runs[first].best, value)
                    runs[second].best = max(runs[second].best, value)
                }
            }
        }
        if pairCount == 0 {
            largest = 0
            smallest = 0
        }
        let weighted = Double(DefaultSettings.searchBundledWeight * candidate.bundled + DefaultSettings.searchTableWeight * candidate.table)
            + DefaultSettings.readingContextWeight * Double(candidate.context) + DefaultSettings.readingPriorWeight * Double(candidate.prior)
        dense[0] = Double(candidate.total)
        dense[1] = pair
        dense[2] = Double(candidate.total) - weighted
        dense[3] = Double(candidate.bundled)
        dense[4] = Double(candidate.table)
        dense[5] = Double(candidate.context)
        dense[6] = Double(candidate.prior)
        dense[7] = Double(candidate.connection)
        dense[8] = absent
        dense[9] = Double(nodes.count)
        dense[10] = Double(scripts[.kanji] ?? 0)
        dense[11] = Double(scripts[.hiragana] ?? 0)
        dense[12] = Double(scripts[.katakana] ?? 0)
        dense[13] = Double(found)
        dense[14] = Double(frequentAbsent)
        dense[15] = positive
        dense[16] = negative
        dense[17] = adjacent
        dense[18] = long
        dense[19] = single
        dense[20] = largest
        dense[21] = smallest
        dense[22] = Double(runs.count(where: { $0.value == nil }))
        dense[23] = Double(runs.count)
        dense[24] = Double(runs.count(where: { ($0.value ?? 0) < rareRun }))
        dense[25] = runs.reduce(0) { $0 + ($1.value ?? 0) }
        dense[26] = runs.count >= 2 ? runs.reduce(0) { $0 + $1.best } : 0
        dense[27] = Double(nodes.count(where: { $0.count == 1 && $0.isKana }))
        dense[28] = Double(nodes.count(where: { $0.value < rareWordValue }))
        dense[29] = Double(nodes.count(where: { node in classes.properNouns.contains { $0.contains(Int(node.leftClass)) } }))

        // 疎な特徴．重みを引いて，種類ごとに足す
        let endClass = UInt64(max(0, classes.end))
        var sums = [Double](repeating: 0, count: 4)
        var emitted = 0
        var singleKanji = 0, adjacentSingleKanji = 0, particleTriples = 0, longestSingles = 0, singles = 0
        weights.withBytes { raw in
            func emit(_ type: UInt64, _ key: UInt64) {
                guard emitted < maximumFeatures else { return }
                emitted += 1
                let feature = UInt32(type << 27) | UInt32(truncatingIfNeeded: FingerprintTable.mix(key &+ type &* golden) >> 37)
                recorded?(feature)
                let group = switch type {
                case 18, 21, 25...27, 30...: 3
                case 13...17, 22: 1
                case 19, 20: 2
                default: 0
                }
                sums[group] += weights.weight(of: feature, in: raw)
            }
            var position = 0
            var previous: Node?
            var beforePrevious: Node?
            var kanjiStart = 0, kanjiLength = 0
            var kanjiClasses = seed
            for index in 0...nodes.count {
                let node = index < nodes.count ? nodes[index] : nil
                // 漢字 1 字の語が 2 つ以上続いた部分が終わった
                if !(node?.isSingleKanji ?? false), kanjiLength >= 2 {
                    emit(30, feed(seed, text[kanjiStart..<position]))
                    emit(31, kanjiClasses)
                }
                guard let node else { break }
                if node.isSingleKanji {
                    if kanjiLength == 0 {
                        kanjiStart = position
                        kanjiClasses = seed
                    }
                    kanjiLength += 1
                    if kanjiLength <= 4 { kanjiClasses = withUnsafeBytes(of: UInt32(node.leftClass).littleEndian) { feed(kanjiClasses, $0) } }
                } else {
                    kanjiLength = 0
                }
                // 語と読みだけの特徴
                let start = node.start, end = node.end, count = reading.count
                emit(1, node.word)
                for length in 1...3 {
                    if start - length >= -1 { emit(UInt64(1 + length), combine(node.word, readingKey(reading, start - length, start, isRight: false))) }
                    if end + length <= count + 1 { emit(UInt64(4 + length), combine(node.word, readingKey(reading, end, end + length, isRight: true))) }
                }
                for index in max(start - 8, 0)..<max(max(start - 8, 0), start - 3) { emit(8, combine(node.word, feed(seed, reading[index..<(index + 2)]))) }
                for index in (end + 2)..<max(end + 2, min(count - 1, end + 8)) { emit(9, combine(node.word, feed(seed, reading[index..<(index + 2)]))) }
                let patternReading = combine(node.pattern, node.reading)
                emit(10, patternReading)
                emit(11, combine(node.pattern, node.leftClass))
                emit(12, combine(node.pattern, node.leftClass &* 2048 &+ node.rightClass))
                emit(23, combine(patternReading, readingKey(reading, start - 1, start, isRight: false)))
                emit(24, combine(patternReading, readingKey(reading, end, end + 1, isRight: true)))
                // 隣の語との特徴
                let previousWord = previous?.word ?? 1, previousPattern = previous?.pattern ?? 1, previousClass = previous?.rightClass ?? 0
                emit(13, combine(node.word, previousWord))
                emit(14, combine(node.word, previousClass))
                emit(15, combine(previousWord, node.leftClass &+ 7))
                emit(16, combine(combine(previousPattern, node.pattern), previousClass &* 2048 &+ node.leftClass))
                emit(17, previousClass &* 2048 &+ node.leftClass)
                emit(22, combine(node.word, index + 1 < nodes.count ? nodes[index + 1].leftClass : endClass))
                // 文の中のほかのまとまりとの特徴
                if node.hasRun {
                    for run in runs.reversed().filter({ $0.end <= position }).prefix(runsPerSide) { emit(19, combine(node.word, run.key)) }
                    for run in runs.filter({ $0.start >= position + node.count }).prefix(runsPerSide) { emit(20, combine(node.word, run.key)) }
                }
                if node.isSingleKanji {
                    singleKanji += 1
                    if previous?.isSingleKanji ?? false { adjacentSingleKanji += 1 }
                }
                singles = node.count == 1 ? singles + 1 : 0
                longestSingles = max(longestSingles, singles)
                // 「を・に・へ」をはさむ前後の語
                if let previous, let beforePrevious, previous.isCaseParticle, beforePrevious.hasRun {
                    particleTriples += 1
                    let head = combine(beforePrevious.word, previous.word)
                    emit(18, combine(head, node.word))
                    emit(25, combine(head, node.leftClass &+ 7))
                    emit(26, combine(combine(beforePrevious.leftClass &+ 7, previous.word), node.word))
                }
                // 漢字 1 字の語と，その前の 1 字・2 字
                if node.isSingleKanji, position >= 1 {
                    emit(27, combine(node.word, feed(seed, text[(position - 1)..<position])))
                    if position >= 2 { emit(21, combine(node.word, feed(seed, text[(position - 2)..<position]))) }
                }
                position += node.count
                beforePrevious = previous
                previous = node
            }
        }
        for group in sums.indices { dense[30 + group] = sums[group] }
        dense[39] = Double(singleKanji)
        dense[40] = Double(adjacentSingleKanji)
        dense[43] = Double(particleTriples)
        dense[44] = Double(longestSingles)
        return dense
    }

    /// 2 つの候補の違いが，表記の違いだけか(漢字とかな，ひらがなとカタカナ，数字)．語が違う，区切りが違うときは false．
    /// 読みの同じ区間ごとに表記を比べ，前後の同じ字を除いた残りで決める
    static func differsOnlyInNotation(_ first: [SentenceRankingCandidate.Word], _ second: [SentenceRankingCandidate.Word]) -> Bool {
        var firstIndex = 0, secondIndex = 0, firstEnd = 0, secondEnd = 0
        var firstText = "", secondText = ""
        while firstIndex < first.count || secondIndex < second.count {
            if firstIndex < first.count, firstEnd <= secondEnd || secondIndex == second.count {
                firstText += first[firstIndex].surface
                firstEnd = first[firstIndex].range.upperBound
                firstIndex += 1
            } else {
                secondText += second[secondIndex].surface
                secondEnd = second[secondIndex].range.upperBound
                secondIndex += 1
            }
            if firstEnd == secondEnd {
                guard isNotationVariant(firstText, secondText) else { return false }
                firstText = ""
                secondText = ""
            }
        }
        return firstText.isEmpty && secondText.isEmpty
    }

    private static func isNotationVariant(_ first: String, _ second: String) -> Bool {
        if first == second { return true }
        var one = Array(first.unicodeScalars), other = Array(second.unicodeScalars)
        let prefix = zip(one, other).prefix { $0 == $1 }.count
        one.removeFirst(prefix)
        other.removeFirst(prefix)
        let suffix = zip(one.reversed(), other.reversed()).prefix { $0 == $1 }.count
        one.removeLast(suffix)
        other.removeLast(suffix)
        guard !one.isEmpty, !other.isEmpty else { return false }
        func folded(_ scalars: [Unicode.Scalar]) -> [UInt32] { scalars.map { (0x30A1...0x30F6).contains($0.value) ? $0.value - 0x60 : $0.value } }
        if folded(one) == folded(other) { return true }
        let oneHasKanji = one.contains { script($0) == .kanji }, otherHasKanji = other.contains { script($0) == .kanji }
        guard oneHasKanji != otherHasKanji else { return false }
        let plain = oneHasKanji ? other : one
        return plain.allSatisfy { script($0) == .hiragana || script($0) == .katakana } || plain.allSatisfy { script($0) == .digit }
    }

    /// 選び直したあとの順番(candidates の番号)．
    /// - Parameters:
    ///   - learned: 学習した重みでの点
    ///   - base: 選び直す前の点(探索の合計 + 共起の点)
    static func order(of candidates: [SentenceRankingCandidate], learned: [Double], base: [Double], reading: String) -> [Int] {
        func hasLetter(_ text: String) -> Bool { text.unicodeScalars.contains { (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value) } }
        // 読みに英字が無ければ，英字を含む候補は選び直さず，後ろに置く(英字を含まない候補が 1 つも無いときは全部を選び直す)
        var eligible = Array(candidates.indices)
        var rest: [Int] = []
        if !hasLetter(reading) {
            let plain = eligible.filter { !hasLetter(candidates[$0].text) }
            if !plain.isEmpty {
                rest = eligible.filter { hasLetter(candidates[$0].text) }
                eligible = plain
            }
        }
        // 点の高い順．同じ点は元の順
        var ordered = eligible.enumerated().sorted { learned[$0.element] != learned[$1.element] ? learned[$0.element] > learned[$1.element] : $0.offset < $1.offset }
            .map(\.element)
        guard let top = ordered.first,
              let kept = eligible.enumerated().max(by: { base[$0.element] != base[$1.element] ? base[$0.element] < base[$1.element] : $0.offset > $1.offset })?.element,
              top != kept else { return ordered + rest }
        // 1 番目を替えるのは，点の差が決めた値以上のときだけ
        let margin = differsOnlyInNotation(candidates[top].words, candidates[kept].words)
            ? DefaultSettings.rankingNotationMargin : DefaultSettings.rankingWordMargin
        if learned[top] - learned[kept] < margin {
            ordered.removeAll { $0 == kept }
            ordered.insert(kept, at: 0)
        }
        return ordered + rest
    }
}

/// 並べ直しの特徴(学習の材料を書き出す道具が使う)．dense の 30〜33 は今の重みの疎な重みの合計なので，学び直すときは使わない
public struct SentenceRankingFeatures: Sendable {
    public let dense: [Double]
    /// 疎な特徴の番号(型の番号 5 ビット + ハッシュ 27 ビット．出した順．同じ番号が重なることもある)
    public let sparse: [UInt32]
}

extension SearchLanguageModel {
    /// 候補ごとの並べ直しの特徴(rankedValues と同じ計算)．重みか共起のデータが無いとき，語の並びが文や読みと合わない候補があるときは nil
    public func rankingFeatures(of candidates: [SentenceRankingCandidate], reading: String,
                                classes: SentenceRankingClasses) -> [SentenceRankingFeatures]? {
        guard let ranking, pairs != nil else { return nil }
        var result: [SentenceRankingFeatures] = []
        for candidate in candidates {
            var sparse: [UInt32] = []
            guard let dense = SentenceRanking.features(of: candidate, reading: reading, model: self, weights: ranking, classes: classes, recorded: { sparse.append($0) }) else { return nil }
            result.append(SentenceRankingFeatures(dense: dense, sparse: sparse))
        }
        return result
    }

    /// 文全体の候補(点の高い順)を学習した重みで選び直し，候補ごとの新しい点を同じ順に返す．
    /// 新しい点は，選び直す前の点(探索の合計 + 共起の点)を高い順に並べ，選び直したあとの順に割り当てたもの(ほかの種類の候補と比べる点の大きさを変えないため)．
    /// 重みか共起のデータが無いとき，語の並びが文や読みと合わない候補があるときは nil
    public func rankedValues(of candidates: [SentenceRankingCandidate], reading: String, classes: SentenceRankingClasses) -> [Float]? {
        ranked(candidates, reading: reading, classes: classes)?.values
    }

    /// rankedValues と，選び直しに使った点数(学習した重みで求めた，候補ごとの点数)
    public func ranked(_ candidates: [SentenceRankingCandidate], reading: String,
                       classes: SentenceRankingClasses) -> (values: [Float], learned: [Double])? {
        guard let ranking, pairs != nil, !candidates.isEmpty else { return nil }
        var learned: [Double] = []
        var base: [Double] = []
        for candidate in candidates {
            guard let features = SentenceRanking.features(of: candidate, reading: reading, model: self, weights: ranking, classes: classes) else { return nil }
            learned.append(zip(features, ranking.dense).reduce(0) { $0 + $1.0 * $1.1 } + candidate.endAdjustment)
            base.append(features[0] + Double(DefaultSettings.pairWeight) * features[1] + candidate.endAdjustment)
        }
        let order = SentenceRanking.order(of: candidates, learned: learned, base: base, reading: reading)
        var values = [Float](repeating: 0, count: candidates.count)
        var previous = Float.infinity
        for (index, value) in zip(order, base.sorted(by: >)) {
            previous = min(Float(value), previous - DefaultSettings.rankingValueGap)
            values[index] = previous
        }
        return (values, learned)
    }
}
