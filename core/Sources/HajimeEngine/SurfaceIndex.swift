import Foundation
import HajimeConverter
import HajimeDomain

/// 辞書の語を，表記から引く索引(再変換で，確定済みの文字の読みを求めるため)．
///
/// 同梱の辞書の語ごとのファイル(louds/*.loudstxt3)から，漢字を含む語・ひらがなの語・句読点などの記号を集め，表記の順に並べる．
/// 値の低い語は入れない(DefaultSettings.surfaceIndexMinimumValue)．漢字 1 字の語だけは，どの字も読めるように値によらず入れる．
/// カタカナ・英字・数字の続きは読みが字から決まるので入れない(SurfaceReader が 1 語とみなす)．
/// 作るには辞書の本文をすべて読むので，辞書を作るときに一緒に作ってファイルにしておき(DefaultSettings.surfaceIndexFileName)，
/// メモリーに写さずファイルのまま引く．ファイルの無い辞書では使わない(再変換は，OS が読みを教えた文字とかなだけの文字に限る)
struct SurfaceIndex: Sendable {
    /// 1 語．読みはカタカナ
    struct Word: Sendable, Hashable {
        var surface: String
        var reading: String
        var value: Float
        var leftID: UInt16
        var rightID: UInt16
    }

    /// ファイルの中身．どの値もリトルエンディアンで，見出し・品詞の組の一覧・区画の始まりの位置・区画の順に並ぶ．
    /// 見出しは 印・形の版・語の数・品詞の組の数・区画の数・区画の部分のバイト数(4 バイトずつ)．品詞の組は左と右の品詞の番号(2 バイトずつ)．
    /// 区画は blockWords 語ずつで，語は 前の語と同じ表記のバイト数(1)・残りの表記のバイト数(1)・残りの表記・読みのバイト数(1)・読み(1 字 1 バイト)・
    /// 値(1．符号を除いて valueScale 倍したもの)・品詞の組の番号(2)．読みが表記と同じ語は，読みのバイト数を 0 にする．形を変えたら formatVersion を上げる
    let data: Data
    let count: Int
    private let blocks: Int
    private let blockTable: Int
    private let bodyStart: Int

    private static let magic: UInt32 = 0x4953_4a48 // "HJSI"
    private static let formatVersion: UInt32 = 1
    private static let headerBytes = 24
    private static let blockWords = 32
    private static let valueScale: Float = 8
    /// 引く表記の長さの上限(文字数)．これより長い語は入れない
    static let maximumSurface = 16

