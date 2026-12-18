import Foundation

/// 文字の並びの終わりの数文字(capacity 字まで)を，2 つの整数に詰めたもの．
/// 1 字 21 ビットで，値 + 1 を入れる(0 は空き)．新しい文字ほど下の桁に入り，古い文字は足すたびに押し出される
public struct ScalarHistory: Sendable, Equatable {
    public static let capacity = 6
    private static let half = 3
    private static let slotBits: UInt64 = 21
    private static let slotMask: UInt64 = (1 << 21) - 1
    private static let wordMask: UInt64 = (1 << 63) - 1
    /// 古い方の 3 字と，新しい方の 3 字
    fileprivate var older: UInt64 = 0
    fileprivate var newer: UInt64 = 0

    public init() {}

    public mutating func append(_ scalar: Unicode.Scalar) {
        older = ((older << Self.slotBits) | (newer >> (Self.slotBits * 2))) & Self.wordMask
        newer = ((newer << Self.slotBits) | UInt64(scalar.value + 1)) & Self.wordMask
    }

    /// 終わりの count 字だけを残す
    public mutating func keep(last count: Int) {
        if count >= Self.capacity { return }
        if count > Self.half {
            older &= (1 << (Self.slotBits * UInt64(count - Self.half))) - 1
        } else {
            older = 0
            newer &= (1 << (Self.slotBits * UInt64(max(0, count)))) - 1
        }
    }

    /// 新しい方から index 番目(0 が最後の文字)．空きなら nil
    public func scalar(fromEnd index: Int) -> Unicode.Scalar? {
        guard index >= 0, index < Self.capacity else { return nil }
        let value = index < Self.half
            ? (newer >> (Self.slotBits * UInt64(index))) & Self.slotMask
            : (older >> (Self.slotBits * UInt64(index - Self.half))) & Self.slotMask
        return value == 0 ? nil : Unicode.Scalar(UInt32(value - 1))
    }

    /// 最後の文字
    public var last: Unicode.Scalar? { scalar(fromEnd: 0) }

    /// 入っている文字の数
    public var count: Int {
        var result = 0
        while result < Self.capacity, scalar(fromEnd: result) != nil { result += 1 }
        return result
    }

    /// 入っている文字(古い順)
    public var scalars: [Unicode.Scalar] {
        (0..<count).reversed().compactMap { scalar(fromEnd: $0) }
    }
}

/// 文字ごとの点の覚え書き．直前の文字の並びごとに，同梱の言語モデルの点と可変長の並びのデータの点を持つ．
/// 同じ場所に別の並びが来たら上書きする(覚えていなければ計算し直すだけで，返す値は変わらない)．
/// 同じデータの組にだけ使う(データを替えたら作り直す)．排他はしないので，複数のスレッドから使うときは持つ側で守る
public struct SequenceScoreCache: Sendable {
    /// 1 項目 4 語: 並びの古い方の 3 字(いちばん上のビットは文の始まりの印が付くか)，新しい方の 3 字，同梱の言語モデルの点，可変長のデータの点
    private static let width = 4
    private static let mark: UInt64 = 1 << 63
    private let count: Int
    /// 最初に覚えるときに確保する
    private var slots: [UInt64] = []

    /// - Parameter count: 覚えておく項目の数
    public init(count: Int) {
        self.count = max(1, count)
    }

    private func slot(_ older: UInt64, _ newer: UInt64) -> Int {
        let mixed = FingerprintTable.mix((older &* 0x9e37_79b9_7f4a_7c15) ^ newer)
        return Int(mixed.multipliedFullWidth(by: UInt64(count)).high) * Self.width
    }

    fileprivate func terms(for window: ScalarHistory, marked: Bool) -> (bundled: Float, table: Double)? {
        guard !slots.isEmpty else { return nil }
        let older = window.older | (marked ? Self.mark : 0)
        let slot = slot(older, window.newer)
        guard slots[slot] == older, slots[slot + 1] == window.newer else { return nil }
        return (Float(bitPattern: UInt32(truncatingIfNeeded: slots[slot + 2])), Double(bitPattern: slots[slot + 3]))
    }

