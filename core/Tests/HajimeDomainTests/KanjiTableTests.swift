import HajimeDomain
import Testing

/// 漢字のパレットのデータ(R-26)．データの読み方と，部首・画数・読みからの引き方を確かめる
@Suite("漢字のパレットのデータ")
struct KanjiTableTests {
    static let text = """
        # 注記の行は読まない
        radical\t9\t2\t人\t亻\tひと|にんべん
        radical\t85\t4\t水\t氵|氺\tみず|さんずい
        radical\t195\t11\t魚\t\tうお|うおへん
        radical\t214\t17\t龠\t\tやく
        人\t9\t0\t2\tじん|にん\tひと
        休\t9\t4\t6\tきゅう\tやすむ|やすまる
        作\t9\t5\t7\tさく|さ\tつくる
        水\t85\t0\t4\tすい\tみず
        魚\t195\t0\t11\tぎょ\tうお|さかな
        鮪\t195\t6\t17\tい|ゆう\tまぐろ|しび
        鮭\t195\t6\t17\tけい|かい\tさけ
        鯖\t195\t8\t19\tせい\tさば
        鯛\t195\t8\t19\tちょう\tたい
        鱚\t195\t12\t23\t\tきす
        """

    let table = KanjiTable(text: text)

    @Test("部首の行と漢字の行を読み，漢字のある部首だけを番号の順に持つ")
    func parses() {
        #expect(table.radicals.map(\.text) == ["人", "水", "魚"])
        #expect(table.radical(85) == KanjiRadical(number: 85, strokes: 4, text: "水", variants: ["氵", "氺"], names: ["みず", "さんずい"]))
        #expect(table.kanji.count == 10)
        #expect(table.kanji(for: "鯖") == Kanji(text: "鯖", radical: 195, residualStrokes: 8, strokes: 19, onReadings: ["せい"], kunReadings: ["さば"]))
        #expect(table.kanji(for: "鱚")?.onReadings == [])
        #expect(table.kanji(for: "鰯") == nil)
        #expect(KanjiTable().isEmpty)
    }

    @Test("形の合わない行・部首の行の無い部首の漢字・同じ字の 2 つ目は飛ばす")
    func skipsBrokenRows() {
        let broken = KanjiTable(text: """
            radical\t195\t11\t魚\t\tうお
            radical\t195\t11\t鱼\t\tうお
            radical\t0\t1\t一\t\tいち
            radical\t1\t1\t一二\t\tいち
            魚\t195\t0\t11\tぎょ\tうお
            魚\t195\t0\t12\tぎょ\tさかな
            鯖\t195\t八\t19\tせい\tさば
            鯛\t195\t8\t19
            休\t9\t4\t6\tきゅう\tやすむ
            鮪鮭\t195\t6\t17\tい\tまぐろ
            新しい列\t増えた行
            """)
        #expect(broken.radicals.map(\.text) == ["魚"])
        #expect(broken.kanji == [Kanji(text: "魚", radical: 195, residualStrokes: 0, strokes: 11, onReadings: ["ぎょ"], kunReadings: ["うお"])])
    }

    @Test("部首の漢字は部首を除いた画数の順，総画数の漢字は部首の番号の順に並べる")
    func groups() {
        #expect(table.kanji(inRadical: 195).map(\.text) == ["魚", "鮪", "鮭", "鯖", "鯛", "鱚"])
        #expect(table.kanji(inRadical: 9).map(\.residualStrokes) == [0, 4, 5])
        #expect(table.kanji(inRadical: 1).isEmpty)
        #expect(table.strokeCounts == [2, 4, 6, 7, 11, 17, 19, 23])
        #expect(table.kanji(withStrokes: 19).map(\.text) == ["鯖", "鯛"])
        // データの順が部首の順でなくても，部首の番号の順に並べる
        let mixed = KanjiTable(radicals: table.radicals, kanji: [
            Kanji(text: "鮎", radical: 195, residualStrokes: 5, strokes: 16), Kanji(text: "澪", radical: 85, residualStrokes: 13, strokes: 16),
            Kanji(text: "儒", radical: 9, residualStrokes: 14, strokes: 16),
        ])
        #expect(mixed.kanji(withStrokes: 16).map(\.text) == ["儒", "澪", "鮎"])
    }

    @Test("読みが同じ漢字を先に，読みが語で始まる漢字をあとに，画数の少ない順に並べる．音読みも訓読みもひらがなで探す")
    func searchesByReading() {
        func found(_ kana: String) -> [String] { table.search(PaletteSearch.Query(typed: "", kana: kana)).map(\.text) }
        #expect(found("さば") == ["鯖"])
        // 「さ」は 作 の音読みと同じ．鮭・魚・鯖 は訓読みが「さ」で始まる(画数の少ない順)
        #expect(found("さ") == ["作", "魚", "鮭", "鯖"])
        // 読みの区切りに使う字では当たらない．濁点を分けて書いた読みは，1 字の読みと同じに扱う
        #expect(found("|").isEmpty && found("\t").isEmpty && found("さば|").isEmpty)
        #expect(found("さは\u{3099}") == ["鯖"])
        // 同じ当たり方なら画数の少ない順，同じ画数ならデータの順
        #expect(found("い") == ["鮪"])
        #expect(found("き") == ["休", "鱚"])
        #expect(found("ひと") == ["人"])
        // カタカナで渡しても同じ
        #expect(found("サバ") == ["鯖"])
        #expect(found("ん").isEmpty)
        #expect(table.search(PaletteSearch.Query(typed: "saba", kana: "")).isEmpty)
        #expect(table.search(PaletteSearch.Query(typed: "")).isEmpty)
        #expect(table.search(PaletteSearch.Query(typed: "", kana: "さ"), limit: 2).map(\.text) == ["作", "魚"])
    }

    @Test("探す語に漢字そのものがあれば，その漢字を先頭に出す")
    func searchesByCharacter() {
        #expect(table.search(PaletteSearch.Query(typed: "鯛")).map(\.text) == ["鯛"])
        #expect(table.search(PaletteSearch.Query(typed: "鯛鯖鯛")).map(\.text) == ["鯛", "鯖"])
        #expect(table.search(PaletteSearch.Query(typed: "鰯")).isEmpty)
    }
}