    init?(data: Data) {
        let parsed: (count: Int, pairs: Int, blocks: Int)? = data.withUnsafeBytes { raw in
            guard raw.count >= Self.headerBytes else { return nil }
            func word(_ index: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self).littleEndian }
            guard word(0) == Self.magic, word(1) == Self.formatVersion else { return nil }
            let (count, pairs, blocks, body) = (Int(word(2)), Int(word(3)), Int(word(4)), Int(word(5)))
            guard blocks == (count + Self.blockWords - 1) / Self.blockWords, raw.count == Self.headerBytes + pairs * 4 + blocks * 4 + body else { return nil }
            var previous = -1
            for block in 0..<blocks {
                let start = Int(raw.loadUnaligned(fromByteOffset: Self.headerBytes + pairs * 4 + block * 4, as: UInt32.self).littleEndian)
                guard start > previous, start < body else { return nil }
                previous = start
            }
            return (count, pairs, blocks)
        }
        guard let parsed else { return nil }
        self.data = data
        count = parsed.count
        blocks = parsed.blocks
        blockTable = Self.headerBytes + parsed.pairs * 4
        bodyStart = blockTable + parsed.blocks * 4
    }

    /// 語を並べて作る．形に入らない語(長すぎる表記・カタカナでない読み)は入れない
    init?(words: [Word]) {
        let entries = Set(words).compactMap { word -> (surface: [UInt8], reading: [UInt8], word: Word)? in
            guard !word.surface.isEmpty, word.surface.count <= Self.maximumSurface, word.surface.utf8.count <= Int(UInt8.max) else { return nil }
            if Self.isReading(word.reading, sameAs: word.surface) { return (Array(word.surface.utf8), [], word) }
            guard let reading = Self.encoded(word.reading) else { return nil }
            return (Array(word.surface.utf8), reading, word)
        }.sorted { lhs, rhs in
            if lhs.surface != rhs.surface { return lhs.surface.lexicographicallyPrecedes(rhs.surface) }
            if lhs.word.value != rhs.word.value { return lhs.word.value > rhs.word.value }
            if lhs.reading != rhs.reading { return lhs.reading.lexicographicallyPrecedes(rhs.reading) }
            return (lhs.word.leftID, lhs.word.rightID) < (rhs.word.leftID, rhs.word.rightID)
        }
        func pair(_ word: Word) -> UInt32 { UInt32(word.leftID) << 16 | UInt32(word.rightID) }
        let pairs = Set(entries.map { pair($0.word) }).sorted()
        guard !entries.isEmpty, pairs.count <= Int(UInt16.max) else { return nil }
        let pairNumbers = Dictionary(uniqueKeysWithValues: pairs.enumerated().map { ($0.element, UInt16($0.offset)) })
        var body: [UInt8] = []
        var starts: [UInt32] = []
        var previous: [UInt8] = []
        for (index, entry) in entries.enumerated() {
            if index.isMultiple(of: Self.blockWords) {
                starts.append(UInt32(body.count))
                previous = []
            }
            let shared = zip(previous, entry.surface).prefix { $0 == $1 }.count
            body.append(UInt8(shared))
            body.append(UInt8(entry.surface.count - shared))
            body += entry.surface[shared...]
            body.append(UInt8(entry.reading.count))
            body += entry.reading
            body.append(UInt8(max(0, min(Float(UInt8.max), (-entry.word.value * Self.valueScale).rounded()))))
            let number = pairNumbers[pair(entry.word)] ?? 0
            body += [UInt8(truncatingIfNeeded: number), UInt8(truncatingIfNeeded: number >> 8)]
            previous = entry.surface
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        for value in [Self.magic, Self.formatVersion, UInt32(entries.count), UInt32(pairs.count), UInt32(starts.count), UInt32(body.count)] { append(value) }
        for pair in pairs {
            append(UInt16(pair >> 16))
            append(UInt16(truncatingIfNeeded: pair))
        }
        starts.forEach { append($0) }
        data.append(contentsOf: body)
        self.init(data: data)
    }

    /// 表記がちょうど surface の語
    func words(surface: String) -> [Word] {
        let key = Array(surface.utf8)
        guard !key.isEmpty, blocks > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            // 最初の語が key より前の，最後の区画から読む(同じ表記の語は区画をまたぐことがある)
            var low = 0
            var high = blocks
            while low < high {
                let middle = (low + high) / 2
                if firstSurface(raw, block: middle).lexicographicallyPrecedes(key) { low = middle + 1 } else { high = middle }
            }
            var result: [Word] = []
            var block = max(low - 1, 0)
            while block < blocks {
                guard scan(raw, block: block, key: key, surface: surface, into: &result) else { break }
                block += 1
            }
            return result
        }
    }

    private func blockRange(_ raw: UnsafeRawBufferPointer, _ block: Int) -> Range<Int> {
        func start(_ index: Int) -> Int { bodyStart + Int(raw.loadUnaligned(fromByteOffset: blockTable + index * 4, as: UInt32.self).littleEndian) }
        return start(block)..<(block + 1 < blocks ? start(block + 1) : raw.count)
    }

    private func firstSurface(_ raw: UnsafeRawBufferPointer, block: Int) -> UnsafeRawBufferPointer.SubSequence {
        let range = blockRange(raw, block)
        guard range.count > 2 else { return raw[range.lowerBound..<range.lowerBound] }
        let start = range.lowerBound + 2
        return raw[start..<min(start + Int(raw[range.lowerBound + 1]), range.upperBound)]
    }

    /// 区画の語を順に読み，表記が key の語を足す．key より後ろの語に着いたら false．壊れた区画はそこで読むのをやめる
    private func scan(_ raw: UnsafeRawBufferPointer, block: Int, key: [UInt8], surface: String, into result: inout [Word]) -> Bool {
        let range = blockRange(raw, block)
        var position = range.lowerBound
        var current: [UInt8] = []
        while position + 2 <= range.upperBound {
            let shared = Int(raw[position]), rest = Int(raw[position + 1])
            position += 2
            guard shared <= current.count, position + rest + 1 <= range.upperBound else { return false }
            current.removeSubrange(shared...)
            current += raw[position..<position + rest]
            position += rest
            let readingBytes = Int(raw[position])
            position += 1
            guard position + readingBytes + 3 <= range.upperBound else { return false }
            if current == key {
                let pair = Self.headerBytes + (Int(raw[position + readingBytes + 1]) | Int(raw[position + readingBytes + 2]) << 8) * 4
                guard pair + 4 <= blockTable else { return false }
                result.append(Word(
                    surface: surface, reading: readingBytes == 0 ? KanaWidth.katakana(from: surface) : Self.decoded(raw[position..<position + readingBytes]),
                    value: -Float(raw[position + readingBytes]) / Self.valueScale,
                    leftID: raw.loadUnaligned(fromByteOffset: pair, as: UInt16.self).littleEndian,
                    rightID: raw.loadUnaligned(fromByteOffset: pair + 2, as: UInt16.self).littleEndian))
            } else if key.lexicographicallyPrecedes(current) {
                return false
            }
            position += readingBytes + 3
        }
        return true
    }

    private static func isReading(_ reading: String, sameAs surface: String) -> Bool { reading == KanaWidth.katakana(from: surface) }

    /// カタカナと長音を 1 字 1 バイトにする．ほかの字があれば nil
    private static func encoded(_ reading: String) -> [UInt8]? {
        let scalars = reading.unicodeScalars
        guard !scalars.isEmpty, scalars.count <= Int(UInt8.max), scalars.allSatisfy({ (0x30a1...0x30f6).contains($0.value) || $0.value == 0x30fc }) else { return nil }
        return scalars.map { UInt8($0.value - 0x30a0) }
    }

    private static func decoded(_ bytes: UnsafeRawBufferPointer.SubSequence) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in bytes { if let scalar = Unicode.Scalar(0x30a0 + UInt32(byte)) { scalars.append(scalar) } }
        return String(scalars)
    }

    // MARK: - 辞書の本文から作る

    /// 索引に入れる語か
    static func accepts(surface: String, reading: String, value: Float) -> Bool {
        guard surface.count <= maximumSurface else { return false }
        if surface.contains(where: isKanji) { return value >= DefaultSettings.surfaceIndexMinimumValue || surface.count == 1 }
        guard value >= DefaultSettings.surfaceIndexMinimumValue, isReading(reading, sameAs: surface) else { return false }
        return surface.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30fc }
            || (surface.count == 1 && SurfaceReader.symbols.contains(surface))
    }

    static func isKanji(_ character: Character) -> Bool {
        character == "々" || character == "〆" || character == "ヶ" || character.unicodeScalars.contains(where: \.properties.isIdeographic)
    }

    /// 辞書のディレクトリ(louds/ を持つ)から作る．ファイルが読めなければ nil
    static func build(dictionaryDirectory: URL) -> SurfaceIndex? {
        let louds = dictionaryDirectory.appendingPathComponent("louds", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: louds.path) else { return nil }
        let files = names.filter { $0.hasSuffix(".loudstxt3") }.sorted().map { louds.appendingPathComponent($0, isDirectory: false) }
        return SurfaceIndex(words: ConcurrentWork.map(files) { words(contentsOf: $0) }.flatMap(\.self))
    }

    /// 自作のエンジンの辞書(HJCD)の語から作る．語の値は辞書のコストの符号を変えたもの(azooKey の形の辞書の値と同じ目盛り)
    static func build(dictionary: ConverterDictionary) -> SurfaceIndex? {
        var result: [Word] = []
        dictionary.withView { view in
            view.forEachReading { units, index in
                let reading = String(decoding: units, as: UTF16.self)
                for entry in view.entries(ofReading: index) {
                    let value = -view.cost(entry)
                    let surface = view.surface(entry)
                    guard accepts(surface: surface, reading: reading, value: value) else { continue }
                    result.append(Word(surface: surface, reading: reading, value: value, leftID: UInt16(clamping: view.leftClass(entry)),
                                       rightID: UInt16(clamping: view.rightClass(entry))))
                }
            }
        }
        return SurfaceIndex(words: result)
    }

    private static func words(contentsOf url: URL) -> [Word] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return data.withUnsafeBytes { raw in
            var result: [Word] = []
            DictionaryText.forEachSection(of: raw) { section in
                DictionaryText.forEachWord(in: section) { reading, surface, row in
                    // 値の低い語(ほとんどの語)は，文字列にする前に除く(漢字 1 字の語は UTF-8 で 4 バイトまで)
                    guard row.value >= DefaultSettings.surfaceIndexMinimumValue || surface.count <= 4 else { return }
                    let reading = String(decoding: reading, as: UTF8.self)
                    let surface = surface.isEmpty ? reading : String(decoding: surface, as: UTF8.self)
                    guard accepts(surface: surface, reading: reading, value: row.value) else { return }
                    result.append(Word(surface: surface, reading: reading, value: row.value, leftID: row.leftID, rightID: row.rightID))
                }
            }
            return result
        }
    }
}