    fileprivate mutating func store(_ terms: (bundled: Float, table: Double), for window: ScalarHistory, marked: Bool) {
        if slots.isEmpty { slots = Array(repeating: 0, count: count * Self.width) }
        let older = window.older | (marked ? Self.mark : 0)
        let slot = slot(older, window.newer)
        slots[slot] = older
        slots[slot + 1] = window.newer
        slots[slot + 2] = UInt64(terms.bundled.bitPattern)
        slots[slot + 3] = terms.table.bitPattern
    }
}

extension SearchLanguageModel {
    /// 直前の文字(history)のあとに語(word)を足したときの，同梱の言語モデル(bundled)の点と可変長の並びのデータの点(どちらも自然対数．重みを掛ける前)．
    /// bundled.logProbability(of:after:countsEnd:) と logProbability(of:after:startsSentence:) に同じ文字を渡したときと同じ値を返す．
    /// 文字ごとの点は直前の数文字だけで決まるので，cache に覚えておいて使い回す
    /// - Parameter word: 足す語．nil なら文の終わり
    /// - Parameter startsSentence: history が文の始まりからの全部か
    public func sequenceScores(of word: String?, after history: ScalarHistory, startsSentence: Bool,
                               bundled: CharacterNGramModel, cache: inout SequenceScoreCache) -> (bundled: Float, table: Float) {
        let capacity = ScalarHistory.capacity
        let longer = max(sequences.order, bundled.order)
        guard longer <= capacity else {
            // 並びが履歴に入りきらない次数のデータは，覚えずにそのまま計算する
            let scalars = history.scalars
            return (bundled.logProbability(of: (word ?? "").unicodeScalars, after: scalars, countsEnd: word == nil),
                    logProbability(of: word, after: scalars, startsSentence: startsSentence))
        }
        // window は，いま見ている文字までの「長い方の次数」字．どちらのデータの点も，この中の文字と，文の始まりに届いているかだけで決まる
        var window = history
        window.keep(last: longer - 1)
        var length = window.count
        var bundledTotal: Float = 0
        var tableTotal = 0.0
        bundled.withBytes { bundledBytes in
            sequences.withBytes { tableBytes in
                for scalar in (word ?? Self.end).unicodeScalars {
                    window.append(scalar)
                    window.keep(last: longer)
                    length = min(length + 1, longer)
                    // 可変長のデータは，並びが次数より短いときだけ，前に文の始まりの印を置く
                    let marked = startsSentence && length < sequences.order
                    if let terms = cache.terms(for: window, marked: marked) {
                        bundledTotal += terms.bundled
                        tableTotal += terms.table
                        continue
                    }
                    let terms = withUnsafeTemporaryAllocation(of: Unicode.Scalar.self, capacity: capacity * 2) { scratch in
                        // 前の半分は文の始まりの印で埋め，後ろの半分に並びを古い順に置く
                        for index in 0..<capacity { scratch.initializeElement(at: index, to: CharacterNGramModel.start) }
                        for index in 0..<length {
                            scratch.initializeElement(at: capacity + index, to: window.scalar(fromEnd: length - 1 - index) ?? CharacterNGramModel.start)
                        }
                        let end = capacity + length
                        let bundledTerm = bundled.term(ofLastIn: UnsafeBufferPointer(rebasing: scratch[(end - bundled.order)..<end]), in: bundledBytes)
                        if marked { scratch[capacity - 1] = Self.start }
                        let first = end - min(sequences.order, length) - (marked ? 1 : 0)
                        let tableTerm = term(ofLastIn: UnsafeBufferPointer(rebasing: scratch[first..<end]), in: tableBytes)
                        return (bundled: bundledTerm, table: tableTerm)
                    }
                    cache.store(terms, for: window, marked: marked)
                    bundledTotal += terms.bundled
                    tableTotal += terms.table
                }
            }
        }
        return (bundledTotal, Float(tableTotal))
    }
}

