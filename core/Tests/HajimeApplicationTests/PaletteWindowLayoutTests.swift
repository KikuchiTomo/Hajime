import HajimeApplication
import HajimeDomain
import Testing

/// パレットのウィンドウの部品の位置(R-26)．ウィンドウの内側の余白・区切りの上下の間隔・右の端・足元・種類で変えないウィンドウの大きさを確かめる
@Suite("パレットのウィンドウの配置")
struct PaletteWindowLayoutTests {
    typealias Layout = PaletteWindowLayout
    typealias Box = PalettePreviewLayout.Box

    static let metrics = Layout.Metrics(padding: 12, sectionGap: 12, groupGap: 8, itemGap: 4, controlHeight: 28, textRowHeight: 16, scrollbarWidth: 3,
                                        lineWidth: 1, footerHeight: 17, border: 0, shadow: 0)
    static let previewMetrics = PalettePreviewLayout.Metrics(tileGap: 8, labelGap: 8, sourceGap: 8, rowGap: 4, chipPaddingX: 4, chipPaddingY: 2,
                                                             chipGap: 4, unicodeNameLines: 2, headingHeight: 20, rowHeight: 16)

    /// 種類の切り替え(絵文字・記号・顔文字・漢字)の幅．12pt の字に左右 8 の余白
    static let modeWidths = [52.0, 40, 52, 40]

    func layout(kind: PaletteItem.Kind, fields: PalettePanel.PreviewFields? = .init(), metrics: Layout.Metrics = metrics, cellSize: Double = 36,
                rows: Int = 6, columns: Int = 9) -> Layout {
        let height = { (kind: PaletteItem.Kind) in
            fields.map { PalettePreviewLayout.height(fields: $0, kind: kind, tileHeight: 48, metrics: Self.previewMetrics) }
        }
        let windowHeight = fields.map { PalettePreviewLayout.windowHeight(fields: $0, tileHeight: 48, metrics: Self.previewMetrics) }
        let extra = Layout.extraRows(previewHeight: height(kind), windowPreviewHeight: windowHeight, cellSize: cellSize)
        return Layout(columns: columns, visibleRows: rows + extra, cellSize: cellSize, tabCount: 10, modeWidths: Self.modeWidths, previewHeight: height(kind),
                      metrics: metrics)
    }

    @Test("R-26: ウィンドウの内側の余白は上下左右とも同じで，中身の右の端は 1 か所にそろう")
    func padding() {
        for border in [0.0, 2.0] {
            let layout = layout(kind: .emoji, metrics: Layout.Metrics(padding: 12, sectionGap: 12, groupGap: 8, itemGap: 4, controlHeight: 28,
                                                                     textRowHeight: 16, scrollbarWidth: 3, lineWidth: 1, footerHeight: 17,
                                                                     border: border, shadow: border))
            let top = layout.search.y - layout.body.y
            let left = layout.content.x - layout.body.x
            let right = layout.body.maxX - layout.content.maxX
            let bottom = layout.body.maxY - layout.footer.maxY
            #expect(Set([top, left, right, bottom]) == [12 + border])
            #expect(layout.width == layout.body.width + border)
            let rights = [layout.modes.last?.maxX, layout.search.maxX + 8 + Self.modeWidths.reduce(0, +), layout.scrollbar.maxX, layout.skinToneButton.maxX,
                          layout.preview?.maxX, layout.footer.maxX]
            #expect(Set(rights.compactMap { $0 }) == [layout.content.maxX])
        }
    }

    @Test("R-26: 区切りの線の上と下の間隔は，どの種類でも区画のあいだの 12")
    func separators() {
        for kind in PaletteItem.Kind.allCases {
            let layout = layout(kind: kind)
            let preview = try! #require(layout.preview)
            #expect(layout.separators.count == 2)
            #expect(layout.separators[0] - layout.grid.maxY == 12, "\(kind)")
            #expect(preview.y - (layout.separators[0] + 1) == 12, "\(kind)")
            #expect(layout.separators[1] - preview.maxY == 12, "\(kind)")
            #expect(layout.footer.y - (layout.separators[1] + 1) == 12, "\(kind)")
        }
        // 説明を出さなければ，マス目と足元のあいだの区切り 1 本だけ
        let hidden = layout(kind: .emoji, fields: nil)
        #expect(hidden.separators.count == 1)
        #expect(hidden.separators[0] - hidden.grid.maxY == 12)
        #expect(hidden.footer.y - (hidden.separators[0] + 1) == 12)
    }

