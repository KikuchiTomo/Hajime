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
    public private(set) var radicals: [KanjiRadical]
    /// 漢字(データの順)
    public private(set) var kanji: [Kanji]
    private var indexByText: [String: Int]
    private var indicesByRadical: [Int: [Int]]
    private var indicesByStrokes: [Int: [Int]]

    /// 空のデータ
    public init() {
        self.init(radicals: [], kanji: [])
    }

    /// 部首の行の無い部首の漢字と，同じ字の 2 つ目からは除く
    public init(radicals: [KanjiRadical], kanji: [Kanji]) {
        let known = Set(radicals.map(\.number))
        var kept: [Kanji] = []
        var indexByText: [String: Int] = [:]
        var indicesByRadical: [Int: [Int]] = [:]
        var indicesByStrokes: [Int: [Int]] = [:]
        for entry in kanji where known.contains(entry.radical) && indexByText[entry.text] == nil {
            indexByText[entry.text] = kept.count
            indicesByRadical[entry.radical, default: []].append(kept.count)
            indicesByStrokes[entry.strokes, default: []].append(kept.count)
            kept.append(entry)
        }
        self.kanji = kept
        self.radicals = radicals.filter { indicesByRadical[$0.number] != nil }.sorted { $0.number < $1.number }
        self.indexByText = indexByText
        self.indicesByRadical = indicesByRadical
        self.indicesByStrokes = indicesByStrokes
    }

    /// データの中身を読む．形の合わない行は飛ばす(新しいバージョンのデータを古いアプリで読んでも動くように)
    public init(text: String) {
        var radicals: [KanjiRadical] = []
        var kanji: [Kanji] = []
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 6 else { continue }
            if fields[0] == Self.radicalMarker {
                guard let number = Int(fields[1]), number > 0, let strokes = Int(fields[2]), strokes > 0, fields[3].count == 1,
                      !radicals.contains(where: { $0.number == number }) else { continue }
                radicals.append(KanjiRadical(number: number, strokes: strokes, text: String(fields[3]), variants: Self.list(fields[4]), names: Self.list(fields[5])))
            } else {
                guard fields[0].count == 1, let radical = Int(fields[1]), let residual = Int(fields[2]), residual >= 0,
                      let strokes = Int(fields[3]), strokes > 0 else { continue }
                kanji.append(Kanji(text: String(fields[0]), radical: radical, residualStrokes: residual, strokes: strokes,
                                   onReadings: Self.list(fields[4]), kunReadings: Self.list(fields[5])))
            }
        }
        self.init(radicals: radicals, kanji: kanji)
    }

    private static func list(_ field: Substring) -> [String] {
        field.split(separator: "|").map(String.init)
    }

    public var isEmpty: Bool { kanji.isEmpty }

    /// この字の漢字
    public func kanji(for text: String) -> Kanji? {
        indexByText[text].map { kanji[$0] }
    }

    public func radical(_ number: Int) -> KanjiRadical? {
        radicals.first { $0.number == number }
    }

    /// この部首の漢字．部首を除いた画数の少ない順(同じなら総画数，データの順)
    public func kanji(inRadical number: Int) -> [Kanji] {
        sorted(indicesByRadical[number] ?? []) { ($0.residualStrokes, $0.strokes) < ($1.residualStrokes, $1.strokes) }
    }

    /// この総画数の漢字．部首の番号の順(同じなら部首を除いた画数，データの順)
    public func kanji(withStrokes strokes: Int) -> [Kanji] {
        sorted(indicesByStrokes[strokes] ?? []) { ($0.radical, $0.residualStrokes) < ($1.radical, $1.residualStrokes) }
    }

    /// 漢字のある総画数(少ない順)
    public var strokeCounts: [Int] { indicesByStrokes.keys.sorted() }

    /// indices の漢字を precedes の順に並べる．同じ順のものはデータの順のまま
    private func sorted(_ indices: [Int], by precedes: (Kanji, Kanji) -> Bool) -> [Kanji] {
        indices.sorted { lhs, rhs in
            if precedes(kanji[lhs], kanji[rhs]) { return true }
            if precedes(kanji[rhs], kanji[lhs]) { return false }
            return lhs < rhs
        }.map { kanji[$0] }
    }

    /// 探す語に当たる漢字．語に入っている漢字そのものを先にし，次に読みが語と同じ漢字，そのあとに読みが語で始まる漢字を並べる．
    /// 同じ当たり方の中は総画数の少ない順(同じならデータの順)．読みは音読みも訓読みもひらがなで照らし合わせる
    public func search(_ query: PaletteSearch.Query, limit: Int = DefaultSettings.maximumPaletteSearchResults) -> [Kanji] {
        guard limit > 0, !isEmpty else { return [] }
        var found: [Int] = []
        var seen = Set<Int>()
        for character in query.typed + query.kana {
            if let index = indexByText[String(character)], seen.insert(index).inserted { found.append(index) }
        }
        let reading = KanaWidth.hiragana(from: query.kana)
        if !reading.isEmpty {
            var exact: [Int] = []
            var prefixed: [Int] = []
            for (index, entry) in kanji.enumerated() where !seen.contains(index) {
                var isPrefixed = false
                var isExact = false
                for candidate in entry.onReadings + entry.kunReadings where candidate.hasPrefix(reading) {
                    isPrefixed = true
                    if candidate == reading {
                        isExact = true
                        break
                    }
                }
                if isExact { exact.append(index) } else if isPrefixed { prefixed.append(index) }
            }
            let byStrokes: (Int, Int) -> Bool = { (kanji[$0].strokes, $0) < (kanji[$1].strokes, $1) }
            found += exact.sorted(by: byStrokes) + prefixed.sorted(by: byStrokes)
        }
        return found.prefix(limit).map { kanji[$0] }
    }
}
