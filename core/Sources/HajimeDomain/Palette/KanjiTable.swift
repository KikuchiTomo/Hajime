import Foundation

/// 漢字のパレットに並べる 1 つの漢字(同梱のデータ data/palette/kanji.tsv の漢字の行)
public struct Kanji: Sendable, Equatable, Hashable {
    public var text: String
    /// 部首の番号(康熙字典の 214 の部首．KanjiRadical.number)
    public var radical: Int
    /// 部首を除いた画数
    public var residualStrokes: Int
    /// 総画数
    public var strokes: Int
    /// 音読みと訓読み．どちらもひらがな
    public var onReadings: [String]
    public var kunReadings: [String]

    public init(text: String, radical: Int, residualStrokes: Int, strokes: Int, onReadings: [String] = [], kunReadings: [String] = []) {
        self.text = text
        self.radical = radical
        self.residualStrokes = residualStrokes
        self.strokes = strokes
        self.onReadings = onReadings
        self.kunReadings = kunReadings
    }
}

/// 漢字の部首(同梱のデータの部首の行)
public struct KanjiRadical: Sendable, Equatable, Hashable {
    /// 康熙字典の部首の番号(1 から)
    public var number: Int
    /// 部首の画数．索引のまとまりに使う
    public var strokes: Int
    /// 日本でふつうに使う形の字
    public var text: String
    /// 漢字の中で形の変わる部首(氵・扌 など)と，もとの形(齒 など)
    public var variants: [String]
    /// 名前の読み(ひらがな．「うお」「うおへん」)
    public var names: [String]

    public init(number: Int, strokes: Int, text: String, variants: [String] = [], names: [String] = []) {
        self.number = number
        self.strokes = strokes
        self.text = text
        self.variants = variants
        self.names = names
    }
}

/// 漢字のパレットのデータ(R-26)．同梱のデータ(data/palette/kanji.tsv)を読み，部首と画数と読みから漢字を引く．
///
/// 行は 2 種類で，列はタブで区切る．# で始まる行は注記．データは tools/palette/update-kanji.sh が Unicode の Unihan から作る
/// - 部首の行: 「radical<タブ>番号<タブ>画数<タブ>字<タブ>別の形<タブ>名前の読み」
/// - 漢字の行: 「字<タブ>部首の番号<タブ>部首を除いた画数<タブ>総画数<タブ>音読み<タブ>訓読み」
/// 別の形・名前の読み・音読み・訓読みは | で区切る
public struct KanjiTable: Sendable, Equatable {
    /// 部首の行を見分ける 1 列目
    private static let radicalMarker = "radical"

    /// 漢字のある部首(番号の順)
    public let radicals: [KanjiRadical]
    /// 漢字の行．Kanji の形に組み立てて持つと中身の何倍も要るので，字と読みは bytes の中の場所だけを持ち，使うときに読む
    private struct Row: Sendable, Equatable {
        /// bytes の中の，この行の始まり
        var start: UInt32
        var radical: Int32
        var residualStrokes: Int32
        var strokes: Int32
    }

    /// データの順
    private let rows: [Row]
    /// 漢字ごとの「字<タブ>音読み<タブ>訓読み<改行>」を続けたもの．読みは | で区切る
    private let bytes: [UInt8]
    /// rows の番号を，字の順に並べたもの
    private let byText: [UInt32]
    /// 部首の番号，部首を除いた画数，総画数，データの順に並べたもの
    private let byRadical: [UInt32]
    /// 総画数，部首の番号，部首を除いた画数，データの順に並べたもの
    private let byStrokes: [UInt32]

    /// 空のデータ
    public init() {
        self.init(radicals: [], kanji: [])
    }

    /// 部首の行の無い部首の漢字と，同じ字の 2 つ目からは除く
    public init(radicals: [KanjiRadical], kanji: [Kanji]) {
        self.init(radicals: radicals) { add in
            for entry in kanji {
                add(entry.text[...], entry.radical, entry.residualStrokes, entry.strokes,
                    entry.onReadings.joined(separator: "|")[...], entry.kunReadings.joined(separator: "|")[...])
            }
        }
    }

