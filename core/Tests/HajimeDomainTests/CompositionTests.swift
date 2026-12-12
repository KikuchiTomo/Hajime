import Testing
@testable import HajimeDomain

private func compose(_ keys: String) -> Composition {
    var composition = Composition()
    for key in keys { composition.insertRomaji(key) }
    return composition
}

@Suite("ローマ字の組み立て")
struct CompositionTests {
    @Test("n のあとに子音が続いて「ん」になったところも，かなの区切りとして記録する(kissaten + de の ten を英単語とみなさない)")
    func boundaryAfterNasalBeforeConsonant() {
        let composition = compose("kissatende")
        // k i s s a t e n の 8 キーで「きっさてん」の 5 字
        #expect(composition.boundaries.contains(Composition.Boundary(rawCount: 8, kanaCount: 5)))
        #expect(composition.conversionReading == "きっさてんで")
    }

    @Test("R-02: 英字として入れた部分(打ったとおりの英単語・Shift の英字)の直後の区切りから，日本語の打ち間違いを見直す")
    func boundaryAfterEnglish() throws {
        var composition = compose("python")
        composition.freeze(rawStart: 0, kanaStart: 0, keys: "python", as: "python", replaying: "ga")
        #expect(composition.boundaryAfterEnglish == Composition.Boundary(rawCount: 6, kanaCount: 6))
        let prefix = composition.truncated(to: try #require(composition.boundaryAfterEnglish))
        #expect(prefix.displayReading == "python")
        #expect(prefix.rawKeys == "python")

        var shifted = compose("kono")
        for key in "IME" { shifted.insertLiteral(String(key), rawKey: key) }
        for key in "ha" { shifted.insertRomaji(key) }
        #expect(shifted.boundaryAfterEnglish == Composition.Boundary(rawCount: 7, kanaCount: 5))

        // 綴りを直した語(「sride」→「bride」)は日本語の打ち間違いかもしれないので，見直しから外さない
        var corrected = compose("gakusride")
        corrected.freeze(rawStart: 4, kanaStart: 2, keys: "sride", as: "bride", replaying: "")
        #expect(corrected.boundaryAfterEnglish == Composition.Boundary(rawCount: 0, kanaCount: 0))
        // ローマ字として読めずに残った英字(打ち間違い)も外さない
        #expect(compose("simsu").boundaryAfterEnglish == Composition.Boundary(rawCount: 0, kanaCount: 0))
    }

    @Test("よく使う綴り", arguments: [
        ("konnnitiha", "こんにちは"),
        ("hunniki", "ふんいき"),
        ("hannei", "はんえい"),
        ("onnna", "おんな"),
        ("kanji", "かんじ"),
        ("shinnnyuu", "しんにゅう"),
        ("gakkou", "がっこう"),
        ("matcha", "まっちゃ"),
        ("kyou", "きょう"),
        ("thi-", "てぃー"),
        ("fami", "ふぁみ"),
        ("ltu", "っ"),
        ("n'a", "んあ"),
        ("minnna", "みんな"),
        ("tannnin", "たんにん"),
        ("henkann", "へんかん"),
    ])
    func spelling(keys: String, expected: String) {
        #expect(compose(keys).conversionReading == expected)
    }

    @Test("nn は必ず ん．次の母音と組ませない")
    func doubleNIsAlwaysNasal() {
        #expect(compose("onna").conversionReading == "おんあ")
        #expect(compose("konnichiha").conversionReading == "こんいちは")
        #expect(compose("hunniki").displayReading == "ふんいき")
    }

    @Test("標準のローマ字のとおりに読む．nn のあとの母音・や行は あ行・や行 のまま，ん+な行 は nnn で打つ", arguments: [
        ("kannei", "かんえい"),
        ("kannnei", "かんねい"),
        ("kinnenn", "きんえん"),
        ("kinnnenn", "きんねん"),
        ("sinnai", "しんあい"),
        ("onna", "おんあ"),
        ("onnna", "おんな"),
        ("konnnichiha", "こんにちは"),
        ("honnya", "ほんや"),
        ("hon'ya", "ほんや"),
        ("honnnya", "ほんにゃ"),
        ("konnyaku", "こんやく"),
        ("kousinnonegaisimasu", "こうしんおねがいします"),
        ("nihon", "にほん"),
        ("kanji", "かんじ"),
        ("kannji", "かんじ"),
        ("kana", "かな"),
        ("konya", "こにゃ"),
    ])
    func standardNasalSpelling(keys: String, expected: String) {
        #expect(compose(keys).conversionReading == expected)
    }

    @Test("末尾の n は表示では n のまま，変換では ん")
    func trailingN() {
        let composition = compose("henkan")
        #expect(composition.displayReading == "へんかn")
        #expect(composition.conversionReading == "へんかん")
    }

    @Test("R-02: ローマ字として読めない並びは英字のまま残し，印を付ける")
    func invalidRomaji() {
        let composition = compose("python")
        #expect(composition.displayReading == "pyてょn")
        #expect(composition.containsInvalidRomaji)
        #expect(composition.rawKeys == "python")
    }

    @Test("ふつうの綴りには印を付けない")
    func validRomaji() {
        #expect(!compose("sake").containsInvalidRomaji)
    }

    @Test("記号を打ったあとも，打ったキーを残す．記号で分けた部分と，最後の記号より後ろの始まりが分かる")
    func keepsRawKeysAcrossSymbols() {
        var composition = compose("gitwo")
        composition.insertLiteral("、", rawKey: ",")
        for key in "kon" { composition.insertRomaji(key) }
        composition.insertLiteral("。", rawKey: ".")
        for key in "pyt" { composition.insertRomaji(key) }
        #expect(composition.rawKeys == "gitwo,kon.pyt")
        #expect(composition.containsSymbols)
        #expect(composition.finishedRegions.map(\.end.rawCount) == [5, 9])
        #expect(composition.lastRegionStart == .init(rawCount: 10, kanaCount: 7))
        // 記号より前の部分は，英単語を探す部分に入れない
        #expect(composition.tails().map(\.keys) == ["pyt"])
        #expect(composition.tails().map(\.startsFreeRegion) == [true])
    }

    @Test("記号で分けた部分を取り出して英単語を確定させ，元の読みに戻せる．後ろの読みの位置もずれる")
    func replacesRegion() throws {
        var composition = compose("gitwo")
        composition.insertLiteral("、", rawKey: ",")
        for key in "demo" { composition.insertRomaji(key) }
        composition.freeze(rawStart: 6, kanaStart: composition.lastRegionStart.kanaCount, keys: "demo", as: "demo", replaying: "")
        let region = try #require(composition.finishedRegions.first)
        var part = composition.extracting(region)
        #expect(part.kana == "ぎとぉ")
        #expect(part.rawKeys == "gitwo")
        part.freeze(rawStart: 0, kanaStart: 0, keys: "git", as: "git", replaying: "wo")
        #expect(composition.replace(region, with: part) == 1)
        #expect(composition.kana == "gitを、demo")
        #expect(composition.rawKeys == "gitwo,demo")
        #expect(composition.frozenWordKeyRanges == [0..<3, 6..<10])
        #expect(composition.conversionReadingWithFrozenWordsAsKana == "ぎとぉ、でも")
        #expect(composition.frozenReadingEnd == composition.kana.count)
        #expect(composition.lastRegionStart == .init(rawCount: 6, kanaCount: 5))
        // 英単語にした語を，打ったままの読みに戻せる
        #expect(composition.replayedWithoutEnglishWords()?.kana == "ぎとぉ、でも")
    }

    @Test("打ち直した読みには，大文字・数字・記号を打ったときに入れた文字のまま入れる")
    func replaysLiterals() {
        var composition = Composition()
        composition.insertLiteral("Ａ", rawKey: "A")
        for key in "ha" { composition.insertRomaji(key) }
        composition.insertLiteral("（", rawKey: "(")
        composition.insertLiteral("3", rawKey: "3")
        composition.insertLiteral("・", rawKey: "/")
        composition.replaceLastCharacter(with: "/")
        composition.insertLiteral("4", rawKey: "4")
        #expect(composition.replayedWithoutEnglishWords()?.kana == "Ａは（3/4")
    }

    @Test("続けて打った記号を 1 つにまとめても(「->」→「→」)，そのあとの部分を分けられる")
    func mergedSymbolSeparatesRegions() {
        var composition = compose("a-")
        composition.insertLiteral("＞", rawKey: ">")
        for key in "git" { composition.insertRomaji(key) }
        #expect(composition.kana == "あ→ぎ")
        #expect(composition.rawKeys == "a->git")
        #expect(composition.lastRegionStart == .init(rawCount: 3, kanaCount: 2))
        #expect(composition.finishedRegions.map(\.end) == [.init(rawCount: 1, kanaCount: 1)])
    }

    @Test("Backspace で消しても，残った読みに当たる打ったキーを残す")
    func keepsRawKeysAfterBackspace() {
        var composition = compose("kyouhap")
        composition.deleteBackward()
        #expect(composition.rawKeys == "kyouha")
        composition.deleteBackward()
        #expect(composition.kana == "きょう")
        #expect(composition.rawKeys == "kyou")
        for key in "pyt" { composition.insertRomaji(key) }
        #expect(composition.tails(requiresInvalidRomaji: true).map(\.keys).last == "pyt")
        // 記号も消せる
        composition = compose("a")
        composition.insertLiteral("、", rawKey: ",")
        composition.insertRomaji("i")
        composition.deleteBackward()
        composition.deleteBackward()
        #expect(composition.rawKeys == "a")
        #expect(!composition.containsSymbols)
    }

    @Test("確定させた英単語の途中まで消すと，残った綴りの英単語になる．続きのキーは綴りの続きに数える")
    func backspaceInsideFrozenWord() {
        var composition = compose("konopython")
        composition.freeze(rawStart: 4, kanaStart: 2, keys: "python", as: "python", replaying: "")
        composition.deleteBackward()
        #expect(composition.kana == "このpytho")
        #expect(composition.rawKeys == "konopytho")
        #expect(composition.frozenReadingEnd == composition.kana.count)
        composition.insertRomaji("n")
        #expect(composition.tailFromLastFrozenWord?.keys == "python")
    }

    @Test("かなの途中まで消すと(「しゃ」→「し」)，打ったキーとの対応が外れる")
    func backspace() {
        var composition = compose("kya")
        composition.deleteBackward()
        #expect(composition.displayReading == "き")
        #expect(composition.rawKeys == nil)
        composition.deleteBackward()
        #expect(composition.isEmpty)
    }

    @Test("消したキーで決まったかなや英字は，打ちかけのローマ字に戻る(sk → s → sya は しゃ)", arguments: [
        ("mondaisk", "ya", "もんだいしゃ"), ("tt", "a", "た"), ("kank", "a", "かな"), ("ska", "ya", "しゃ"), ("pyth", "on", "pyとん"),
    ])
    func backspaceReopensPending(typed: String, retyped: String, expected: String) {
        var composition = compose(typed)
        composition.deleteBackward()
        for key in retyped { composition.insertRomaji(key) }
        #expect(composition.conversionReading == expected)
    }

    @Test("先頭だけ確定すると残りの読みになる")
    func dropPrefix() {
        var composition = compose("kyouhaame")
        composition.dropReadingPrefix(3)
        #expect(composition.conversionReading == "はあめ")
    }

    @Test("末尾の ん まで確定するとローマ字の残りも消える")
    func dropPrefixWithNasal() {
        var composition = compose("kan")
        composition.dropReadingPrefix(2)
        #expect(composition.isEmpty)
    }
}

@Suite("確定させた英単語")
struct FrozenWordTests {
    private func compose(_ keys: String) -> Composition {
        var composition = Composition()
        for key in keys { composition.insertRomaji(key) }
        return composition
    }

