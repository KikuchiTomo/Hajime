import Foundation
import HajimeConverter
import HajimeDomain

/// 辞書の語を，読みの前方一致で引く索引(履歴が無くても，打った読みの続きの語を予測するため)．
///
/// 同梱の辞書(azooKey の形式)の語ごとのファイル(louds/*.loudstxt3)から，読みの長さと値(コスト)で絞り，語として言い切れない活用の形(PartOfSpeechMarks.isUsableForPrediction)を除いた語を集め，
/// 読みの順に並べる．読みは辞書と同じカタカナで持つ．引くときは 2 分探索で範囲を決め，その範囲から値の高い順に取る．
/// 作るには辞書の本文をすべて読む(数百 MB)ので，辞書を作るときに一緒に作ってファイルにしておき(DefaultSettings.readingIndexFileName)，
/// 起動のときはメモリーに写さずファイルのまま引く．ファイルの無い辞書では，起動のあとで裏で作る(ReadingIndexBox)．用意できるまでは使わない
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

    /// ファイルの中身．どの値もリトルエンディアンで，見出し(headerBytes)・語の欄(slotBytes ずつ)・読みと表記の文字列の順に並ぶ．
    /// 見出しは 印・形の版・Limits の 3 つの値・語の数・文字列のバイト数(4 バイトずつ)．形か，入れる語の決め方(Part)を変えたら formatVersion を上げる
    let data: Data
    let count: Int
    private let textStart: Int
    private let textBytes: Int

    private static let magic: UInt32 = 0x4952_4a48 // "HJRI"
    private static let formatVersion: UInt32 = 1
    private static let headerBytes = 28
    private static let slotBytes = 20

    /// 索引が持つバイト数(測るため)
    var byteCount: Int { data.count }

    /// 作った索引(またはそのファイル)の中身から作る．形・版・語の条件が合わないか，位置が範囲の外を指すときは nil
    init?(data: Data, limits: Limits = .standard) {
        let parsed: (count: Int, textBytes: Int)? = data.withUnsafeBytes { raw in
            guard raw.count >= Self.headerBytes else { return nil }
            func word(_ index: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self).littleEndian }
            guard word(0) == Self.magic, word(1) == Self.formatVersion, word(2) == UInt32(clamping: limits.minimumReading),
                  word(3) == UInt32(clamping: limits.maximumReading), word(4) == limits.minimumValue.bitPattern else { return nil }
            let (count, textBytes) = (Int(word(5)), Int(word(6)))
            guard raw.count == Self.headerBytes + count * Self.slotBytes + textBytes else { return nil }
            for index in 0..<count {
                let slot = Self.slot(raw, index)
                guard Int(slot.start) + Int(slot.readingBytes) + Int(slot.wordBytes) <= textBytes else { return nil }
            }
            return (count, textBytes)
        }
        guard let parsed else { return nil }
        self.data = data
        count = parsed.count
        textBytes = parsed.textBytes
        textStart = Self.headerBytes + parsed.count * Self.slotBytes
    }

    private init(blob: [UInt8], slots: [Slot], limits: Limits) {
        var data = Data(capacity: Self.headerBytes + slots.count * Self.slotBytes + blob.count)
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        for value in [Self.magic, Self.formatVersion, UInt32(clamping: limits.minimumReading), UInt32(clamping: limits.maximumReading),
                      limits.minimumValue.bitPattern, UInt32(slots.count), UInt32(blob.count)] { append(value) }
        for slot in slots {
            append(slot.start)
            append(slot.readingBytes)
            append(slot.wordBytes)
            append(slot.value.bitPattern)
            append(slot.leftID)
            append(slot.rightID)
            append(slot.middleID)
            append(slot.readingCount)
            append(UInt8(0))
        }
        data.append(contentsOf: blob)
        self.data = data
        count = slots.count
        textBytes = blob.count
        textStart = Self.headerBytes + slots.count * Self.slotBytes
    }

    private static func slot(_ raw: UnsafeRawBufferPointer, _ index: Int) -> Slot {
        let base = headerBytes + index * slotBytes
        func value<T: FixedWidthInteger>(_ offset: Int, _ type: T.Type) -> T { raw.loadUnaligned(fromByteOffset: base + offset, as: type).littleEndian }
        return Slot(start: value(0, UInt32.self), readingBytes: value(4, UInt16.self), wordBytes: value(6, UInt16.self), readingCount: value(18, UInt8.self),
                    value: Float(bitPattern: value(8, UInt32.self)), leftID: value(12, UInt16.self), rightID: value(14, UInt16.self), middleID: value(16, UInt16.self))
    }

    /// 辞書と一緒に作った索引のファイル(file)があれば，メモリーに写さずファイルのまま引く．無いか，形や条件が合わなければ，辞書の本文から作る
    static func load(file: URL?, dictionaryDirectory: URL, limits: Limits = .standard) -> ReadingIndex? {
        if let file, let data = try? Data(contentsOf: file, options: LanguageModelFile.readingOptions), let index = ReadingIndex(data: data, limits: limits) {
            return index
        }
        return build(dictionaryDirectory: dictionaryDirectory, limits: limits)
    }

    /// 辞書のディレクトリ(louds/ を持つ)から作る．ファイルが読めなければ nil
    static func build(dictionaryDirectory: URL, limits: Limits = .standard) -> ReadingIndex? {
        let louds = dictionaryDirectory.appendingPathComponent("louds", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: louds.path) else { return nil }
        let files = names.filter { $0.hasSuffix(".loudstxt3") }.sorted().map { louds.appendingPathComponent($0, isDirectory: false) }
        guard !files.isEmpty else { return nil }
        let parts = ConcurrentWork.map(files) { Part(contentsOf: $0, limits: limits) }
        return merged(parts, limits: limits)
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
                guard value >= limits.minimumValue, PartOfSpeechMarks.azooKey.isUsableForPrediction(rightClass: Int(rightID)) else { continue }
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
    static func merged(_ parts: [Part], limits: Limits = .standard) -> ReadingIndex {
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
        return ReadingIndex(blob: blob, slots: unique, limits: limits)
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
        return data.withUnsafeBytes { raw in
            let bytes = UnsafeRawBufferPointer(rebasing: raw[textStart..<textStart + textBytes])
            // key 以上で最初の語
            var low = 0
            var high = count
            while low < high {
                let middle = (low + high) / 2
                let slot = Self.slot(raw, middle)
                let reading = bytes[Int(slot.start)..<Int(slot.start) + Int(slot.readingBytes)]
                if reading.lexicographicallyPrecedes(key) { low = middle + 1 } else { high = middle }
            }
            var best: [(score: Double, index: Int)] = []
            var position = low
            while position < count {
                let slot = Self.slot(raw, position)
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
                let slot = Self.slot(raw, entry.index)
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

/// 辞書と一緒に配る索引のファイル(DefaultSettings.readingIndexFileName)を作る(辞書を作る道具が使う)
extension ReadingIndex {
    /// 自作のエンジンの辞書(HJCD)の語から作る．語の値は辞書のコストの符号を変えたもの(azooKey の形の辞書の値と同じ目盛り)．
    /// 予測の終わりになれる語かは，その辞書の品詞の表で決める
    static func build(dictionary: ConverterDictionary, marks: PartOfSpeechMarks, limits: Limits = .standard) -> ReadingIndex {
        var part = Part()
        dictionary.withView { view in
            view.forEachReading { units, index in
                let reading = String(decoding: units, as: UTF16.self)
                let readingCount = reading.count
                guard readingCount >= limits.minimumReading, readingCount <= limits.maximumReading, readingCount <= Int(UInt8.max) else { return }
                let readingBytes = Array(reading.utf8)
                for entry in view.entries(ofReading: index) {
                    let value = -view.cost(entry)
                    let rightClass = view.rightClass(entry)
                    guard value >= limits.minimumValue, marks.isUsableForPrediction(rightClass: rightClass) else { continue }
                    let wordBytes = Array(view.surface(entry).utf8)
                    guard wordBytes.count <= Int(UInt16.max), readingBytes.count <= Int(UInt16.max),
                          part.blob.count + readingBytes.count + wordBytes.count < Int(UInt32.max) else { continue }
                    part.slots.append(Slot(
                        start: UInt32(part.blob.count), readingBytes: UInt16(readingBytes.count), wordBytes: UInt16(wordBytes.count),
                        readingCount: UInt8(readingCount), value: value, leftID: UInt16(clamping: view.leftClass(entry)),
                        rightID: UInt16(clamping: rightClass), middleID: UInt16(clamping: view.meaning(entry))))
                    part.blob.append(contentsOf: readingBytes)
                    part.blob.append(contentsOf: wordBytes)
                }
            }
        }
        return merged([part], limits: limits)
    }

}

public enum ReadingIndexFile {
    public enum WriteError: Error {
        case unreadableDictionary
    }

    /// 自作のエンジンの辞書(HJCD)から索引を作って書く．品詞の表は辞書に入れたもの(無ければ辞書 0.6.2 の番号)
    /// - Returns: 索引の語の数とバイト数
    public static func write(converterDictionary file: URL, to output: URL) throws -> (words: Int, bytes: Int) {
        guard let dictionary = try? ConverterDictionary(contentsOf: file) else { throw WriteError.unreadableDictionary }
        let classes = (try? dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) }) ?? nil
        let index = ReadingIndex.build(dictionary: dictionary, marks: PartOfSpeechMarks(table: classes ?? .azooKey))
        guard index.count > 0 else { throw WriteError.unreadableDictionary }
        try index.data.write(to: output, options: .atomic)
        return (index.count, index.byteCount)
    }

    /// 辞書のディレクトリ(louds/ を持つ)の本文から，アプリが起動のあとで作るものと同じ索引を作って書く．同じ辞書からは同じ中身になる
    /// - Returns: 索引の語の数とバイト数
    public static func write(dictionaryDirectory: URL, to file: URL) throws -> (words: Int, bytes: Int) {
        guard let index = ReadingIndex.build(dictionaryDirectory: dictionaryDirectory), index.count > 0 else { throw WriteError.unreadableDictionary }
        try index.data.write(to: file, options: .atomic)
        return (index.count, index.byteCount)
    }
}
