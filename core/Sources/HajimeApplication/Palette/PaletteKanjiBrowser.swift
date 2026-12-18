import HajimeDomain

/// 漢字のパレットで見ている場所(R-26)
enum KanjiLocation: Sendable, Hashable {
    /// 部首と画数の索引
    case index
    /// 部首(番号)の漢字
    case radical(Int)
    /// 総画数の漢字
    case strokes(Int)
}

/// 漢字のパレットのマス目の中身(R-26)．漢字のデータ(KanjiTable)から，見ている場所のまとまりを作る．
///
/// - 索引: 部首を部首の画数ごとのまとまりに並べ，そのあとに総画数のマスを 1 つのまとまりに並べる．タブは「部首」と「画数」
/// - 部首の漢字: 部首を除いた画数ごとのまとまり
/// - 総画数の漢字: 部首ごとのまとまり
struct PaletteKanjiBrowser: Sendable {
    let table: KanjiTable

    /// 漢字を，マス目に並べる形にする．読みは音読みのあとに訓読み(どちらもひらがな)
    static func item(_ kanji: Kanji) -> PaletteItem {
        PaletteItem(kind: .kanji, category: .radicals, text: kanji.text, readings: kanji.onReadings + kanji.kunReadings)
    }

    /// この字の漢字を，マス目に並べる形で返す
    func item(for text: String) -> PaletteItem? {
        table.kanji(for: text).map(Self.item)
    }

    func sections(at location: KanjiLocation) -> [PaletteSection] {
        switch location {
        case .index:
            let groups = grouped(table.radicals, by: \.strokes).map { strokes, radicals in
                PaletteSection(kind: .category(.radicals), entries: radicals.map(PaletteEntry.radical), label: PaletteStrings.strokes(strokes))
            }
            let counts = table.strokeCounts
            return groups + (counts.isEmpty ? [] : [PaletteSection(kind: .category(.strokeCounts), entries: counts.map(PaletteEntry.strokeCount))])
        case .radical(let number):
            return grouped(table.kanji(inRadical: number), by: \.residualStrokes).map { residual, kanji in
                PaletteSection(kind: .category(.radicals), entries: kanji.map { .item(Self.item($0)) }, label: PaletteStrings.residualStrokes(residual))
            }
        case .strokes(let strokes):
            return grouped(table.kanji(withStrokes: strokes), by: \.radical).map { radical, kanji in
                PaletteSection(kind: .category(.strokeCounts), entries: kanji.map { .item(Self.item($0)) },
                               label: table.radical(radical).map { PaletteStrings.radical($0.text) })
            }
        }
    }

    /// 見ている場所の名前(「魚部」「12 画」)．索引は nil
    func title(of location: KanjiLocation) -> String? {
        switch location {
        case .index: nil
        case .radical(let number): table.radical(number).map { PaletteStrings.radical($0.text) }
        case .strokes(let strokes): PaletteStrings.strokes(strokes)
        }
    }

    /// 見ている場所へ進むときに選んだ索引のマス(索引へ戻ったときに選び直す)
    func entry(for location: KanjiLocation) -> PaletteEntry? {
        switch location {
        case .index: nil
        case .radical(let number): table.radical(number).map(PaletteEntry.radical)
        case .strokes(let strokes): .strokeCount(strokes)
        }
    }

    /// 索引のマスを選んで進む先．入れる文字のマスは nil
    static func destination(of entry: PaletteEntry) -> KanjiLocation? {
        switch entry {
        case .item: nil
        case .radical(let radical): .radical(radical.number)
        case .strokeCount(let strokes): .strokes(strokes)
        }
    }

    /// 見ている場所のタブ(索引の種類)
    static func category(of location: KanjiLocation) -> PaletteCategory? {
        switch location {
        case .index: nil
        case .radical: .radicals
        case .strokes: .strokeCounts
        }
    }

    /// 並びを保ったまま，続けて同じ値の要素をまとめる
    private func grouped<Element, Key: Equatable>(_ elements: [Element], by key: (Element) -> Key) -> [(Key, [Element])] {
        var groups: [(Key, [Element])] = []
        for element in elements {
            let value = key(element)
            if let last = groups.indices.last, groups[last].0 == value {
                groups[last].1.append(element)
            } else {
                groups.append((value, [element]))
            }
        }
        return groups
    }
}
