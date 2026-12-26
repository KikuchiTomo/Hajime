import Foundation

/// 自作のかな漢字変換のエンジンが読む辞書(HJCD)．ファイルを写像して読むだけにし，エンジン全体で 1 つの写しを使う(変換器ごとに持たない)．
///
/// 形(リトルエンディアン．各節は 4 バイトの境から．作る道具は research/engine/build_hjcd.py):
/// - "HJCD0001"，続いて UInt32 × 8: 読みの数 R，語の数 E，読みの字の数 C，表記のバイト数 S，品詞の数 P，意味の番号の数 M，読みの長さの上限，予備
/// - 読みの始まり [R + 1] UInt32 / 読みの字 [C] UInt16(カタカナの UTF-16．読みは昇順で，同じ読みは 1 つ)
/// - 語の始まり [R + 1] UInt32 / 語 [E] × 16 バイト(左の品詞 UInt16，右の品詞 UInt16，意味の番号 UInt16，表記のバイト数 UInt16，コスト Float32，表記の位置 UInt32)
/// - 表記 [S] UTF-8 / 品詞の接続のコスト [P × P] Float32([前の語の右][次の語の左]) / 意味の接続のコスト [M × M] Float32
/// コストはどれも小さいほど良い
public struct ConverterDictionary: Sendable {
    public enum LoadError: Error, Equatable {
        /// ファイルを読めない
        case unreadable
        /// 形が合わない
        case invalid
    }

    let data: Data
    let layout: Layout

    /// 節の位置(バイト)と数
    struct Layout: Sendable {
        var readingCount: Int
        var entryCount: Int
        var classCount: Int
        var meaningCount: Int
        var maximumReadingLength: Int
        var readingStarts: Int
        var readingChars: Int
        var entryStarts: Int
        var entries: Int
        var surfaces: Int
        var connections: Int
        var meanings: Int
    }