    @Test("打ち間違いの見直しに渡すキーは，打ったままの並び")
    func standardKeys() {
        let composition = compose("honnoyonnde")
        #expect(composition.conversionReading == "ほんおよんで")
        #expect(composition.standardKeys(from: 0) == "honnoyonnde")
        #expect(composition.standardKeys(from: 3) == "noyonnde")
    }

    @Test("綴りを直して確定させた英単語は，変えたキーの数を覚える．打ったとおりの英単語は覚えない")
    func correctedWordKeyEdits() {
        var composition = compose("jvascriptde")
        composition.freeze(rawStart: 0, kanaStart: 0, keys: "jvascript", as: "javascript", replaying: "de")
        #expect(composition.correctedWordKeyEdits == 1)
        var exact = compose("pythonde")
        exact.freeze(rawStart: 0, kanaStart: 0, keys: "python", as: "python", replaying: "de")
        #expect(exact.correctedWordKeyEdits == nil)
    }

    @Test("R-02: ローマ字としても読める英単語を確定させたら，ローマ字として読んだかなに置き換えた読みを返す")
    func frozenWordsAsKana() {
        var composition = compose("demoha")
        composition.freeze(rawStart: 0, kanaStart: 0, keys: "demo", as: "demo", replaying: "ha")
        #expect(composition.conversionReading == "demoは")
        #expect(composition.conversionReadingWithFrozenWordsAsKana == "でもは")
        // 英単語まで消したら，置き換える語は残らない
        for _ in 0..<2 { composition.deleteBackward() }
        #expect(composition.conversionReadingWithFrozenWordsAsKana == nil)
    }

