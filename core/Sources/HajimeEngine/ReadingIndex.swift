import Foundation
import HajimeDomain
import KanaKanjiConverterModuleWithDefaultDictionary

/// 辞書の語を，読みの前方一致で引く索引(履歴が無くても，打った読みの続きの語を予測するため)．
///
/// 同梱の辞書(azooKey の形式)の語ごとのファイル(louds/*.loudstxt3)から，読みの長さと値(コスト)で絞り，語として言い切れない活用の形(azooKey の予測変換と同じ判定 DicdataStore.isUsableForPrediction)を除いた語を集め，
/// 読みの順に並べて 1 本の配列にする．読みは辞書と同じカタカナで持つ．引くときは 2 分探索で範囲を決め，その範囲から値の高い順に取る．
/// 作るのに数秒かかるので，起動のあとで裏で作る(ReadingIndexBox)．作り終えるまでは使わない
struct ReadingIndex: Sendable {
    /// 索引の 1 語．読みと表記は blob の中の位置で持つ(語ごとに文字列を作らず，メモリを抑える)
    struct Slot: Sendable {
        var start: UInt32
        var readingBytes: UInt16
        var wordBytes: UInt16
        var readingCount: UInt8
        var value: Float
        var leftID: UInt16
        var rightID: UInt16
        var middleID: UInt16
    }

    /// 引いた 1 語
    struct Match: Sendable, Equatable {
        /// カタカナの読み
        var reading: String
        var word: String
        /// 辞書の値(対数．高いほどよく使う)
        var value: Double
        var leftID: Int
        var rightID: Int
        var middleID: Int
    }

    /// 索引に入れる語の条件
    struct Limits: Sendable, Equatable {
        var minimumReading: Int
        var maximumReading: Int
        var minimumValue: Float

        static let standard = Limits(minimumReading: DefaultSettings.predictionIndexMinimumReading,
                                     maximumReading: DefaultSettings.predictionIndexMaximumReading,
                                     minimumValue: DefaultSettings.predictionIndexMinimumValue)
    }

    private let blob: [UInt8]
    private let slots: [Slot]

    var count: Int { slots.count }
    /// 索引が持つバイト数の目安(測るため)
    var byteCount: Int { blob.count + slots.count * MemoryLayout<Slot>.stride }

    private init(blob: [UInt8], slots: [Slot]) {
        self.blob = blob
        self.slots = slots
    }

    /// 辞書のディレクトリ(louds/ を持つ)から作る．ファイルが読めなければ nil
    static func build(dictionaryDirectory: URL, limits: Limits = .standard) -> ReadingIndex? {
        let louds = dictionaryDirectory.appendingPathComponent("louds", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: louds.path) else { return nil }
        let files = names.filter { $0.hasSuffix(".loudstxt3") }.sorted().map { louds.appendingPathComponent($0, isDirectory: false) }
        guard !files.isEmpty else { return nil }
        let parts = ConcurrentWork.map(files) { Part(contentsOf: $0, limits: limits) }
        return merged(parts)
    }

    /// 1 つのファイルから集めた語
    struct Part: Sendable {
        var blob: [UInt8] = []
        var slots: [Slot] = []

        init() {}

        init(contentsOf url: URL, limits: Limits) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
            data.withUnsafeBytes { raw in append(raw, limits: limits) }
        }