/// 辞書の本文のファイル(loudstxt3)の読み方．先頭は区画の数(UInt16)と区画ごとの開始位置(UInt32)，区画は 語の数(UInt16)・語ごとの 10 バイト
/// (左・右・中の品詞の番号と値)・「読み・表記・表記…」をタブで区切った文字列(表記が空なら読みと同じ)
enum DictionaryText {
    static func forEachSection(of raw: UnsafeRawBufferPointer, _ body: (UnsafeRawBufferPointer) -> Void) {
        guard raw.count >= 2 else { return }
        let sections = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt16.self).littleEndian)
        guard sections <= (raw.count - 2) / 4 else { return }
        for index in 0..<sections {
            let start = Int(raw.loadUnaligned(fromByteOffset: 2 + index * 4, as: UInt32.self).littleEndian)
            let end = index == sections - 1 ? raw.count : Int(raw.loadUnaligned(fromByteOffset: 2 + (index + 1) * 4, as: UInt32.self).littleEndian)
            guard start >= 2 + sections * 4, start + 2 <= end, end <= raw.count else { continue }
            body(UnsafeRawBufferPointer(rebasing: raw[start..<end]))
        }
    }

    static func forEachWord(in section: UnsafeRawBufferPointer,
                            _ body: (_ reading: Slice<UnsafeRawBufferPointer>, _ surface: Slice<UnsafeRawBufferPointer>, _ row: (leftID: UInt16, rightID: UInt16, value: Float)) -> Void) {
        let count = Int(section.loadUnaligned(fromByteOffset: 0, as: UInt16.self).littleEndian)
        let textStart = 2 + count * 10
        guard count > 0, textStart <= section.count else { return }
        let fields = section[textStart...].split(separator: 0x09, omittingEmptySubsequences: false)
        // タブの数が語の数と合わない区画は使わない
        guard fields.count == count + 1 else { return }
        for row in 0..<count {
            let base = 2 + row * 10
            body(fields[0], fields[row + 1], (
                section.loadUnaligned(fromByteOffset: base, as: UInt16.self).littleEndian,
                section.loadUnaligned(fromByteOffset: base + 2, as: UInt16.self).littleEndian,
                Float(bitPattern: section.loadUnaligned(fromByteOffset: base + 6, as: UInt32.self).littleEndian)))
        }
    }
}

/// 辞書と一緒に配る索引のファイル(DefaultSettings.surfaceIndexFileName)を作る(辞書を作る道具が使う)
public enum SurfaceIndexFile {
    public enum WriteError: Error {
        case unreadableDictionary
    }

    /// 自作のエンジンの辞書(HJCD)から作って書く
    /// - Returns: 索引の語の数とバイト数
    public static func write(converterDictionary file: URL, to output: URL) throws -> (words: Int, bytes: Int) {
        guard let dictionary = try? ConverterDictionary(contentsOf: file), let index = SurfaceIndex.build(dictionary: dictionary) else {
            throw WriteError.unreadableDictionary
        }
        try index.data.write(to: output, options: .atomic)
        return (index.count, index.data.count)
    }

    /// 辞書のディレクトリ(louds/ を持つ)の本文から作って書く．同じ辞書からは同じ中身になる
    /// - Returns: 索引の語の数とバイト数
    public static func write(dictionaryDirectory: URL, to file: URL) throws -> (words: Int, bytes: Int) {
        guard let index = SurfaceIndex.build(dictionaryDirectory: dictionaryDirectory) else { throw WriteError.unreadableDictionary }
        try index.data.write(to: file, options: .atomic)
        return (index.count, index.data.count)
    }
}