    @Test("R-02: 後ろのかなと合わせてもローマ字として読めない英単語(「python」)と，綴りを直した英単語は置き換えない")
    func frozenWordsNotReadable() {
        var python = compose("pythonha")
        python.freeze(rawStart: 0, kanaStart: 0, keys: "python", as: "python", replaying: "ha")
        #expect(python.conversionReadingWithFrozenWordsAsKana == nil)
        #expect(python.romajiReading(ofReading: 0..<7) == nil)
        var corrected = compose("sride")
        corrected.freeze(rawStart: 0, kanaStart: 0, keys: "sride", as: "bride", replaying: "")
        #expect(corrected.conversionReadingWithFrozenWordsAsKana == nil)
    }

    @Test("R-02: 綴りの途中で終わる英単語(「met」+「やくちゃ」)は，後ろのかなと合わせて読み直す(めちゃくちゃ)")
    func frozenWordEndingInsideSpelling() {
        var composition = compose("kyouhametyakutya")
        composition.freeze(rawStart: 6, kanaStart: 4, keys: "met", as: "met", replaying: "yakutya")
        #expect(composition.conversionReading == "きょうはmetやくちゃ")
        #expect(composition.conversionReadingWithFrozenWordsAsKana == "きょうはめちゃくちゃ")
        var git = compose("gitwotukau")
        git.freeze(rawStart: 0, kanaStart: 0, keys: "git", as: "git", replaying: "wotukau")
        #expect(git.conversionReadingWithFrozenWordsAsKana == "ぎとぉつかう")
    }

