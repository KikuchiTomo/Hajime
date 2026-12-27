import Foundation

/// 自作のかな漢字変換のエンジンが読む辞書(HJCD)．ファイルを写像して読むだけにし，エンジン全体で 1 つの写しを使う(変換器ごとに持たない)．
///
/// 形(リトルエンディアン．各節は 4 バイトの境から．作る道具は research/engine/build_hjcd.py):
/// - "HJCD0001"，続いて UInt32 × 8: 読みの数 R，語の数 E，読みの字の数 C，表記のバイト数 S，品詞の数 P，意味の番号の数 M，読みの長さの上限，予備
/// - 読みの始まり [R + 1] UInt32 / 読みの字 [C] UInt16(カタカナの UTF-16．読みは昇順で，同じ読みは 1 つ)
/// - 語の始まり [R + 1] UInt32 / 語 [E] × 16 バイト(左の品詞 UInt16，右の品詞 UInt16，意味の番号 UInt16，表記のバイト数 UInt16，コスト Float32，表記の位置 UInt32)
/// - 表記 [S] UTF-8 / 品詞の接続のコスト [P × P] Float32([前の語の右][次の語の左]) / 意味の接続のコスト [M × M] Float32
/// コストはどれも小さいほど良い
///
/// "HJCD0002"(引くときに触るページを減らし，小さくした形．作る道具は research/engine/build_hjcd2.py．中身は HJCD0001 と同じ):
/// - UInt32 × 12: 読みの数 R，語の数 E，ブロックの数 B，ブロックの読みの数 K，頭の読みの字の数 H，ブロックの本体のバイト数 D，品詞の数 P，意味の番号の数 M，読みの長さの上限，予備 × 3
/// - 頭の読みの始まり [B + 1] UInt32 / 頭の読みの字 [H] UInt16(ブロックの最初の読み．2 分探索はここだけで行う)
/// - ブロックの始まり [B + 1] UInt32 / ブロックの本体 [D]: 読みごとに 前の読みと同じ字の数 UInt8・残りの字の数 UInt8・残りの字 UInt16・語の数 UInt16・
///   語(左の品詞 UInt16・右の品詞 UInt16・意味の番号 UInt16・コスト Float32・表記の字の数 UInt8・表記 UTF-16)．語を読みのすぐあとに置き，引くときに触るページを減らす
/// - 品詞の接続のコスト / 意味の接続のコスト(HJCD0001 と同じ)
/// "HJCD0003": HJCD0002 の読みごとに，その読みの頭の部分になっている読みのうち最も長いもの(前の読み)の場所 UInt32 を，残りの字のあとに足した形．
/// 入力以下で最大の読みを 1 回探し，前の読みをたどると，入力の頭と一致する読みを全部集められる(読みの長さごとに探さなくてよい)
/// 読みと語は「番号」で扱う(HJCD0001 は表の番号，HJCD0002 と HJCD0003 はファイルの中の位置)．番号は見方(View)の関数にだけ渡す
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
        /// 形の版(1 か 2)
        var version: Int = 1
        /// HJCD0002: ブロックの数，頭の読み，ブロックの始まりと本体
        var blockCount = 0
        var headStarts = 0
        var headChars = 0
        var blockStarts = 0
        var blockData = 0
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
        /// 品詞の表(HJCD0002・HJCD0003 の見出しの予備の 1・2 番目が場所と長さ．0 なら無い)
        var partOfSpeechStart = 0
        var partOfSpeechLength = 0
    }

    public init(contentsOf url: URL) throws(LoadError) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { throw .unreadable }
        try self.init(data: data)
    }

    public init(data: Data) throws(LoadError) {
        if data.count >= 56, data.prefix(8) == Data("HJCD0002".utf8) || data.prefix(8) == Data("HJCD0003".utf8) {
            self = try Self.version2(data, version: data.prefix(8) == Data("HJCD0003".utf8) ? 3 : 2)
            return
        }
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

    private init(storage data: Data, layout: Layout) {
        self.data = data
        self.layout = layout
    }

    private static func version2(_ data: Data, version: Int) throws(LoadError) -> ConverterDictionary {
        let header = data.withUnsafeBytes { raw in (0..<12).map { Int(raw.loadUnaligned(fromByteOffset: 8 + $0 * 4, as: UInt32.self).littleEndian) } }
        func aligned(_ value: Int) -> Int { (value + 3) & ~3 }
        let (readings, entries, blocks, headCharCount, bodyBytes, classes, meanings) = (header[0], header[1], header[2], header[4], header[5], header[6], header[7])
        var offset = 56
        let headStarts = offset
        offset += (blocks + 1) * 4
        let headChars = offset
        offset = aligned(offset + headCharCount * 2)
        let blockStarts = offset
        offset += (blocks + 1) * 4
        let blockData = offset
        offset = aligned(offset + bodyBytes)
        let connections = offset
        offset += classes * classes * 4
        let meaningTable = offset
        offset += meanings * meanings * 4
        guard offset <= data.count, blocks > 0 else { throw .invalid }
        let (partOfSpeechStart, partOfSpeechLength) = (header[9], header[10])
        guard partOfSpeechLength == 0 || (partOfSpeechStart >= offset && partOfSpeechStart + partOfSpeechLength <= data.count) else { throw .invalid }
        return ConverterDictionary(storage: data, layout: Layout(version: version, blockCount: blocks, headStarts: headStarts, headChars: headChars, blockStarts: blockStarts,
                                                                 blockData: blockData,
                             readingCount: readings, entryCount: entries, classCount: classes, meaningCount: meanings, maximumReadingLength: header[8],
                             readingStarts: 0, readingChars: 0, entryStarts: 0, entries: 0, surfaces: 0, connections: connections, meanings: meaningTable,
                             partOfSpeechStart: partOfSpeechStart, partOfSpeechLength: partOfSpeechLength))
    }

    /// 品詞の数(接続のコストの表の大きさ)
    public var classCount: Int { layout.classCount }

    /// ファイルの中の接続のコストの表の始まり(バイト)．表は 前の語の右の品詞 × 次の語の左の品詞 の Float32(学習の道具が書き換えるため)
    public var connectionTableOffset: Int { layout.connections }

    /// 辞書に入れた品詞の表の文字(PartOfSpeechTable の形)．入れていない辞書(HJCD0001 と，表を足す前の HJCD0002・HJCD0003)は nil
    public var partOfSpeechText: String? {
        guard layout.partOfSpeechLength > 0 else { return nil }
        return String(decoding: data[data.startIndex + layout.partOfSpeechStart ..< data.startIndex + layout.partOfSpeechStart + layout.partOfSpeechLength],
                      as: UTF8.self)
    }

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

        /// 読みの番号の語の番号(コストの小さい順)
        public func entries(ofReading index: Int) -> Entries {
            if layout.version == 2 {
                // 読みの番号は，その読みの「語の数」の場所．語はそのすぐあとに続く
                return Entries(raw: raw, start: index + 2, count: Int(u16(index)), version: 2)
            }
            if layout.version == 3 {
                // 読みの番号は，その読みの記録の始まり(前の読みと同じ字の数)の場所
                let countPosition = index + 2 + Int(raw[index + 1]) * 2 + 4
                return Entries(raw: raw, start: countPosition + 2, count: Int(u16(countPosition)), version: 2)
            }
            let range = u32(layout.entryStarts + index * 4)..<u32(layout.entryStarts + (index + 1) * 4)
            return Entries(raw: raw, start: range.lowerBound, count: range.count, version: 1)
        }

        public func leftClass(_ entry: Int) -> Int { Int(u16(layout.version >= 2 ? entry : layout.entries + entry * 16)) }
        public func rightClass(_ entry: Int) -> Int { Int(u16(layout.version >= 2 ? entry + 2 : layout.entries + entry * 16 + 2)) }
        public func meaning(_ entry: Int) -> Int { Int(u16(layout.version >= 2 ? entry + 4 : layout.entries + entry * 16 + 4)) }
        public func cost(_ entry: Int) -> Float {
            Float(bitPattern: raw.loadUnaligned(fromByteOffset: layout.version >= 2 ? entry + 6 : layout.entries + entry * 16 + 8, as: UInt32.self).littleEndian)
        }
        public func surface(_ entry: Int) -> String {
            if layout.version >= 2 {
                let length = Int(raw[entry + 10])
                return String(decoding: UnsafeRawBufferPointer(rebasing: raw[(entry + 11)..<(entry + 11 + length * 2)]).bindMemory(to: UInt16.self), as: UTF16.self)
            }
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
            if layout.version == 2 { return prefixMatches2(input, from: start) }
            if layout.version == 3 { return prefixMatches3(input, from: start) }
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

    /// 読みの語の並び(番号を順に返す)．HJCD0001 は表の番号を続けて，HJCD0002 は語の長さを読んで次へ進む
    public struct Entries: Sequence {
        let raw: UnsafeRawBufferPointer
        let start: Int
        let count: Int
        let version: Int

        public struct Iterator: IteratorProtocol {
            let raw: UnsafeRawBufferPointer
            var position: Int
            var remaining: Int
            let version: Int

            public mutating func next() -> Int? {
                guard remaining > 0 else { return nil }
                remaining -= 1
                let current = position
                position += version == 2 ? 11 + Int(raw[current + 10]) * 2 : 1
                return current
            }
        }

        public func makeIterator() -> Iterator { Iterator(raw: raw, position: start, remaining: count, version: version) }
        public var underestimatedCount: Int { count }
    }
}

extension ConverterDictionary.View {
    /// HJCD0002 の読みの比べ(UTF-16 の数の順．短い方が前)
    private static func compare(_ lhs: UnsafeBufferPointer<UInt16>, _ rhs: ArraySlice<UInt16>) -> Int {
        var index = 0
        var other = rhs.startIndex
        while index < lhs.count, other < rhs.endIndex {
            if lhs[index] != rhs[other] { return lhs[index] < rhs[other] ? -1 : 1 }
            index += 1
            other += 1
        }
        return lhs.count == rhs.count ? 0 : lhs.count < rhs.count ? -1 : 1
    }

    /// すべての読みを並びの順にたどる．body には読みの字(UTF-16)と，entries(ofReading:) に渡す読みの番号を渡す(辞書から索引を作るため)
    public func forEachReading(_ body: (_ reading: [UInt16], _ index: Int) -> Void) {
        guard layout.version >= 2 else {
            for index in 0..<layout.readingCount {
                body((0..<readingLength(index)).map { readingChar(index, at: $0) }, index)
            }
            return
        }
        var buffer: [UInt16] = []
        buffer.reserveCapacity(layout.maximumReadingLength)
        for block in 0..<layout.blockCount {
            var position = blockStart(block)
            let end = blockStart(block + 1)
            buffer.removeAll(keepingCapacity: true)
            while position < end {
                let shared = Int(raw[position])
                let rest = Int(raw[position + 1])
                buffer.removeLast(buffer.count - shared)
                for index in 0..<rest {
                    buffer.append(raw.loadUnaligned(fromByteOffset: position + 2 + index * 2, as: UInt16.self).littleEndian)
                }
                let countPosition = position + 2 + rest * 2 + (layout.version == 3 ? 4 : 0)
                body(buffer, layout.version == 3 ? position : countPosition)
                var next = countPosition + 2
                for _ in 0..<Int(u16(countPosition)) { next += 11 + Int(raw[next + 10]) * 2 }
                position = next
            }
        }
    }

    private func head(_ block: Int) -> UnsafeBufferPointer<UInt16> {
        let start = Int(raw.loadUnaligned(fromByteOffset: layout.headStarts + block * 4, as: UInt32.self).littleEndian)
        let end = Int(raw.loadUnaligned(fromByteOffset: layout.headStarts + (block + 1) * 4, as: UInt32.self).littleEndian)
        return UnsafeRawBufferPointer(rebasing: raw[(layout.headChars + start * 2)..<(layout.headChars + end * 2)]).bindMemory(to: UInt16.self)
    }

    private func blockStart(_ block: Int) -> Int {
        layout.blockData + Int(raw.loadUnaligned(fromByteOffset: layout.blockStarts + block * 4, as: UInt32.self).littleEndian)
    }

    /// key 以上の最初の読み: その読みの字(buffer に入れる)と語の数の位置．無ければ nil．first は探し始めてよいブロック
    private func lowerBound(_ key: ArraySlice<UInt16>, firstBlock: Int, buffer: inout [UInt16]) -> (reading: Int, block: Int)? {
        // 頭の読みが key 以下の最後のブロック(どのブロックの頭も key より大きければ firstBlock)
        var low = firstBlock
        var high = layout.blockCount
        while low < high {
            let middle = (low + high) / 2
            if Self.compare(head(middle), key) <= 0 { low = middle + 1 } else { high = middle }
        }
        var block = max(firstBlock, low - 1)
        while block < layout.blockCount {
            var position = blockStart(block)
            let end = blockStart(block + 1)
            buffer.removeAll(keepingCapacity: true)
            while position < end {
                let shared = Int(raw[position])
                let rest = Int(raw[position + 1])
                buffer.removeLast(buffer.count - shared)
                for index in 0..<rest {
                    buffer.append(raw.loadUnaligned(fromByteOffset: position + 2 + index * 2, as: UInt16.self).littleEndian)
                }
                let countPosition = position + 2 + rest * 2
                let order = buffer.withUnsafeBufferPointer { Self.compare($0, key) }
                if order >= 0 { return (countPosition, block) }
                // 次の読みへ(語を飛ばす)
                var next = countPosition + 2
                for _ in 0..<Int(raw.loadUnaligned(fromByteOffset: countPosition, as: UInt16.self).littleEndian) {
                    next += 11 + Int(raw[next + 10]) * 2
                }
                position = next
            }
            block += 1
        }
        return nil
    }

    /// prefixMatches の HJCD0003 版．入力の頭(読みの長さの上限まで)以下で最大の読みを 1 回探し，その読みの前の読みをたどる．
    /// 入力の頭と一致する読みは，どれもその最大の読みの頭の部分なので，たどった読みのうち，入力と同じ字が続く長さまでのものが答え
    func prefixMatches3(_ input: [UInt16], from start: Int) -> [(length: Int, reading: Int)] {
        let key = input[start..<min(input.count, start + layout.maximumReadingLength)]
        guard !key.isEmpty else { return [] }
        // 頭の読みが key 以下の最後のブロック
        var low = 0
        var high = layout.blockCount
        while low < high {
            let middle = (low + high) / 2
            if Self.compare(head(middle), key) <= 0 { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return [] }
        let block = low - 1
        // ブロックの中で key 以下の最後の読み
        var buffer: [UInt16] = []
        buffer.reserveCapacity(layout.maximumReadingLength)
        var position = blockStart(block)
        let end = blockStart(block + 1)
        var found = -1
        var common = 0
        while position < end {
            let shared = Int(raw[position])
            let rest = Int(raw[position + 1])
            buffer.removeLast(buffer.count - shared)
            for index in 0..<rest {
                buffer.append(raw.loadUnaligned(fromByteOffset: position + 2 + index * 2, as: UInt16.self).littleEndian)
            }
            guard buffer.withUnsafeBufferPointer({ Self.compare($0, key) }) <= 0 else { break }
            found = position
            common = zip(buffer, key).prefix { $0 == $1 }.count
            // 次の読みへ(前の読みの場所と語を飛ばす)
            var next = position + 2 + rest * 2 + 4
            let count = Int(raw.loadUnaligned(fromByteOffset: next, as: UInt16.self).littleEndian)
            next += 2
            for _ in 0..<count { next += 11 + Int(raw[next + 10]) * 2 }
            position = next
        }
        // 前の読みをたどる(長い順)．入力と同じ字が続く長さまでの読みが，入力の頭と一致する
        var matches: [(length: Int, reading: Int)] = []
        var cursor = found
        while cursor >= 0 {
            let rest = Int(raw[cursor + 1])
            let length = Int(raw[cursor]) + rest
            if length <= common { matches.append((length, cursor)) }
            let link = raw.loadUnaligned(fromByteOffset: cursor + 2 + rest * 2, as: UInt32.self).littleEndian
            cursor = link == UInt32.max ? -1 : layout.blockData + Int(link)
        }
        return matches.reversed()
    }

    /// prefixMatches の HJCD0002 版．読みの長さを 1 字ずつ伸ばし，その読み以上の最初の読みを引く．その読みが入力の頭と同じなら見つけた読み，
    /// 頭が入力と合わなければ，それより長い読みも無いので終える
    func prefixMatches2(_ input: [UInt16], from start: Int) -> [(length: Int, reading: Int)] {
        var found: [(length: Int, reading: Int)] = []
        var buffer: [UInt16] = []
        buffer.reserveCapacity(layout.maximumReadingLength)
        var firstBlock = 0
        var length = 1
        while start + length <= input.count, length <= layout.maximumReadingLength {
            let key = input[start..<(start + length)]
            guard let bound = lowerBound(key, firstBlock: firstBlock, buffer: &buffer) else { break }
            firstBlock = bound.block
            // 見つけた読みが key で始まらなければ，key で始まる読みは無い
            guard buffer.count >= length, buffer[0..<length].elementsEqual(key) else { break }
            if buffer.count == length { found.append((length, bound.reading)) }
            length += 1
        }
        return found
    }
}
