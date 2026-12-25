import HajimeDomain
import Testing

/// 期待するかなは，配列の作者の説明にある打ち方の例から書き写したもの
@Suite("ローマ字の表のプリセット ACT・DvorakJP・gACT10・SKY 配列")
struct RomajiTableExtendedTests {
    private func read(_ keys: String, _ choice: RomajiTableChoice) -> String {
        var composition = Composition(table: RomajiTable.selected(choice, rows: [], additions: []))
        for key in keys { composition.insertRomaji(key) }
        return composition.conversionReading
    }

    @Test("ACT: 総合解説書の例のとおりに打てる", arguments: [
        ("caco", "かこ"), ("cicu", "きく"), ("co'ca", "こっか"), ("ce'ca", "けっか"), ("mo-tularuto", "もーつぁると"),
        ("cgoca", "きょか"), ("zmousha", "じょうしゃ"), ("shathou", "しゃちょう"), ("gracu", "ぎゃく"), ("bvouci", "びょうき"),
        ("ha'pnou", "はっぴょう"), ("shogroumuzmou", "しょぎょうむじょう"), ("faito", "ふぁいと"), ("vo-caru", "ゔぉーかる"),
        ("twi-pa-twi", "てぃーぱーてぃ"), ("dbisucu", "でぃすく"), ("twu-toriaru", "てゅーとりある"), ("wmo-ta-", "うぉーたー"),
        ("tulita-", "つぃたー"), ("culwarute'to", "くゎるてっと"),
        ("c;zj", "かんぜん"), ("bqzx", "ぼんじん"), ("dqf;", "どんふぁん"), (";zj", "あんぜん"), ("qsj", "おんせん"),
        ("c,c,s.", "こうこうせい"), ("d,s,c'", "どうそうかい"), ("c'zm,", "かいじょう"), ("h,s,", "ほうそう"), ("ypshp", "ゆうしゅう"),
        ("yoyg", "よゆう"), ("yhbune", "ゆぶね"), ("pspdrusu", "ぱぴるす"), ("co'ptpz", "こっぺぱん"), ("pbpv", "ぴんぽん"),
        ("ssgl", "しょうぎょう"), ("ntzz", "にゅうじょう"), ("fczmq", "ふゅーじょん"), ("wznxgu", "うぉーにんぐ"),
        ("shtzz", "しゅつじょう"), ("cgrrgr", "きょくりょく"), ("grlzz", "ぎゃくじょう"), ("shnbutu", "しょくぶつ"),
        ("shhshs", "しゅくしゃく"), ("zmmzmo", "じゅくじょ"), ("yoys", "よやく"), ("hrhr", "ひとりひとり"), ("tlbt", "とくべつ"),
        ("cdmr", "かたまる"), ("ndtdctnc", "などということについて"),
    ])
    func act(keys: String, expected: String) {
        #expect(read(keys, .act) == expected)
    }

    @Test("DvorakJP: か行は c，拗音は n か h，二重母音と「ん」は 1 打．ふつうの綴りも打てる", arguments: [
        ("cacicuceco", "かきくけこ"), ("cna", "きゃ"), ("rha", "りゃ"), ("hna", "ひゃ"), ("nha", "にゃ"), ("sho", "しょ"), ("cha", "ちゃ"),
        ("hq", "ほん"), ("c;z.", "かんぜい"), ("t,cn,", "とうきょう"), ("tn,", "ちょう"), ("kyou", "きょう"), ("gakkou", "がっこう"), ("lha", "ゃ"),
    ])
    func dvorakJP(keys: String, expected: String) {
        #expect(read(keys, .dvorakJP) == expected)
    }

    @Test("gACT10: 作者の表のとおりに打てる．標準の綴りは入らない", arguments: [
        ("a", "あ"), ("ia", "か"), ("iua", "きゃ"), ("ip", "きょう"), ("ll", "ん"), ("ralarg", "ぁなぃ"), ("ks;;", "としょう"), ("jl;", "ひゃく"),
        ("ih", "かた"), ("k.kd", "いただて"), (":", "ー"), ("w", "、"), ("e", "。"), ("rqha", "っただ"), (",ja", "わく"),
    ])
    func gACT10(keys: String, expected: String) {
        #expect(read(keys, .gACT10) == expected)
    }

    @Test("gACT10: 子音のキーを打つと，続きを待つあいだ「か行」のように見せる")
    func gACT10Pending() {
        var composition = Composition(table: .gACT10(adding: []))
        composition.insertRomaji("i")
        #expect(composition.pending == "か行")
        composition.insertRomaji("u")
        #expect(composition.pending == "きy")
        composition.insertRomaji("p")
        #expect(composition.conversionReading == "きゃく")
    }