    @Test("R-02: 読みの範囲を，打ったキーをローマ字として読み直す．英単語にかからない範囲と，キーの区切りに合わない範囲は読み直さない")
    func romajiReadingOfRange() {
        var composition = compose("metyakutya")
        composition.freeze(rawStart: 0, kanaStart: 0, keys: "met", as: "met", replaying: "yakutya")
        #expect(composition.conversionReading == "metやくちゃ")
        // 読み全体・英単語と後ろのかな・英単語の途中まで
        #expect(composition.romajiReading(ofReading: 0..<7) == "めちゃくちゃ")
        #expect(composition.romajiReading(ofReading: 0..<4) == "めちゃ")
        #expect(composition.romajiReading(ofReading: 0..<2) == "め")
        #expect(composition.romajiReading(ofReading: 2..<4) == "ちゃ")
        // 「met」だけでは読めない(めt)
        #expect(composition.romajiReading(ofReading: 0..<3) == nil)
        // 英単語にかからない
        #expect(composition.romajiReading(ofReading: 4..<7) == nil)
        // かなの途中(「ちゃ」の「ち」と「ゃ」のあいだ)はキーの区切りに合わない
        #expect(composition.romajiReading(ofReading: 0..<6) == nil)
        // 途中を消すと，打ったキーと読みが対応しなくなるので読み直さない
        composition.deleteBackward()
        #expect(composition.romajiReading(ofReading: 0..<4) == nil)
    }

    @Test("R-02: 読みの先頭を確定したら，確定させた英単語の位置をずらす")
    func frozenWordsAfterDroppingPrefix() {
        var composition = compose("kyoudemo")
        composition.freeze(rawStart: 4, kanaStart: 3, keys: "demo", as: "demo", replaying: "")
        #expect(composition.conversionReadingWithFrozenWordsAsKana == "きょうでも")
        composition.dropReadingPrefix(3)
        #expect(composition.conversionReadingWithFrozenWordsAsKana == "でも")
    }

}

@Suite("文字の種類")
struct ScriptVariantTests {
    @Test("R-03: 5 つの種類に変える")
    func variants() {
        let composition = compose("tokyo")
        #expect(ScriptVariant.hiragana.apply(to: composition) == "ときょ")
        #expect(ScriptVariant.katakana.apply(to: composition) == "トキョ")
        #expect(ScriptVariant.halfwidthKatakana.apply(to: composition) == "ﾄｷｮ")
        #expect(ScriptVariant.fullwidthRoman.apply(to: composition) == "ｔｏｋｙｏ")
        #expect(ScriptVariant.halfwidthRoman.apply(to: composition) == "tokyo")
    }

    @Test("濁点は半角では 2 文字")
    func voiced() {
        #expect(KanaWidth.halfwidthKatakana(from: "ガッコウ") == "ｶﾞｯｺｳ")
    }

    @Test("打ったキーが分からないときは英数にできない")
    func romanNeedsRawKeys() {
        var composition = compose("kya")
        composition.deleteBackward()
        #expect(ScriptVariant.halfwidthRoman.apply(to: composition) == nil)
    }
}

@Suite("記号の入力")
struct SymbolInputTests {
    @Test("z と組み合わせて記号を入れる", arguments: [("zh", "←"), ("zj", "↓"), ("zk", "↑"), ("zl", "→"), ("z-", "〜"), ("z.", "…"), ("z,", "‥"), ("z/", "・"), ("z[", "『"), ("z]", "』")])
    func zCombination(keys: String, expected: String) {
        #expect(compose(keys).conversionReading == expected)
    }

