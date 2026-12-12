import HajimeDomain
import Testing

/// 期待するかなは，公開されている配列図(http://jisx6004.client.jp/tsuki.html の 2-263 式)から書き写したもの
@Suite("ローマ字の表のプリセット 月配列 2-263 式")
struct RomajiTableTsukiTests {
    private func read(_ keys: String, rules: [RomajiRule] = []) -> Composition {
        var composition = Composition(table: RomajiTable.tsuki(adding: rules))
        for key in keys { composition.insertRomaji(key) }
        return composition
    }

    @Test("そのまま打つかなは，配列図の 1 段目と同じ", arguments: [
        ("qwertyuiop@", "そこしてょつんいのりち"), ("as", "はか"), ("fghj", "とたくう"), (";:", "きれ"), ("zxcvbnm", "すけになさっる"), ("_", "・"),
        // US 配列のキーボードで「@」「:」と同じ位置にあるキー
        ("['", "ちれ"),
    ])
    func plain(keys: String, expected: String) {
        #expect(read(keys).conversionReading == expected)
    }

    @Test("シフトのキーのあとに打つかなは，配列図の 2 段目と同じ．どちらのシフトでも同じかなになる", arguments: [
        ("qwertyuiop@", "ぁひほふめぬえみやぇ「"), ("asdfghjkl;:", "ぃをらあよまおもわゆ」"), ("zxcvbnm,./", "ぅへせゅゃむろねーぉ"),
    ])
    func shifted(keys: String, expected: String) {
        for shift in ["d", "k"] {
            #expect(read(keys.map { shift + String($0) }.joined()).conversionReading == expected)
        }
    }

    @Test("濁点と半濁点は前のかなと合わせる．合わせられなければ記号のまま残す", arguments: [
        ("sl", "が"), ("al", "ば"), ("a/", "ぱ"), ("jl", "ゔ"), ("slwl", "がご"), ("dwl", "び"), ("ul", "ん゛"), ("l", "゛"),
    ])
    func marks(keys: String, expected: String) {
        #expect(read(keys).conversionReading == expected)
    }

    @Test("文を打てる", arguments: [
        ("idlsdgl", "いわかよ゛"), ("ka;kjewl", "ぃきおしご"), ("flhfl", "どくど"), ("wuxrlfldfsldmj", "こんけでどあがろう"),
    ])
    func sentences(keys: String, expected: String) {
        #expect(read(keys).conversionReading == expected)
    }

    @Test("シフトのキーだけを打つと次のキーを待ち，Backspace で取り消せる．合わせたかなは 1 回で消える")
    func backspace() {
        var composition = read("sd")
        #expect(composition.kana == "か")
        #expect(composition.pending == "d")
        composition.deleteBackward()
        #expect(composition.conversionReading == "か")
        composition.insertRomaji("l")
        #expect(composition.conversionReading == "が")
        composition.deleteBackward()
        #expect(composition.isEmpty)
    }

    @Test("50 音・濁音・半濁音・小さいかなをすべて打てる")
    func coversAllKana() {
        let outputs = RomajiTable.tsuki(adding: []).entries.values.joined()
        for kana in "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんぁぃぅぇぉゃゅょっー゛゜" {
            #expect(outputs.contains(kana), "\(kana)")
        }
    }

    @Test("利用者が足した綴りを重ねられる")
    func additions() {
        #expect(read("q", rules: [RomajiRule(keys: "q", kana: "ん")]).conversionReading == "ん")
    }

    @Test("ほかの表では，濁点の出力を前のかなと合わせない")
    func otherTables() {
        var composition = Composition(table: RomajiTable(rows: [RomajiRule(keys: "k", kana: "か"), RomajiRule(keys: "l", kana: "゛")]))
        for key in "kl" { composition.insertRomaji(key) }
        #expect(composition.conversionReading == "か゛")
    }
}
