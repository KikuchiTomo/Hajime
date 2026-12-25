import Foundation
import Testing
@testable import HajimeDomain

private let azik = RomajiTable.azik(adding: [])

private func compose(_ keys: String, table: RomajiTable = azik) -> Composition {
    var composition = Composition(table: table)
    for key in keys { composition.insertRomaji(key) }
    return composition
}

/// AZIK の表(RomajiTable+AZIK.swift)．期待するかなは，作者の解説書
/// (http://hp.vector.co.jp/authors/VA002116/azik/azikinfo.htm)の表と例から書き写したもの
@Suite("ローマ字の表のプリセット AZIK")
struct RomajiTableAZIKTests {
    private func expectReading(_ keys: String, _ reading: String) {
        let composition = compose(keys)
        #expect(composition.conversionReading == reading, "\(keys)")
        #expect(composition.isSettled, "\(keys)")
        #expect(!composition.containsInvalidRomaji, "\(keys)")
        #expect(composition.rawKeys == keys)
    }

    // MARK: - 表の形

    @Test("R-05: AZIK の行はどれも表の行の形に合い，表に入らない行も，当たり続ける行も無い")
    func tableShape() {
        #expect(azik.resolution == .tableDriven)
        #expect(azik.isCustom)
        #expect(azik.rejectedRowCount == 0)
        #expect(RomajiTable.azikRows.allSatisfy { $0.isValidRow })
        #expect(RomajiTable.azikRows.allSatisfy { $0.keys.count <= 4 && $0.kana.count <= 4 })
        // 同じ入力の行は無く，どの行も表に入っている
        #expect(Set(RomajiTable.azikRows.map(\.keys)).count == RomajiTable.azikRows.count)
        #expect(azik.entries.count == RomajiTable.azikRows.count)
        for row in RomajiTable.azikRows {
            #expect(azik.entries[row.keys] == row.kana)
        }
        // 「次の入力」を持つのは，標準の表から残した促音の行だけ
        #expect(Set(azik.nexts.keys) == ["bb", "cc", "ff", "gg", "ll", "mm", "vv", "ww", "xx", "yy", "tc"])
        #expect(RomajiTable.azikSpecificationRows.allSatisfy { $0.next.isEmpty })
        #expect(RomajiTable.azikSpecificationRows.count == 459)
        #expect(RomajiTable.azikRows.count == 631)
    }

    @Test("R-05: ほかの綴りの途中にもなる綴りは「n」だけ．AZIK の行は次のキーを待たずにかなになる")
    func noRowWaits() {
        #expect(azik.entries.keys.filter(azik.isPrefix) == ["n"])
    }

    @Test("R-05: 標準の表から外すのは，AZIK の行の入力で始まる綴りだけ")
    func removedStandardRows() {
        let standard = Set(RomajiTable.standard.entries.keys).union(RomajiTable.standardResolutionRows.map(\.keys))
        let removed = standard.subtracting(azik.entries.keys)
        let expected = ["sh", "ch", "th", "dh", "tw", "dw"].flatMap { prefix in "aiueo".map { "\(prefix)\($0)" } }
            + ["kwa", "gwa", "xwa", "qa", "qi", "qu", "qe", "qo", "qq"]
        #expect(removed == Set(expected))
    }

    // MARK: - 解説書の行