    @Test("z のあとに母音を打てば，ざ行のまま")
    func zStillRomaji() {
        #expect(compose("zazu").conversionReading == "ざず")
    }

    @Test("続けて打った記号を 1 つにまとめる", arguments: [("ー＞", "→"), ("＜ー", "←"), ("＝＞", "⇒"), ("＜＝", "⇐"), ("＜ー＞", "↔"), ("＜＝＞", "⇔")])
    func sequence(typed: String, expected: String) {
        var composition = Composition()
        composition.insertRomaji("a")
        for character in typed {
            if character == "ー" {
                composition.insertRomaji("-")
            } else {
                composition.insertLiteral(String(character))
            }
        }
        #expect(composition.conversionReading == "あ" + expected)
    }

    @Test("まとめた記号は Backspace 1 回で消える")
    func deleteMerged() {
        var composition = Composition()
        composition.insertRomaji("-")
        composition.insertLiteral("＞")
        composition.deleteBackward()
        #expect(composition.isEmpty)
    }
}

@Suite("読みから引く記号")
struct SymbolDictionaryTests {
    @Test("矢印・図形・単位などを引ける", arguments: [("やじるし", "→"), ("ほし", "★"), ("こめ", "※"), ("まるいち", "①"), ("ど", "℃"), ("むげんだい", "∞")])
    func lookup(reading: String, symbol: String) {
        #expect(SymbolDictionary.symbols(for: reading).contains(symbol))
    }
}

@Suite("かな入力")
struct KanaInputTests {
    @Test("JIS かな配列のキーの刻印からかなを引く", arguments: [("q", false, "た"), ("3", false, "あ"), ("3", true, "ぁ"), ("z", true, "っ"), (",", true, "、"), ("_", false, "ろ"), ("¥", false, "ー")])
    func layout(key: String, shift: Bool, kana: String) {
        #expect(KanaLayout.kana(forKey: key, shift: shift) == kana)
    }

    @Test("US 配列では「`」のキーが「ろ」，Shift+「-」が「ー」になる．JIS 配列の Shift+「-」は「ほ」のまま", arguments: [
        (Character("`"), "`", false, "ろ"), ("~", "`", true, "ろ"), ("_", "-", true, "ー"), ("-", "-", false, "ほ"),
        ("=", "-", true, "ほ"), ("\\", "_", false, "ろ"), ("_", "_", true, "ろ"),
    ])
    func usLayout(character: Character, label: String, shift: Bool, kana: String) {
        let event = KeyEvent(.character(character), modifiers: shift ? .shift : [], keyLabel: label)
        #expect(KanaLayout.text(for: event, settings: Settings()) == kana)
    }

    @Test("US 配列のキーボードだけで，JIS かな配列のすべてのかなを打てる")
    func usLayoutCoversAllKana() {
        // US 配列のキー．(Shift なし・Shift ありの文字，同じ位置の JIS の刻印)．右の 2 つの括弧は JIS では「@」「[」，「\\」は「]」の位置
        let keys: [(String, String)] = [
            ("1!", "1"), ("2@", "2"), ("3#", "3"), ("4$", "4"), ("5%", "5"), ("6^", "6"), ("7&", "7"), ("8*", "8"), ("9(", "9"), ("0)", "0"),
            ("-_", "-"), ("=+", "^"), ("[{", "@"), ("]}", "["), ("\\|", "]"), (";:", ";"), ("'\"", ":"), (",<", ","), (".>", "."), ("/?", "/"), ("`~", "`"),
        ] + "abcdefghijklmnopqrstuvwxyz".map { (String($0) + $0.uppercased(), String($0)) }
        let typed = Set(keys.flatMap { characters, label in
            characters.enumerated().compactMap { index, character in
                KanaLayout.text(for: KeyEvent(.character(character), modifiers: index == 1 ? .shift : [], keyLabel: label), settings: Settings())
            }
        })
        let wanted = "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんぁぃぅぇぉゃゅょっー゛゜、。・「」"
        for kana in wanted { #expect(typed.contains(String(kana)), "\(kana)") }
    }

    @Test("濁点と半濁点は前のかなと合わせる")
    func voicedMarks() {
        var composition = Composition()
        composition.insertKana("か")
        composition.insertKana("゛")
        composition.insertKana("は")
        composition.insertKana("゜")
        composition.insertKana("゛")
        #expect(composition.conversionReading == "がぱ゛")
    }
}