/// 読みの文脈の点の計算で，読みと読みの範囲ごとに決まるもの(語に依らないもの)を覚えておく．読みが変わったら作り直す．
/// 排他はしないので，複数のスレッドから使うときは持つ側で守る
public struct ReadingContextCache: Sendable {
    /// 読みの範囲 1 つぶん
    struct Span: Sendable {
        /// 読みごとの点．データに無い読み(表記が 1 つしか無い読み)なら nil
        var unseen: Double?
        /// 「種類の 1 字，タブ，読み，タブ」まで進めたキー(表記の出やすさ，特徴が合わないときの点，特徴ごとの点)
        var prior: UInt64 = 0
        var absent: UInt64 = 0
        var feature: UInt64 = 0
        /// 割り方のデータのキーを「S，読み，タブ」まで進めたもの
        var split: UInt64 = 0
        /// データにある特徴の文字列(UTF-8)をつないだものと，それぞれの終わりの位置
        var features: [UInt8] = []
        var ends: [Int] = []
    }

    static let separator = UInt8(ascii: "\t")
    private var reading: [Character] = []
    /// カタカナにした読みの UTF-8 と，文字ごとの始まりの位置(最後に全体の長さ)
    private var bytes: [UInt8] = []
    private var offsets: [Int] = [0]
    private var spans: [Int: Span] = [:]

    public init() {}

    /// この読みの分を使えるようにする．前と違う読みなら作り直す
    mutating func use(_ reading: [Character]) {
        if self.reading != reading {
            bytes.removeAll(keepingCapacity: true)
            offsets.removeAll(keepingCapacity: true)
            spans.removeAll(keepingCapacity: true)
            for character in reading {
                offsets.append(bytes.count)
                for scalar in character.unicodeScalars {
                    let katakana = (0x3041...0x3096).contains(scalar.value) ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
                    UTF8.encode(katakana) { bytes.append($0) }
                }
            }
            offsets.append(bytes.count)
        }
        // 同じ中身の別の配列でも，次からは配列の同一性だけで同じと分かるようにする
        self.reading = reading
    }

    private func katakana(_ range: Range<Int>) -> ArraySlice<UInt8> {
        bytes[offsets[range.lowerBound]..<offsets[range.upperBound]]
    }

    /// 読みの範囲の分．無ければデータ(table)を引いて作る
    mutating func span(_ range: Range<Int>, in table: FingerprintTable, _ raw: UnsafeRawBufferPointer) -> Span {
        let count = reading.count
        let key = range.lowerBound * (count + 1) + range.upperBound
        if let found = spans[key] { return found }
        let ruby = katakana(range)
        func prefix(_ kind: String) -> UInt64 {
            FingerprintTable.key(ruby, after: FingerprintTable.key(FingerprintTable.key(kind.utf8), adding: Self.separator))
        }
        var span = Span()
        span.split = FingerprintTable.key(prefix("S"), adding: Self.separator)
        guard let unseen = table.value(for: prefix("R"), in: raw) else {
            spans[key] = span
            return span
        }
        span.unseen = unseen
        span.prior = FingerprintTable.key(prefix("P"), adding: Self.separator)
        span.absent = FingerprintTable.key(prefix("A"), adding: Self.separator)
        span.feature = FingerprintTable.key(prefix("X"), adding: Self.separator)
        let present = FingerprintTable.key(prefix("F"), adding: Self.separator)
        // データにある特徴だけを残す
        func add(_ name: String, _ part: Range<Int>?) {
            let start = span.features.count
            span.features.append(contentsOf: name.utf8)
            if let part { span.features.append(contentsOf: katakana(part)) }
            if table.value(for: FingerprintTable.key(span.features[start...], after: present), in: raw) == nil {
                span.features.removeSubrange(start...)
            } else {
                span.ends.append(span.features.count)
            }
        }
        let start = range.lowerBound, end = range.upperBound
        let reach = DefaultSettings.readingContextReach
        for length in 1...3 where start >= length { add("l\(length)", (start - length)..<start) }
        for length in 1...3 where end + length <= count { add("r\(length)", end..<(end + length)) }
        if start == 0 { add("l^", nil) }
        if end == count { add("r$", nil) }
        for index in max(0, start - reach - 2)..<max(max(0, start - reach - 2), start - 3) { add("L", index..<(index + 2)) }
        for index in (end + 2)..<max(end + 2, min(count - 1, end + reach + 2)) { add("R", index..<(index + 2)) }
        spans[key] = span
        return span
    }
}