    @Test("R-26: 説明の欄が低い種類は，回せる分をマス目の行に回し，回しきれない端の分だけウィンドウを低くする．幅は変えない")
    func rowsByKind() {
        let emoji = layout(kind: .emoji)
        let symbol = layout(kind: .symbol)
        let kaomoji = layout(kind: .kaomoji)
        for other in [symbol, kaomoji] {
            #expect(other.width == emoji.width)
        }
        // 顔文字は説明の欄が 68 低い．1 行(36)をマス目に回し，残りの 32 だけウィンドウを低くする
        #expect(kaomoji.grid.height == emoji.grid.height + 36)
        #expect(emoji.height - kaomoji.height == 32)
        // 記号は 20 低いので行は回さず，20 だけウィンドウを低くする
        #expect(symbol.grid.height == emoji.grid.height)
        #expect(emoji.height - symbol.height == 20)
        // 漢字は見出し・音読み・訓読み・コードポイントで 36 低い．ちょうど 1 行をマス目に回し，ウィンドウの高さは絵文字と同じ
        let kanji = layout(kind: .kanji)
        #expect(kanji.width == emoji.width)
        #expect(kanji.grid.height == emoji.grid.height + 36)
        #expect(kanji.height == emoji.height)
    }

    @Test("R-26: 読みとコードポイントだけを出す設定では，読みが 2 行の漢字の説明の欄がいちばん高い．絵文字はその分だけウィンドウを低くする")
    func kanjiIsTallest() {
        let fields = PalettePanel.PreviewFields(unicodeName: false, readings: true, shortcodes: false, codePoints: true)
        let emoji = layout(kind: .emoji, fields: fields)
        let kanji = layout(kind: .kanji, fields: fields)
        #expect(kanji.preview?.height == 80.0)
        #expect(kanji.grid.height == emoji.grid.height)
        #expect(kanji.height - emoji.height == 20)
        #expect(PalettePreviewLayout.windowHeight(fields: fields, tileHeight: 48, metrics: Self.previewMetrics) == kanji.preview?.height)
    }

    @Test("R-26: 列の数とマスがいちばん小さい設定でも，4 つの種類の切り替えを中身の幅に収め，探す欄に虫めがねの幅を残す")
    func modesFitNarrowWindow() throws {
        let narrow = layout(kind: .kanji, cellSize: DefaultSettings.paletteCellSizeRange.lowerBound, columns: DefaultSettings.paletteColumnsRange.lowerBound)
        #expect(narrow.modes.count == 4)
        #expect(narrow.search.width >= Self.metrics.controlHeight)
        let first = try #require(narrow.modes.first)
        let last = try #require(narrow.modes.last)
        #expect(narrow.search.maxX + Self.metrics.groupGap <= first.x)
        #expect(last.maxX == narrow.content.maxX)
        for (mode, width) in zip(narrow.modes, Self.modeWidths) {
            // 詰めても，字(左右の余白 8 を除いた幅)は切れない
            #expect(mode.width >= width - 16)
            #expect(mode.width <= width)
        }
        // 幅に余裕があれば詰めない
        #expect(layout(kind: .kanji).modes.map(\.width) == Self.modeWidths)
    }

    @Test("R-26: 足元のキーキャップと肌の色のボタンは同じ高さと縦の中心で，上下の余白が等しい")
    func footer() {
        let layout = layout(kind: .emoji)
        #expect(layout.skinToneButton.height == layout.footer.height)
        #expect(layout.skinToneButton.midY == layout.footer.midY)
        let above = layout.footer.y - ((layout.separators.last ?? 0) + 1)
        let below = layout.body.maxY - layout.footer.maxY
        #expect(above == below)
    }

    @Test("R-26: 絵文字は実際の外形の中心を箱の中心に合わせ，上下左右の余白の差を 1 以内にする")
    func inkCentering() {
        // 右と下に寄った外形(描く原点からの位置)
        let ink = Box(x: 0.25, y: 3, width: 12.5, height: 12)
        let box = Box(x: 100, y: 40, width: 17, height: 17)
        let origin = Layout.centeredOrigin(ink: ink, in: box)
        let drawn = Box(x: origin.x + ink.x, y: origin.y + ink.y, width: ink.width, height: ink.height)
        #expect(abs((drawn.x - box.x) - (box.maxX - drawn.maxX)) <= 1)
        #expect(abs((drawn.y - box.y) - (box.maxY - drawn.maxY)) <= 1)
    }
}
