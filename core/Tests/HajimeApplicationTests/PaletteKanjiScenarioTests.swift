import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 漢字のパレット(R-26)．部首と画数の索引から漢字のマス目へ進む操作と，読みで探す操作から，出すパレットと入れる文字を確かめる
@MainActor
@Suite("漢字のパレット")
struct PaletteKanjiScenarioTests {
    /// 部首は 一(1 画)・人(2 画)・水(4 画)・魚(11 画)．漢字は 9 字で，総画数は 1・2・4・6・11・17・19
    static let kanji = """
        radical\t1\t1\t一\t\tいち
        radical\t9\t2\t人\t亻\tひと|にんべん
        radical\t85\t4\t水\t氵|氺\tみず|さんずい
        radical\t195\t11\t魚\t\tうお|うおへん
        一\t1\t0\t1\tいち|いつ\tひと|ひとつ
        人\t9\t0\t2\tじん|にん\tひと
        休\t9\t4\t6\tきゅう\tやすむ
        水\t85\t0\t4\tすい\tみず
        魚\t195\t0\t11\tぎょ\tうお|さかな
        鮪\t195\t6\t17\tい|ゆう\tまぐろ|しび
        鮭\t195\t6\t17\tけい\tさけ
        鯖\t195\t8\t19\tせい|しょう\tさば
        鯛\t195\t8\t19\tちょう\tたい
        """

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func harness(settings change: (inout Settings) -> Void = { _ in }, usage: FakePaletteUsageStore = FakePaletteUsageStore(),
                         kanji: String = kanji) -> Harness {
        var settings = DefaultSettings.settings
        settings.paletteColumns = 6
        settings.paletteRows = 3
        change(&settings)
        let now = start
        let catalog = FakePaletteCatalog(PaletteScenarioTests.table, kanji: kanji)
        return Harness(converter: FakeConverter(["かな": [("仮名", nil)]]), settings: settings,
                       palette: { _ in PaletteServices(catalog: catalog, usage: usage, now: { now }, showsSelectionInClient: true) })
    }

    private func openKanji(_ harness: Harness) {
        harness.press(.character("j"), [.control, .option])
    }

    private func texts(_ panel: PalettePanel?) -> [[String]] {
        panel?.rows.map { $0.cells.map(\.text) } ?? []
    }

    private func selectedKind(_ panel: PalettePanel?) -> PaletteItem.Kind? {
        panel?.modes.first { $0.isSelected }?.kind
    }

    private func selectedTab(_ panel: PalettePanel?) -> String? {
        panel?.tabs.first { $0.isSelected }?.title
    }

    @Test("R-26: ⌃⌥J で漢字のパレットを開き，部首と画数の索引を出す．もう一度押すと閉じる")
    func opensIndex() throws {
        let harness = harness()
        harness.type("kana")
        openKanji(harness)
        let panel = try #require(harness.palette)
        #expect(harness.committed == "かな")
        #expect(panel.modes.map(\.title) == ["絵文字", "記号", "顔文字", "漢字"])
        #expect(selectedKind(panel) == .kanji)
        #expect(panel.placeholder == "読みで検索")
        // 説明の欄が絵文字より 1 行分低いので，マス目を 1 行足して 4 行を見せる．部首は部首の画数ごとのまとまり
        #expect(panel.visibleRows == 4)
        #expect(panel.cellsPerRow == 6)
        #expect(texts(panel) == [["一"], ["人"], ["水"], ["魚"]])
        #expect(panel.rowCount == 6)
        #expect(panel.rows.map(\.sectionTitle) == ["部首　1 画", "部首　2 画", "部首　4 画", "部首　11 画"])
        #expect(panel.rows.allSatisfy { $0.startsSection })
        #expect(panel.heading == "部首　1 画")
        #expect(panel.tabs.map(\.title) == ["部首", "画数"])
        #expect(panel.tabs.map(\.symbol) == ["部", "画"])
        #expect(selectedTab(panel) == "部首")
        // 索引のマスは読み上げに部首の名前を出し，説明には部首の画数と名前の読みを出す．入れる文字ではないのでピン留めできない
        #expect(panel.rows.first?.cells.first?.name == "一部")
        #expect(panel.preview == PalettePanel.Preview(text: "一", name: "一部", nameSource: "1 画", readings: ["いち"], canPin: false))
        #expect(panel.hints.map(\.action) == ["開く", "分類", "種類", "閉じる"])
        // 入力先のアプリにキーが効かないよう，選んでいる索引のマスの文字を組み立て中の文字として出す
        #expect(harness.marked.text == "一")
        // 画数のマスは 1 つのまとまりに並べる
        harness.press(.end)
        let strokes = try #require(harness.palette)
        #expect(texts(strokes) == [["水"], ["魚"], ["1", "2", "4", "6", "11", "17"], ["19"]])
        #expect(strokes.heading == "部首　4 画")
        #expect(selectedTab(strokes) == "画数")
        #expect(strokes.rows.last?.cells.first?.name == "19 画")
        #expect(strokes.preview == PalettePanel.Preview(text: "19", name: "19 画", nameSource: "2 字", canPin: false))
        // 開いている種類のキーで閉じる
        openKanji(harness)
        #expect(harness.palette == nil)
        #expect(harness.marked == .empty)
    }