    public init(contentsOf url: URL) throws(LoadError) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { throw .unreadable }
        try self.init(data: data)
    }

    public init(data: Data) throws(LoadError) {
        guard data.count >= 40, data.prefix(8) == Data("HJCD0001".utf8) else { throw .invalid }
        let header = data.withUnsafeBytes { raw in (0..<8).map { Int(raw.loadUnaligned(fromByteOffset: 8 + $0 * 4, as: UInt32.self).littleEndian) } }
        func aligned(_ value: Int) -> Int { (value + 3) & ~3 }
        let (readings, entries, chars, surfaceBytes, classes, meanings) = (header[0], header[1], header[2], header[3], header[4], header[5])
        var offset = 40
        let readingStarts = offset
        offset += (readings + 1) * 4
        let readingChars = offset
        offset = aligned(offset + chars * 2)
        let entryStarts = offset
        offset += (readings + 1) * 4
        let entryTable = offset
        offset += entries * 16
        let surfaces = offset
        offset = aligned(offset + surfaceBytes)
        let connections = offset
        offset += classes * classes * 4
        let meaningTable = offset
        offset += meanings * meanings * 4
        guard offset <= data.count else { throw .invalid }
        self.data = data
        self.layout = Layout(readingCount: readings, entryCount: entries, classCount: classes, meaningCount: meanings, maximumReadingLength: header[6],
                             readingStarts: readingStarts, readingChars: readingChars, entryStarts: entryStarts, entries: entryTable,
                             surfaces: surfaces, connections: connections, meanings: meaningTable)
    }

    /// 品詞の数(接続のコストの表の大きさ)
    public var classCount: Int { layout.classCount }

    /// 辞書を読む間だけ使う見方．写像したバイト列への生の参照を持つので，closure の外に持ち出さない
    public func withView<Result>(_ body: (View) throws -> Result) rethrows -> Result {
        try data.withUnsafeBytes { raw in try body(View(raw: raw, layout: layout)) }
    }

    /// 辞書の語 1 つ
    public struct Entry: Sendable, Equatable {
        public let leftClass: Int
        public let rightClass: Int
        public let meaning: Int
        public let cost: Float
        public let surface: String
    }

    public struct View {
        let raw: UnsafeRawBufferPointer
        let layout: Layout

        private func u32(_ offset: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian) }
        private func u16(_ offset: Int) -> UInt16 { raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian }

        func readingRange(_ index: Int) -> Range<Int> { u32(layout.readingStarts + index * 4)..<u32(layout.readingStarts + (index + 1) * 4) }
        func readingLength(_ index: Int) -> Int { readingRange(index).count }
        func readingChar(_ index: Int, at position: Int) -> UInt16 { u16(layout.readingChars + (readingRange(index).lowerBound + position) * 2) }

        /// 読みの番号の語の番号の範囲(コストの小さい順)
        public func entries(ofReading index: Int) -> Range<Int> { u32(layout.entryStarts + index * 4)..<u32(layout.entryStarts + (index + 1) * 4) }

        public func leftClass(_ entry: Int) -> Int { Int(u16(layout.entries + entry * 16)) }
        public func rightClass(_ entry: Int) -> Int { Int(u16(layout.entries + entry * 16 + 2)) }
        public func meaning(_ entry: Int) -> Int { Int(u16(layout.entries + entry * 16 + 4)) }
        public func cost(_ entry: Int) -> Float {
            Float(bitPattern: raw.loadUnaligned(fromByteOffset: layout.entries + entry * 16 + 8, as: UInt32.self).littleEndian)
        }
        public func surface(_ entry: Int) -> String {
            let length = Int(u16(layout.entries + entry * 16 + 6))
            let start = layout.surfaces + u32(layout.entries + entry * 16 + 12)
            return String(decoding: UnsafeRawBufferPointer(rebasing: raw[start..<(start + length)]), as: UTF8.self)
        }
        public func entry(_ index: Int) -> Entry {
            Entry(leftClass: leftClass(index), rightClass: rightClass(index), meaning: meaning(index), cost: cost(index), surface: surface(index))
        }

        /// 品詞の接続のコスト(前の語の右の品詞 → 次の語の左の品詞)．表の外の番号は大きいコスト
        public func connectionCost(_ right: Int, _ left: Int) -> Float {
            guard right < layout.classCount, left < layout.classCount else { return ConverterDictionary.missingConnectionCost }
            return Float(bitPattern: raw.loadUnaligned(fromByteOffset: layout.connections + (right * layout.classCount + left) * 4, as: UInt32.self).littleEndian)
        }

        /// 文節どうしの意味のつながりのコスト(前の文節の意味の番号 → 次の文節の意味の番号)．どちらかが意味なしか表の外なら 0
        public func meaningCost(_ former: Int, _ latter: Int, noMeaning: Int) -> Float {
            guard former != noMeaning, latter != noMeaning, former >= 0, latter >= 0, former < layout.meaningCount, latter < layout.meaningCount else { return 0 }
            return Float(bitPattern: raw.loadUnaligned(fromByteOffset: layout.meanings + (former * layout.meaningCount + latter) * 4, as: UInt32.self).littleEndian)
        }

        /// 読み(カタカナの UTF-16)の start から始まり，辞書の読みとちょうど一致するものを短い順に返す(長さ，読みの番号)
        public func prefixMatches(_ input: [UInt16], from start: Int) -> [(length: Int, reading: Int)] {
            var found: [(length: Int, reading: Int)] = []
            var low = 0
            var high = layout.readingCount
            var length = 0
            while start + length < input.count, length < layout.maximumReadingLength, low < high {
                let character = input[start + length]
                length += 1
                // [low, high) の読みは，初めの length − 1 字が同じ．length 字目で絞る(短い読みは前に並ぶ)
                let position = length - 1
                func key(_ index: Int) -> Int { readingLength(index) <= position ? -1 : Int(readingChar(index, at: position)) }
                var lower = low
                var upper = high
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if key(middle) < Int(character) { lower = middle + 1 } else { upper = middle }
                }
                var end = lower
                upper = high
                while end < upper {
                    let middle = (end + upper) / 2
                    if key(middle) <= Int(character) { end = middle + 1 } else { upper = middle }
                }
                low = lower
                high = end
                if low < high, readingLength(low) == length { found.append((length, low)) }
            }
            return found
        }
    }

    /// 表に無い品詞の組のコスト
    static let missingConnectionCost: Float = 25
}