    @Test("SKY 配列: 左手の子音と右手の母音．二重母音と「ん」は 1 打", arguments: [
        ("fjflfhf;fk", "かきくけこ"), ("fgj", "きゃ"), ("su", "たい"), ("si", "とう"), ("s,", "とん"), ("dgi", "しょう"), ("ffk", "っこ"), ("aa", "ん"),
        ("ajffk", "なっこ"), ("j:q", "あー、"), ("zj:o", "ぱー。"), ("^gj", "ゃ"),
    ])
    func sky(keys: String, expected: String) {
        #expect(read(keys, .sky) == expected)
    }

    @Test("50 音・濁音・半濁音・小さいかなをすべて打てる", arguments: [RomajiTableChoice.act, .dvorakJP, .gACT10, .sky])
    func coversAllKana(choice: RomajiTableChoice) {
        let outputs = Set(RomajiTable.selected(choice, rows: [], additions: []).entries.values)
        // gACT10 の「っ」は，作者の表のとおり r を打った打ちかけのまま入る
        let kana = "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんがぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽぁぃぅぇぉゃゅょー"
            + (choice == .gACT10 ? "" : "っ")
        for character in kana { #expect(outputs.contains(String(character)), "\(choice) \(character)") }
        if choice == .gACT10 { #expect(read("rka", .gACT10) == "った") }
    }

    @Test("利用者が足した綴りを重ねる．同じ綴りは利用者のものを使う", arguments: [RomajiTableChoice.act, .dvorakJP, .gACT10, .sky])
    func additions(choice: RomajiTableChoice) {
        let table = RomajiTable.selected(choice, rows: [], additions: [RomajiRule(keys: "bbb", kana: "ばばば")])
        #expect(table.entries["bbb"] == "ばばば")
        #expect(table.isCustom)
        #expect(table.rejectedRowCount == 0)
    }

    @Test("ACT と DvorakJP は，キー配列を選んでいなければ Dvorak で打つ．選んでいれば，その配列のまま")
    func assumedLayout() {
        var settings = Settings()
        #expect(settings.typingLayout == .system)
        settings.romajiTable = .act
        #expect(settings.typingLayout == .dvorak)
        settings.keyboardLayout = .us
        #expect(settings.typingLayout == .us)
        settings.keyboardLayout = .system
        settings.romajiTable = .gACT10
        #expect(settings.typingLayout == .system)
        settings.romajiTable = .dvorakJP
        settings.inputStyle = .kana
        #expect(settings.typingLayout == .system)
    }
}

@Suite("OS が持たない英字のキー配列")
struct LetterLayoutTests {
    private func typed(_ keys: String, _ layout: KeyboardLayout, shift: Bool = false, capsLock: Bool = false) throws -> String {
        let table = try #require(layout.letterLayout)
        return String(keys.compactMap { table.character(forKey: String($0), shift: shift, capsLock: capsLock) })
    }

    @Test("上段・中段・下段の文字は，手のずれの補正の表と同じ", arguments: [
        (KeyboardLayout.onishi, KeyboardGeometry.onishi), (.colemakDH, .colemakDH), (.workman, .workman), (.tomisuke, .tomisuke),
    ])
    func matchesGeometry(layout: KeyboardLayout, geometry: KeyboardGeometry) throws {
        for (row, keys) in ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"].enumerated() {
            let expected = keys.indices.enumerated().compactMap { column, _ in geometry.character(at: .init(row: row, column: column)) }
            #expect(try typed(keys, layout) == String(expected))
        }
    }

    @Test("Shift と大文字のロック．ロックは英字にだけ効く")
    func shiftAndCapsLock() throws {
        #expect(try typed("qwer-", .onishi, shift: true) == "QLU<?")
        #expect(try typed("qwer-", .onishi, capsLock: true) == "QLU,/")
        #expect(try typed("q", .onishi, shift: true, capsLock: true) == "q")
    }

    @Test("Tomisuke 配列: 数字の 1 と「@」を入れ替え，「/」は ろ のキー(US 配列では「`」のキー)に置く")
    func tomisuke() throws {
        #expect(try typed("1q:_`]", .tomisuke) == "@1f//:")
        #expect(try typed("_-", .tomisuke, shift: true) == "?}")
    }

    @Test("OS の配列に切り替えて打つ配列は表を持たない")
    func systemLayouts() {
        for layout in [KeyboardLayout.system, .abc, .us, .dvorak, .dvorakQwertyCommand, .colemak] { #expect(layout.letterLayout == nil) }
    }
}