    @Test("R-26: 部首の魚を選ぶと魚部の漢字を部首を除いた画数ごとに並べ，鮪を入れられる")
    func entersRadical() throws {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openKanji(harness)
        for _ in 0..<3 { harness.press(.down) }
        #expect(harness.palette?.preview?.name == "魚部")
        #expect(harness.palette?.preview?.readings == ["うお", "うおへん"])
        harness.press(.enter)
        let panel = try #require(harness.palette)
        #expect(harness.committed.isEmpty)
        #expect(texts(panel) == [["魚"], ["鮪", "鮭"], ["鯖", "鯛"]])
        #expect(panel.rows.map(\.sectionTitle) == ["魚部　部首内 0 画", "魚部　部首内 6 画", "魚部　部首内 8 画"])
        #expect(panel.heading == "魚部　部首内 0 画")
        #expect(panel.selection == PalettePanel.Position(row: 0, column: 0))
        // 索引のタブを出したままにし，進んだ先の索引を選んだ形にする．中身は左へ送る
        #expect(panel.tabs.map(\.title) == ["部首", "画数"])
        #expect(selectedTab(panel) == "部首")
        #expect(panel.motion.content == .next)
        #expect(panel.motion.selectionFrom == nil)
        #expect(panel.hints.map(\.action) == ["入力", "戻る", "分類", "種類", "連続入力", "ピン留め"])
        // Tab で次のまとまり(部首内 6 画)へ移る
        harness.press(.tab)
        let tuna = try #require(harness.palette)
        #expect(tuna.selection == PalettePanel.Position(row: 1, column: 0))
        #expect(tuna.rows[1].cells.first?.name == "鮪 い、ゆう、まぐろ、しび")
        #expect(tuna.preview == PalettePanel.Preview(text: "鮪", name: "魚部 6 画", nameSource: "総画 17 画", codePoints: ["U+9BAA"],
                                                     onReadings: ["イ", "ユウ"], kunReadings: ["まぐろ", "しび"]))
        #expect(harness.marked.text == "鮪")
        harness.press(.enter)
        #expect(harness.committed == "鮪")
        #expect(harness.palette == nil)
        // 選んだ漢字は，ほかの種類と同じくパレットの使い方に記録する．次は漢字のパレットで開く
        #expect(usage.usage.score(of: "鮪", at: start) == 1)
        #expect(usage.usage.lastKind == .kanji)
    }

    @Test("R-26: Esc と ⌫ で索引へ戻り，進む前に選んでいた索引のマスを選び直す．索引の Esc はパレットを閉じる")
    func returnsToIndex() throws {
        let harness = harness()
        openKanji(harness)
        for _ in 0..<3 { harness.press(.down) }
        harness.press(.enter)
        harness.press(.down)
        harness.press(.escape)
        let index = try #require(harness.palette)
        #expect(texts(index) == [["一"], ["人"], ["水"], ["魚"]])
        #expect(index.selection == PalettePanel.Position(row: 3, column: 0))
        #expect(index.motion.content == .previous)
        #expect(index.hints.last?.action == "閉じる")
        // 画数からも同じ．⌫ で戻ると，画数のマスが見える位置までスクロールしてある
        harness.press(.end)
        harness.press(.left)
        #expect(harness.palette?.preview?.name == "17 画")
        harness.press(.enter)
        #expect(texts(harness.palette) == [["鮪", "鮭"]])
        harness.press(.backspace)
        let back = try #require(harness.palette)
        #expect(back.selection == PalettePanel.Position(row: 4, column: 5))
        #expect(back.visibleSelection != nil)
        #expect(back.preview?.name == "17 画")
        // 索引では ⌫ は何もせず，Esc で閉じる
        harness.press(.backspace)
        #expect(harness.palette?.selection == back.selection)
        harness.press(.escape)
        #expect(harness.palette == nil)
    }

    @Test("R-26: 画数を選ぶとその総画数の漢字を部首ごとに並べ，説明に部首・画数・音読み・訓読み・コードポイントを出す")
    func entersStrokeCount() throws {
        let harness = harness()
        openKanji(harness)
        harness.press(.end)
        harness.press(.enter)
        let panel = try #require(harness.palette)
        #expect(texts(panel) == [["鯖", "鯛"]])
        #expect(panel.heading == "19 画　魚部")
        #expect(selectedTab(panel) == "画数")
        #expect(panel.preview == PalettePanel.Preview(text: "鯖", name: "魚部 8 画", nameSource: "総画 19 画", codePoints: ["U+9BD6"],
                                                      onReadings: ["セイ", "ショウ"], kunReadings: ["さば"]))
        // 部首の違う漢字は，部首ごとのまとまりに分ける
        let mixed = self.harness(kanji: Self.kanji + "\n付\t9\t3\t5\tふ\tつく\n氷\t85\t1\t5\tひょう\tこおり")
        openKanji(mixed)
        mixed.click(.tab(.category(.strokeCounts)))
        #expect(mixed.palette?.preview?.name == "1 画")
        for _ in 0..<3 { mixed.press(.right) }
        #expect(mixed.palette?.preview?.name == "5 画")
        mixed.click(.cell(try #require(mixed.palette?.selection)))
        #expect(texts(mixed.palette) == [["付"], ["氷"]])
        #expect(mixed.palette?.rows.map(\.sectionTitle) == ["5 画　人部", "5 画　水部"])
        // 説明に出す項目は設定に従う．読みを出さなければ音読みと訓読みを，コードポイントを出さなければコードポイントを出さない
        let hidden = self.harness { settings in
            settings.paletteShowsReadings = false
            settings.paletteShowsCodePoints = false
        }
        openKanji(hidden)
        #expect(hidden.palette?.preview == PalettePanel.Preview(text: "一", name: "一部", nameSource: "1 画", canPin: false))
        hidden.press(.enter)
        #expect(hidden.palette?.preview == PalettePanel.Preview(text: "一", name: "一部 0 画", nameSource: "総画 1 画"))
    }

    @Test("R-26: 進んだ先でも索引のタブを押せ，索引へ戻ってそのまとまりへ移る")
    func tabsFromInside() throws {
        let harness = harness()
        openKanji(harness)
        harness.press(.enter)
        #expect(texts(harness.palette) == [["一"]])
        harness.click(.tab(.category(.strokeCounts)))
        let panel = try #require(harness.palette)
        #expect(panel.firstRow == 2)
        #expect(texts(panel) == [["水"], ["魚"], ["1", "2", "4", "6", "11", "17"], ["19"]])
        #expect(panel.selection == PalettePanel.Position(row: 4, column: 0))
        #expect(selectedTab(panel) == "画数")
        // 種類を切り替えて戻っても，見ていた場所のまま
        harness.press(.enter)
        #expect(texts(harness.palette) == [["一"]])
        #expect(harness.palette?.heading == "1 画　一部")
        harness.click(.mode(.emoji))
        harness.click(.mode(.kanji))
        #expect(harness.palette?.heading == "1 画　一部")
    }

    @Test("R-26: 探す欄に読みを打つと音読みと訓読みで漢字を探す．「さば」で鯖を入れられる")
    func searches() throws {
        let harness = harness()
        openKanji(harness)
        harness.type("saba")
        let panel = try #require(harness.palette)
        #expect(panel.query == "さば")
        #expect(texts(panel) == [["鯖"]])
        #expect(panel.heading == "検索結果　1 件")
        #expect(panel.tabs.isEmpty)
        #expect(panel.preview?.kunReadings == ["さば"])
        harness.press(.enter)
        #expect(harness.committed == "鯖")
        // 読みが同じ漢字を先に，読みが語で始まる漢字をあとに出す(「い」は 鮪 の音読みと同じ．一 は「いち」「いつ」で始まる)
        openKanji(harness)
        harness.type("i")
        #expect(texts(harness.palette) == [["鮪", "一"]])
        // 絵文字・記号・顔文字は混ぜない(「えがお」は絵文字と顔文字の読み)
        harness.press(.escape)
        harness.type("egao")
        #expect(texts(harness.palette).isEmpty)
        #expect(harness.palette?.message == PaletteStrings.notFound)
        harness.click(.mode(.emoji))
        #expect(texts(harness.palette).first?.first == "😀")
        // 英数入力でも，ローマ字をかなにして探す
        harness.press(.escape)
        harness.press(.eisu)
        harness.click(.mode(.kanji))
        harness.type("tai")
        #expect(harness.palette?.query == "tai")
        #expect(texts(harness.palette) == [["鯛"]])
    }

    @Test("R-26: 進んだ先で探して語を消すと，見ていた部首の漢字に戻る．次の Esc で索引へ戻る")
    func searchesInsideRadical() throws {
        let harness = harness()
        openKanji(harness)
        for _ in 0..<3 { harness.press(.down) }
        harness.press(.enter)
        harness.type("hito")
        #expect(texts(harness.palette) == [["一", "人"]])
        #expect(harness.palette?.hints.last?.action == "閉じる")
        // 探しているあいだの ⌫ は語を消す
        for _ in 0..<2 { harness.press(.backspace) }
        #expect(harness.palette?.query == "ひ")
        #expect(texts(harness.palette) == [["一", "人"]])
        harness.press(.escape)
        #expect(texts(harness.palette) == [["魚"], ["鮪", "鮭"], ["鯖", "鯛"]])
        #expect(harness.palette?.motion.content == nil)
        harness.press(.escape)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 3, column: 0))
        harness.press(.escape)
        #expect(harness.palette == nil)
    }

    @Test("R-26: ピン留めとよく使う漢字は漢字のパレットにだけ出し，絵文字と記号のピン留めとよく使う文字は漢字のパレットに出さない")
    func shortcuts() throws {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        harness.press(.character("e"), [.control, .option])
        harness.type("thumbsup")
        harness.press(.enter)
        openKanji(harness)
        harness.type("saba")
        harness.press(.enter)
        #expect(harness.committed == "👍鯖")
        // よく使う項目に 鯖 だけを出す
        openKanji(harness)
        #expect(selectedKind(harness.palette) == .kanji)
        #expect(harness.palette?.tabs.map(\.title) == ["よく使う項目", "部首", "画数"])
        #expect(texts(harness.palette).first == ["鯖"])
        #expect(harness.palette?.heading == "よく使う項目")
        harness.click(.mode(.emoji))
        #expect(texts(harness.palette).first == ["👍"])
        harness.click(.mode(.kaomoji))
        #expect(harness.palette?.tabs.map(\.title).contains("よく使う項目") == false)
        // 漢字をピン留めしても，絵文字のパレットには出さない．索引のマスはピン留めできない
        harness.click(.mode(.kanji))
        harness.press(.character("d"), .control)
        #expect(usage.usage.pinned == ["鯖"])
        #expect(harness.palette?.tabs.map(\.title) == ["ピン留め", "よく使う項目", "部首", "画数"])
        #expect(harness.palette?.preview?.isPinned == true)
        #expect(harness.palette?.motion.togglesPin == true)
        harness.press(.tab)
        #expect(harness.palette?.preview?.name == "一部")
        harness.press(.character("d"), .control)
        harness.click(.pin)
        #expect(usage.usage.pinned == ["鯖"])
        harness.click(.mode(.emoji))
        #expect(harness.palette?.tabs.map(\.title).contains("ピン留め") == false)
        // 進んだ先では，ピン留めとよく使う項目のタブから索引へ戻れる
        harness.click(.mode(.kanji))
        harness.click(.tab(.category(.radicals)))
        harness.press(.enter)
        #expect(texts(harness.palette) == [["一"]])
        #expect(harness.palette?.tabs.map(\.title) == ["ピン留め", "よく使う項目", "部首", "画数"])
        harness.click(.tab(.pinned))
        #expect(harness.palette?.preview?.text == "鯖")
        #expect(harness.palette?.selection == PalettePanel.Position(row: 0, column: 0))
        // 絵文字のピン留めは漢字のパレットに出さない
        harness.click(.mode(.emoji))
        harness.press(.character("d"), .control)
        #expect(usage.usage.pinned == ["鯖", "👍"])
        harness.click(.mode(.kanji))
        #expect(texts(harness.palette).first == ["鯖"])
        #expect(texts(harness.palette)[1] == ["鯖"])
    }

    @Test("R-26: 漢字のデータが無ければ，漢字のパレットには何も並べない")
    func emptyTable() {
        let harness = harness(kanji: "")
        openKanji(harness)
        #expect(selectedKind(harness.palette) == .kanji)
        #expect(texts(harness.palette).isEmpty)
        #expect(harness.palette?.tabs.isEmpty == true)
        harness.press(.enter)
        harness.press(.escape)
        #expect(harness.palette == nil)
    }
}