    @Test("R-05: 撥音拡張(母音キーの下の z・k・j・d・l)と，あ段の互換キー n", arguments: [
        ("kzji", "かんじ"), ("sdsw", "せんせい"), ("nkgd", "にんげん"), ("kltl", "こんとん"), ("tdkk", "てんきん"), ("gjtq", "ぐんたい"),
        ("hlya", "ほんや"), ("bjka", "ぶんか"), ("pzda", "ぱんだ"), ("zkzl", "じんぞん"), ("yjyl", "ゆんよん"), ("fzfkfjfdfl", "ふぁんふぃんふんふぇんふぉん"),
        ("wzwkwdwl", "わんうぃんうぇんうぉん"), ("mzmkmjmdml", "まんみんむんめんもん"), ("rzrkrjrdrl", "らんりんるんれんろん"),
        ("sndn", "さんだん"), ("gnkn", "がんかん"), ("wnwn", "わんわん"), ("tnhn", "たんはん"), ("rnzn", "らんざん"), ("bnpn", "ばんぱん"), ("ynfn", "やんふぁん"),
    ])
    func hatsuon(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 二重母音拡張(q → あい，h → うう，w → えい，p → おう)．フォーとウォーは長音記号", arguments: [
        ("kqsq", "かいさい"), ("khki", "くうき"), ("tpkyp", "とうきょう"), ("gwnp", "げいのう"), ("hpsp", "ほうそう"), ("zhdq", "ずうだい"),
        ("mqnw", "まいねい"), ("yqyhyp", "やいゆうよう"), ("rqrhrwrp", "らいるうれいろう"), ("bqbhbwbp", "ばいぶうべいぼう"), ("pqphpwpp", "ぱいぷうぺいぽう"),
        ("fqru", "ふぁいる"), ("fhfw", "ふうふぇい"), ("wqwq", "わいわい"), ("wpta-", "うぉーたー"), ("fpku", "ふぉーく"), ("dhdw", "づうでい"),
    ])
    func diphthong(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 「;」で「っ」，「q」で「ん」，「:」で「ー」．nn と - もそのまま使える", arguments: [
        ("a;", "あっ"), ("pika;", "ぴかっ"), ("ka;ta", "かった"), ("ki;te", "きって"), ("za;si", "ざっし"),
        ("aq", "あん"), ("iq", "いん"), ("uq", "うん"), ("eq", "えん"), ("oq", "おん"), ("qq", "んん"), ("aqi", "あんい"),
        ("konnnitiha", "こんにちは"), ("annai", "あんあい"),
        ("se:ta:", "せーたー"), ("ko-hi-", "こーひー"), ("n;", "んっ"),
    ])
    func singleKeys(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: シャ行は x，チャ行は c．拗音の y は g でも打て，続けて拡張キーも打てる", arguments: [
        ("xa", "しゃ"), ("xu", "しゅ"), ("xe", "しぇ"), ("xo", "しょ"), ("ca", "ちゃ"), ("cu", "ちゅ"), ("ce", "ちぇ"), ("co", "ちょ"),
        ("kqxa", "かいしゃ"), ("oca", "おちゃ"), ("kga", "きゃ"), ("kgu", "きゅ"), ("kgo", "きょ"), ("nga", "にゃ"), ("hgu", "ひゅ"), ("mgo", "みょ"), ("pgo", "ぴょ"),
        ("kgp", "きょう"), ("ngz", "にゃん"), ("ngn", "にゃん"), ("nghjpkd", "にゅうじょうけん"), ("nyhjpkd", "にゅうじょうけん"),
        ("xzxnxjxdxl", "しゃんしゃんしゅんしぇんしょん"), ("cqchcwcp", "ちゃいちゅうちぇいちょう"), ("jzjnjjjdjl", "じゃんじゃんじゅんじぇんじょん"),
        ("jqjhjwjp", "じゃいじゅうじぇいじょう"), ("ryprypri", "りょうりょうり"), ("gyhnyh", "ぎゅうにゅう"), ("byzpyl", "びゃんぴょん"),
        ("czto", "ちゃんと"), ("xhmatu", "しゅうまつ"), ("jjbi", "じゅんび"), ("syhzyh", "しゅうじゅう"), ("tyhhgp", "ちゅうひょう"), ("mgpzi", "みょうじ"),
    ])
    func youon(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 単独の小さいかなは l を前に置く．ティ・ディ・ウォは子音キーの下のキーを挟む", arguments: [
        ("kulwa", "くゎ"), ("la", "ぁ"), ("lyu", "ゅ"), ("ltu", "っ"), ("tgi", "てぃ"), ("tgu", "とぅ"), ("dci", "でぃ"), ("dcu", "どぅ"), ("wso", "うぉ"),
        ("pa-tgi-", "ぱーてぃー"), ("dcisuku", "でぃすく"), ("wsltgk", "うぉんてぃん"), ("vqorin", "ゔぁいおりん"),
    ])
    func foreignSounds(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 特殊拡張(解説書の表の 27 個)", arguments: [
        ("kt", "こと"), ("st", "した"), ("tt", "たち"), ("ht", "ひと"), ("wt", "わた"), ("mn", "もの"), ("ms", "ます"), ("ds", "です"),
        ("km", "かも"), ("tm", "ため"), ("dm", "でも"), ("kr", "から"), ("sr", "する"), ("tr", "たら"), ("nr", "なる"), ("yr", "よる"),
        ("rr", "られ"), ("zr", "ざる"), ("mt", "また"), ("tb", "たび"), ("nb", "ねば"), ("bt", "びと"), ("gr", "がら"), ("gt", "ごと"),
        ("nt", "にち"), ("dt", "だち"), ("wr", "われ"),
    ])
    func specialExtensions(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 同指打鍵互換キー(母音キーの代わりに f)と，打ちにくいパターンの別の打ち方", arguments: [
        ("kf", "き"), ("jf", "じゅ"), ("hf", "ふ"), ("yf", "ゆ"), ("mf", "む"), ("nf", "ぬ"), ("df", "で"), ("cf", "ちぇ"), ("pf", "ぽん"),
        ("wf", "わい"), ("sf", "さい"), ("ss", "せい"), ("zc", "ざ"), ("zv", "ざい"), ("zf", "ぜ"), ("zx", "ぜい"),
    ])
    func compatibilityKeys(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    // MARK: - 標準の綴り

    @Test("R-05: 解説書が決めていない標準の綴りは，そのまま使える", arguments: [
        ("kyouha", "きょうは"), ("tsukue", "つくえ"), ("zyouzu", "じょうず"), ("jisyo", "じしょ"), ("fuji", "ふじ"), ("ryokou", "りょこう"),
        ("kan'i", "かんい"), ("kana", "かな"), ("kan", "かん"), ("nyuusu", "にゅうす"), ("sinsetu", "しんせつ"), ("xtu", "っ"), ("ci", "し"), ("xi", "ぃ"),
        ("z.", "…"), ("z/", "・"), ("dyuwhi", "ぢゅうぃ"),
    ])
    func standardSpellings(keys: String, reading: String) {
        let composition = compose(keys)
        #expect(composition.conversionReading == reading, "\(keys)")
    }

    @Test("R-05: AZIK が別の読みにした綴りは AZIK の読みになる(sh・ch・子音の重ね打ち・n + 拡張キー)", arguments: [
        ("sha", "すうあ"), ("chi", "ちゅうい"), ("katta", "かたちあ"), ("kippu", "きぽうう"), ("zassi", "ざせいい"), ("beddo", "べでんお"),
        ("kanji", "かぬんい"), ("gakkou", "がきんおう"), ("sinbun", "しねばうん"), ("xn", "しゃん"), ("zh", "ずう"), ("zk", "じん"), ("qa", "んあ"), ("kwa", "けいあ"),
    ])
    func redefinedSpellings(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    @Test("R-05: 促音は「;」．AZIK が使っていない子音の重ね打ちは，標準の表と同じく促音になる", arguments: [
        ("ka;ta", "かった"), ("ki;pu", "きっぷ"), ("be;do", "べっど"), ("za;si", "ざっし"), ("i;xo", "いっしょ"), ("ma;ca", "まっちゃ"),
        ("baggu", "ばっぐ"), ("hobbi-", "ほっびー"), ("matca", "まっちゃ"), ("sofuffa", "そふっふぁ"), ("ammo", "あっも"),
    ])
    func sokuon(keys: String, reading: String) {
        expectReading(keys, reading)
    }

    // MARK: - 文

    @Test("R-05: AZIK の拡張キーと標準の綴りを混ぜて文を打てる", arguments: [
        ("kyphaiitdkidsne", "きょうはいいてんきですね"),
        ("watasihagakuseids", "わたしはがくせいです"),
        ("kzjiwokakuktgadekims", "かんじをかくことができます"),
        ("nihlgonoktbawobdkypsr", "にほんごのことばをべんきょうする"),
        ("a;,zu;toiikzji", "あっ,ずっといいかんじ"),
    ])
    func sentences(keys: String, reading: String) {
        let composition = compose(keys.filter { $0 != "," })
        #expect(composition.conversionReading == reading.filter { $0 != "," })
    }

    // MARK: - 消す

    @Test("R-05: 綴りの途中で消すと打ちかけが 1 キー戻り，続きを打ち直せる")
    func backspaceMidSequence() {
        var composition = compose("ky")
        composition.deleteBackward()
        #expect(composition.pending == "k")
        composition.insertRomaji("z")
        #expect(composition.conversionReading == "かん")

        composition = compose("kzng")
        #expect(composition.kana == "かん")
        #expect(composition.pending == "ng")
        composition.deleteBackward()
        composition.deleteBackward()
        #expect(composition.displayReading == "かん")
        for key in "ji" { composition.insertRomaji(key) }
        #expect(composition.conversionReading == "かんじ")

        // かなになったあとは 1 文字ずつ消える
        composition = compose("kz")
        composition.deleteBackward()
        #expect(composition.displayReading == "か")
        composition.insertRomaji("q")
        #expect(composition.conversionReading == "かん")
    }

    // MARK: - 設定

    @Test("R-05: AZIK を選ぶと AZIK の表．足した綴りは重ね，同じ入力は足した綴りを使う．カスタムの表の行は使わない")
    func selection() {
        let rows = [RomajiRule(keys: "kz", kana: "カスタム")]
        let plain = RomajiTable.selected(.azik, rows: rows, additions: [])
        #expect(plain.entries == azik.entries)
        #expect(plain.isCustom)
        let additions = [RomajiRule(keys: "wyi", kana: "ゐ"), RomajiRule(keys: "kt", kana: "かた"), RomajiRule(keys: "KA", kana: "か"),
                         RomajiRule(keys: "vv", kana: "っ", next: "k")]
        let table = RomajiTable.selected(.azik, rows: rows, additions: additions)
        #expect(table.rejectedRowCount == 1)
        #expect(table.isCustom)
        #expect(compose("wyikzkt", table: table).conversionReading == "ゐかんかた")
        #expect(compose("vva", table: table).conversionReading == "っか")
        // 標準を選んだ表には AZIK の行は入らない
        #expect(RomajiTable.selected(.standard, rows: rows, additions: []).entries["kz"] == nil)
    }

    @Test("R-05: AZIK の選択は書いて読み戻すと同じ．知らない表の名前は標準になる")
    func settingsRoundTrip() throws {
        var settings = Settings()
        settings.romajiTable = .azik
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(Settings.self, from: data).romajiTable == .azik)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["romajiTable"] as? String == "azik")
        #expect(RomajiTableChoice(rawValue: "azik") == .azik)
        let unknown = try JSONDecoder().decode(Settings.self, from: Data(#"{"romajiTable":"azik2","customRomaji":[{"keys":"wyi","kana":"ゐ"}]}"#.utf8))
        #expect(unknown.romajiTable == .standard)
        #expect(unknown.customRomaji == [RomajiRule(keys: "wyi", kana: "ゐ")])
        #expect(RomajiTableChoice.allCases == [.standard, .azik, .act, .dvorakJP, .gACT10, .sky, .tsuki, .custom])
    }
}