    /// データの中身を読む．形の合わない行は飛ばす(新しいバージョンのデータを古いアプリで読んでも動くように)
    public init(text: String) {
        /// 列の足りる行ごとに呼ぶ
        func eachRow(_ body: ([Substring]) -> Void) {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                if fields.count >= 6 { body(fields) }
            }
        }
        var radicals: [KanjiRadical] = []
        eachRow { fields in
            guard fields[0] == Self.radicalMarker, let number = Int(fields[1]), number > 0, let strokes = Int(fields[2]), strokes > 0, fields[3].count == 1,
                  !radicals.contains(where: { $0.number == number }) else { return }
            radicals.append(KanjiRadical(number: number, strokes: strokes, text: String(fields[3]), variants: Self.list(fields[4]), names: Self.list(fields[5])))
        }
        self.init(radicals: radicals) { add in
            eachRow { fields in
                guard fields[0].count == 1, let radical = Int(fields[1]), let residual = Int(fields[2]), residual >= 0,
                      let strokes = Int(fields[3]), strokes > 0 else { return }
                add(fields[0], radical, residual, strokes, fields[4], fields[5])
            }
        }
    }

    /// 漢字の行 1 つを足す(字，部首の番号，部首を除いた画数，総画数，| で区切った音読みと訓読み)
    private typealias Add = (_ text: Substring, _ radical: Int, _ residual: Int, _ strokes: Int, _ on: Substring, _ kun: Substring) -> Void

    /// fill が足す漢字を，値の形に組み立てずに 1 行ずつ詰める
    private init(radicals: [KanjiRadical], fill: (Add) -> Void) {
        let known = Set(radicals.map(\.number))
        var seen = Set<String>(), present = Set<Int>()
        var rows: [Row] = [], bytes: [UInt8] = []
        fill { text, radical, residual, strokes, on, kun in
            guard known.contains(radical), seen.insert(String(text)).inserted else { return }
            present.insert(radical)
            rows.append(Row(start: UInt32(bytes.count), radical: Int32(clamping: radical), residualStrokes: Int32(clamping: residual), strokes: Int32(clamping: strokes)))
            for (field, end) in [(text, "\t"), (on, "\t"), (kun, "\n")] {
                bytes += field.utf8
                bytes += end.utf8
            }
        }
        self.radicals = radicals.filter { present.contains($0.number) }.sorted { $0.number < $1.number }
        // 伸ばしながら足した配列は余りを持つので，ちょうどの大きさに写す
        self.rows = rows.withUnsafeBufferPointer { Array($0) }
        self.bytes = bytes.withUnsafeBufferPointer { Array($0) }
        let order = rows.indices.map { UInt32($0) }
        func text(_ index: UInt32) -> String { Self.text(of: rows[Int(index)], in: bytes) }
        byText = order.sorted { text($0) < text($1) }
        byRadical = order.sorted { lhs, rhs in
            let left = rows[Int(lhs)], right = rows[Int(rhs)]
            return (left.radical, left.residualStrokes, left.strokes, lhs) < (right.radical, right.residualStrokes, right.strokes, rhs)
        }
        byStrokes = order.sorted { lhs, rhs in
            let left = rows[Int(lhs)], right = rows[Int(rhs)]
            return (left.strokes, left.radical, left.residualStrokes, lhs) < (right.strokes, right.radical, right.residualStrokes, rhs)
        }
    }

    private static func list(_ field: Substring) -> [String] {
        field.split(separator: "|").map(String.init)
    }

    public var isEmpty: Bool { rows.isEmpty }

    /// 漢字(データの順)
    public var kanji: [Kanji] { rows.indices.map(kanji(at:)) }

    /// この字の漢字
    public func kanji(for text: String) -> Kanji? {
        index(of: text).map(kanji(at:))
    }

    private func index(of text: String) -> Int? {
        let place = Self.firstIndex(in: byText) { self.text(at: Int($0)) >= text }
        guard place < byText.count, self.text(at: Int(byText[place])) == text else { return nil }
        return Int(byText[place])
    }

    /// order の中で，初めて isAtOrAfter に当たる位置．無ければ order の長さ
    private static func firstIndex(in order: [UInt32], where isAtOrAfter: (UInt32) -> Bool) -> Int {
        var low = 0, high = order.count
        while low < high {
            let middle = (low + high) / 2
            if isAtOrAfter(order[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private func text(at index: Int) -> String { Self.text(of: rows[index], in: bytes) }

    private static func text(of row: Row, in bytes: [UInt8]) -> String {
        String(decoding: bytes[Int(row.start)...].prefix { $0 != UInt8(ascii: "\t") }, as: UTF8.self)
    }

    private func kanji(at index: Int) -> Kanji {
        let row = rows[index]
        let fields = String(decoding: bytes[Int(row.start)...].prefix { $0 != UInt8(ascii: "\n") }, as: UTF8.self).split(separator: "\t", omittingEmptySubsequences: false)
        return Kanji(text: String(fields[0]), radical: Int(row.radical), residualStrokes: Int(row.residualStrokes), strokes: Int(row.strokes),
                     onReadings: Self.list(fields[1]), kunReadings: Self.list(fields[2]))
    }

    public func radical(_ number: Int) -> KanjiRadical? {
        radicals.first { $0.number == number }
    }

    /// この部首の漢字．部首を除いた画数の少ない順(同じなら総画数，データの順)
    public func kanji(inRadical number: Int) -> [Kanji] {
        let start = Self.firstIndex(in: byRadical) { Int(rows[Int($0)].radical) >= number }
        return byRadical[start...].prefix { Int(rows[Int($0)].radical) == number }.map { kanji(at: Int($0)) }
    }

    /// この総画数の漢字．部首の番号の順(同じなら部首を除いた画数，データの順)
    public func kanji(withStrokes strokes: Int) -> [Kanji] {
        let start = Self.firstIndex(in: byStrokes) { Int(rows[Int($0)].strokes) >= strokes }
        return byStrokes[start...].prefix { Int(rows[Int($0)].strokes) == strokes }.map { kanji(at: Int($0)) }
    }

    /// 漢字のある総画数(少ない順)
    public var strokeCounts: [Int] { Set(rows.map(\.strokes)).sorted().map { Int($0) } }

    /// 探す語に当たる漢字．語に入っている漢字そのものを先にし，次に読みが語と同じ漢字，そのあとに読みが語で始まる漢字を並べる．
    /// 同じ当たり方の中は総画数の少ない順(同じならデータの順)．読みは音読みも訓読みもひらがなで照らし合わせる
    public func search(_ query: PaletteSearch.Query, limit: Int = DefaultSettings.maximumPaletteSearchResults) -> [Kanji] {
        guard limit > 0, !isEmpty else { return [] }
        var found: [Int] = []
        var seen = Set<Int>()
        for character in query.typed + query.kana {
            if let index = index(of: String(character)), seen.insert(index).inserted { found.append(index) }
        }
        let reading = KanaWidth.hiragana(from: query.kana)
        if !reading.isEmpty {
            var exact: [Int] = []
            var prefixed: [Int] = []
            let pattern = Array(reading.precomposedStringWithCanonicalMapping.utf8)
            for index in rows.indices where !pattern.contains(where: Self.isSeparator) && !seen.contains(index) {
                switch match(pattern, readingsAt: index) {
                case .exact: exact.append(index)
                case .prefix: prefixed.append(index)
                case nil: break
                }
            }
            let byStrokes: (Int, Int) -> Bool = { (rows[$0].strokes, $0) < (rows[$1].strokes, $1) }
            found += exact.sorted(by: byStrokes) + prefixed.sorted(by: byStrokes)
        }
        return found.prefix(limit).map(kanji(at:))
    }

    private enum ReadingMatch {
        case exact, prefix
    }

    /// 漢字の読みのどれかが pattern と同じか，pattern で始まるか．どれも違えば nil
    private func match(_ pattern: [UInt8], readingsAt index: Int) -> ReadingMatch? {
        bytes.withUnsafeBufferPointer { bytes in
            var position = Int(rows[index].start)
            while bytes[position] != UInt8(ascii: "\t") { position += 1 }
            var found: ReadingMatch?
            // 読みは，タブか | の後ろから，次のタブか | か改行の前まで
            while bytes[position] != UInt8(ascii: "\n") {
                position += 1
                var matched = 0
                while matched < pattern.count, bytes[position] == pattern[matched] {
                    position += 1
                    matched += 1
                }
                let isAtEnd = Self.isSeparator(bytes[position])
                if matched == pattern.count {
                    if isAtEnd { return .exact }
                    found = .prefix
                }
                while !Self.isSeparator(bytes[position]) { position += 1 }
            }
            return found
        }
    }

    private static func isSeparator(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "|") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\n")
    }
}