        /// loudstxt3 のファイル 1 つ．先頭は区画の数(UInt16)と区画ごとの開始位置(UInt32)，区画は 語の数(UInt16)・語ごとの 10 バイト
        /// (左・右・中の品詞の番号と値)・「読み・表記・表記…」をタブで区切った文字列
        mutating func append(_ raw: UnsafeRawBufferPointer, limits: Limits) {
            guard raw.count >= 2 else { return }
            let sections = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt16.self).littleEndian)
            guard sections <= (raw.count - 2) / 4 else { return }
            let headerEnd = 2 + sections * 4
            for index in 0..<sections {
                let start = Int(raw.loadUnaligned(fromByteOffset: 2 + index * 4, as: UInt32.self).littleEndian)
                let end = index == sections - 1 ? raw.count : Int(raw.loadUnaligned(fromByteOffset: 2 + (index + 1) * 4, as: UInt32.self).littleEndian)
                guard start >= headerEnd, start + 2 <= end, end <= raw.count else { continue }
                appendSection(UnsafeRawBufferPointer(rebasing: raw[start..<end]), limits: limits)
            }
        }

        /// 読みの文字数．String の count と同じ値．
        /// ひらがな・カタカナ・ASCII の文字だけの読みは，どの字も前後の字とつながらず 1 字ずつ数えられるので，バイト列から直接数える
        /// (辞書を読み込むたびに数万の区画の読みを String に直して数えると，起動が遅くなる)．それ以外の字があれば String で数える
        static func characterCount(of bytes: UnsafeBufferPointer<UInt8>) -> Int {
            var count = 0
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte >= 0x20, byte < 0x7f {
                    index += 1
                } else if byte == 0xe3, index + 2 < bytes.count, bytes[index + 1] & 0xc0 == 0x80, bytes[index + 2] & 0xc0 == 0x80,
                          Self.isStandaloneKana(0x3000 | (UInt32(bytes[index + 1] & 0x3f) << 6) | UInt32(bytes[index + 2] & 0x3f)) {
                    index += 3
                } else {
                    return String(decoding: bytes, as: UTF8.self).count
                }
                count += 1
            }
            return count
        }

        /// ひらがな(゙゚ を除く)と，カタカナと長音．前後の字とつながって 1 つの文字になることがない
        private static func isStandaloneKana(_ scalar: UInt32) -> Bool {
            (0x3041...0x3096).contains(scalar) || (0x30a1...0x30fa).contains(scalar) || scalar == 0x30fc
        }

        private mutating func appendSection(_ section: UnsafeRawBufferPointer, limits: Limits) {
            let count = Int(section.loadUnaligned(fromByteOffset: 0, as: UInt16.self).littleEndian)
            let textStart = 2 + count * 10
            guard count > 0, textStart <= section.count else { return }
            let bytes = section.bindMemory(to: UInt8.self)
            // タブで区切った最初が読み，あとが語ごとの表記(空なら読みと同じ)．タブの数が語の数と合わない区画は使わない
            guard bytes[textStart...].reduce(0, { $0 + ($1 == 0x09 ? 1 : 0) }) == count else { return }
            func fieldEnd(from start: Int) -> Int {
                var end = start
                while end < bytes.count, bytes[end] != 0x09 { end += 1 }
                return end
            }
            let reading = textStart..<fieldEnd(from: textStart)
            let readingCount = Self.characterCount(of: UnsafeBufferPointer(rebasing: bytes[reading]))
            guard readingCount >= limits.minimumReading, readingCount <= limits.maximumReading, readingCount <= Int(UInt8.max) else { return }
            var wordStart = reading.upperBound + 1
            for row in 0..<count {
                let wordEnd = fieldEnd(from: wordStart)
                let word = wordStart == wordEnd ? reading : wordStart..<wordEnd
                wordStart = wordEnd + 1
                let value = Float(bitPattern: section.loadUnaligned(fromByteOffset: 2 + row * 10 + 6, as: UInt32.self).littleEndian)
                let rightID = section.loadUnaligned(fromByteOffset: 2 + row * 10 + 2, as: UInt16.self).littleEndian
                guard value >= limits.minimumValue, DicdataStore.isUsableForPrediction(rightID: Int(rightID)) else { continue }
                guard word.count <= Int(UInt16.max), blob.count + reading.count + word.count < Int(UInt32.max) else { continue }
                slots.append(Slot(
                    start: UInt32(blob.count), readingBytes: UInt16(reading.count), wordBytes: UInt16(word.count), readingCount: UInt8(readingCount),
                    value: value,
                    leftID: section.loadUnaligned(fromByteOffset: 2 + row * 10, as: UInt16.self).littleEndian,
                    rightID: rightID,
                    middleID: section.loadUnaligned(fromByteOffset: 2 + row * 10 + 4, as: UInt16.self).littleEndian))
                blob.append(contentsOf: bytes[reading])
                blob.append(contentsOf: bytes[word])
            }
        }
    }

    /// 集めた語を 1 本にまとめ，読みの順に並べる．同じ読みと表記の語は，値の高いほうだけ残す
    static func merged(_ parts: [Part]) -> ReadingIndex {
        var blob: [UInt8] = []
        blob.reserveCapacity(parts.reduce(0) { $0 + $1.blob.count })
        var slots: [Slot] = []
        slots.reserveCapacity(parts.reduce(0) { $0 + $1.slots.count })
        for part in parts {
            let base = UInt32(blob.count)
            blob.append(contentsOf: part.blob)
            for var slot in part.slots {
                slot.start += base
                slots.append(slot)
            }
        }
        let ordered = blob.withUnsafeBufferPointer { bytes -> [Slot] in
            slots.sorted { lhs, rhs in
                let order = compare(bytes, lhs, rhs)
                return order == 0 ? lhs.value > rhs.value : order < 0
            }
        }
        var unique: [Slot] = []
        unique.reserveCapacity(ordered.count)
        blob.withUnsafeBufferPointer { bytes in
            for slot in ordered {
                if let last = unique.last, compare(bytes, last, slot) == 0 { continue }
                unique.append(slot)
            }
        }
        return ReadingIndex(blob: blob, slots: unique)
    }

    /// 読み，続いて表記の順に比べる(同じなら 0)
    private static func compare(_ bytes: UnsafeBufferPointer<UInt8>, _ lhs: Slot, _ rhs: Slot) -> Int {
        let left = bytes[Int(lhs.start)..<Int(lhs.start) + Int(lhs.readingBytes)]
        let right = bytes[Int(rhs.start)..<Int(rhs.start) + Int(rhs.readingBytes)]
        if left.lexicographicallyPrecedes(right) { return -1 }
        if right.lexicographicallyPrecedes(left) { return 1 }
        let leftWord = bytes[Int(lhs.start) + Int(lhs.readingBytes)..<Int(lhs.start) + Int(lhs.readingBytes) + Int(lhs.wordBytes)]
        let rightWord = bytes[Int(rhs.start) + Int(rhs.readingBytes)..<Int(rhs.start) + Int(rhs.readingBytes) + Int(rhs.wordBytes)]
        if leftWord.lexicographicallyPrecedes(rightWord) { return -1 }
        if rightWord.lexicographicallyPrecedes(leftWord) { return 1 }
        return 0
    }

    /// カタカナの読み prefix で始まり，prefix より長い読みの語のうち，順位の点(値から，補う読みの長さのぶんを引いたもの)が高い順に limit 語を返す．
    /// - Parameters:
    ///   - lengthPenalty: 補う読み 1 文字あたりに引く点
    ///   - minimumScore: これより順位の点が低い語は返さない
    func matches(prefix: String, limit: Int, lengthPenalty: Double, minimumScore: Double) -> [Match] {
        let key = Array(prefix.utf8)
        guard !key.isEmpty, limit > 0 else { return [] }
        let prefixCount = prefix.count
        return blob.withUnsafeBufferPointer { bytes in
            // key 以上で最初の語
            var low = 0
            var high = slots.count
            while low < high {
                let middle = (low + high) / 2
                let slot = slots[middle]
                let reading = bytes[Int(slot.start)..<Int(slot.start) + Int(slot.readingBytes)]
                if reading.lexicographicallyPrecedes(key) { low = middle + 1 } else { high = middle }
            }
            var best: [(score: Double, index: Int)] = []
            var position = low
            while position < slots.count {
                let slot = slots[position]
                guard Int(slot.readingBytes) >= key.count,
                      bytes[Int(slot.start)..<Int(slot.start) + key.count].elementsEqual(key) else { break }
                position += 1
                guard Int(slot.readingCount) > prefixCount else { continue }
                let score = Double(slot.value) - lengthPenalty * Double(Int(slot.readingCount) - prefixCount)
                guard score >= minimumScore else { continue }
                if best.count == limit, let worst = best.last, score <= worst.score { continue }
                let insertion = best.firstIndex { $0.score < score } ?? best.count
                best.insert((score, position - 1), at: insertion)
                if best.count > limit { best.removeLast() }
            }
            return best.map { entry in
                let slot = slots[entry.index]
                let start = Int(slot.start)
                let readingEnd = start + Int(slot.readingBytes)
                return Match(reading: String(decoding: bytes[start..<readingEnd], as: UTF8.self),
                             word: String(decoding: bytes[readingEnd..<readingEnd + Int(slot.wordBytes)], as: UTF8.self),
                             value: Double(slot.value), leftID: Int(slot.leftID), rightID: Int(slot.rightID), middleID: Int(slot.middleID))
            }
        }
    }
}

/// 裏で作った索引の入れ物．作り終えるまでは nil．変換用のスレッドと打鍵のスレッドから読む
final class ReadingIndexBox: @unchecked Sendable {
    private let lock = NSLock()
    private var index: ReadingIndex?
    private let group = DispatchGroup()

    var current: ReadingIndex? {
        lock.lock()
        defer { lock.unlock() }
        return index
    }

    /// 作り始める(wait が待つ相手を決める)
    func beginBuilding() { group.enter() }

    /// 作り終えた(作れなければ nil)
    func finishBuilding(_ value: ReadingIndex?) {
        lock.lock()
        index = value
        lock.unlock()
        group.leave()
    }

    /// 作り終えるまで待つ．作っていなければすぐ戻る
    func wait() { group.wait() }
}
