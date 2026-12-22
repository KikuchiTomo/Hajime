import HajimeDomain
import Testing

/// 打ったキーの並びから，英字のまま入れる範囲を選ぶ決まり(R-02)．もっともらしさは実際の辞書で測った値に近い数を渡す
@Suite("英字のまま入れる範囲")
struct EnglishSpanSearchTests {
    private let scores: [String: Double] = [
        "つないで": -19, "う": -10, "をさす": -15, "めもりをさす": -24, "をつかう": -17, "でつくる": -14, "きとう": -11, "てきとう": -9,
        "きょうは": -10.5, "きょう": -8, "ぜん": -9.7, "わ": -11, "しは": -13, "わたしは": -8, "ぬ": -11.7, "の": -8, "こうにゅう": -9,
        "さん": -8, "さんと": -25, "しゃつをかう": -22, "やつをかう": -20, "で": -10, "をひらく": -15, "しまった": -9, "こうていひょうを": -20.6, "こうていひょう": -14, "おわりまし": -22, "おわりました": -9, "と": -9, "を": -9, "しゃつ": -11, "い": -10,
    ]

    private func spans(_ keys: String, known: [Range<Int>] = [], isFinal: Bool = true, inSentences: Bool = true) -> [String] {
        let terms: Set<String> = ["usb", "os"]
        let words: Set<String> = ["deep", "seek", "screen", "shot", "shell", "check", "in", "up", "to", "date", "docker", "compose", "map", "street", "open", "aha", "test", "wok", "window"]
        let all = Array(keys)
        return EnglishSpanSearch(keys: keys, known: known, isFinal: isFinal, searchesSentences: inSentences, isTerm: { terms.contains($0) }, isWord: { words.contains($0.lowercased()) },
                                 plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 })
            .spans().map { String(all[$0.keys]) }
    }

    @Test("R-02: 既定では日本語の文の中からは選ばず，全体が 1 つの名前のときと先頭の略語だけを選ぶ")
    func apartFromSentence() {
        #expect(!DefaultSettings.searchesEnglishSpansInSentences)
        #expect(spans("xsetwacom", inSentences: false) == ["xsetwacom"])
        // 英字の語どうしを助詞でつないだもの(「pgm と pgm」「js と html」)は，日本語として読めているので変えない
        #expect(spans("pgmtopgm", inSentences: false).isEmpty)
        #expect(spans("jstohtml", known: [4..<8], inSentences: false) == ["html"])
        #expect(spans("deepseek", inSentences: false) == ["deepseek"])
        #expect(spans("usbmemoriwosasu", inSentences: false) == ["usb"])
        #expect(spans("pgmtopgmwotukau", inSentences: false).isEmpty)
        #expect(spans("kyouhadeepseekwotukau", inSentences: false).isEmpty)
        // 名前のあとに日本語が続くときは，後ろの日本語まで英字にしない
        #expect(spans("xbpsdetukuru", inSentences: false).isEmpty)
        // 文の途中の短い略語と，読めない英字が 1 か所だけの並びは，日本語の打ち間違いのことが多い
        #expect(spans("kyouhaosx", inSentences: false).isEmpty)
        #expect(spans("ariggatou", inSentences: false).isEmpty)
        #expect(spans("simatrta", inSentences: false).isEmpty)
    }

    @Test("R-02: 綴りの誤りとして直した語より，日本語の 1 か所の打ち間違いのほうがもっともらしければ，直すのをやめる(「kesnakatta」の snaka → snake)")
    func misspellingYieldsToJapanese() {
        func spans(_ scores: [String: Double]) -> [EnglishSpanSearch.Span] {
            EnglishSpanSearch(keys: "kesnakatta", known: [], corrected: [2..<7], isFinal: true, isTerm: { _ in false }, isWord: { _ in false },
                              plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 }).spans()
        }
        #expect(spans(["けさなかった": -12]).isEmpty)
    }

    @Test("範囲の長さを変えるたびに後ろの日本語を変換しない(既定の，文の中では選ばない形)", arguments: [
        ("usbmemoriwosasite", true, 8), ("usbmemoriwosasite", false, 8), ("pgmtopnmwotukau", false, 8),
    ])
    func fewConversions(keys: String, knowsTerm: Bool, maximum: Int) {
        var conversions = 0
        let search = EnglishSpanSearch(keys: keys, known: [], isFinal: false, searchesSentences: false, isTerm: { knowsTerm && $0 == "usb" }, isWord: { _ in false },
                                       plausibility: {
                                           conversions += 1
                                           return -3 * Double($0.count) - 9
                                       })
        #expect(search.spans().isEmpty != knowsTerm)
        #expect(conversions <= maximum)
    }

    @Test("R-02: 書き方を替えて入れた語(wifi → Wi-Fi)は，読めない英字が無くても残す", arguments: [true, false])
    func keepsRespelledWord(inSentences: Bool) {
        let search = EnglishSpanSearch(keys: "wifigaosoi", known: [], corrected: [0..<4], isFinal: true, searchesSentences: inSentences,
                                       isTerm: { $0 == "wifi" }, isWord: { _ in false }, plausibility: { -3 * Double($0.count) - 12 })
        #expect(search.spans() == [.init(keys: 0..<4, kind: .corrected)])
    }

    @Test("R-02: 隣のキーと入れ替わって読めない英字が 2 つ残っても，1 か所の打ち間違いと比べる(「しまtrた」)")
    func swappedKeys() {
        let scores = ["しまった": -9.0, "しま": -9]
        let search = EnglishSpanSearch(keys: "simatrta", known: [], isFinal: true, searchesSentences: true, isTerm: { _ in false }, isWord: { _ in false },
                                       plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 })
        #expect(search.spans().isEmpty)
    }

    @Test("R-02: 辞書の語に，助詞でない日本語が続いていてもよい(「usbtunaide」→ usb + つないで)")
    func termBeforeJapanese() {
        #expect(spans("usbtunaide") == ["usb"])
        #expect(spans("usbmemoriwosasu") == ["usb"])
    }

    @Test("R-02: 辞書の語をつないだ語は，全体を 1 つの語にする", arguments: ["deepseek", "screenshot", "openstreetmap", "check-in", "up-to-date"])
    func compound(keys: String) {
        #expect(spans(keys) == [keys])
        #expect(spans(keys + "wotukau") == [keys])
    }

    @Test("R-02: 「-」でつないだ片方が辞書の語なら，全体を 1 つの名前とみなす(「pre-compose」)")
    func hyphenatedName() {
        #expect(spans("xpq-compose", known: [4..<11]) == ["xpq-compose"])
        #expect(spans("xpq-composewotukau", known: [4..<11]) == ["xpq-compose"])
    }

    @Test("R-02: 辞書に無い並びは，後ろの日本語の手前までを打ったままにする")
    func unlisted() {
        #expect(spans("chezmoi") == ["chezmoi"])
        #expect(spans("xbpsdetukuru") == ["xbps"])
        #expect(spans("kyouhachezmoiwotukau") == ["chezmoi"])
        #expect(spans("125cckounyuu") == ["cc"])
        #expect(spans("xbpsde") == ["xbps"])
        #expect(spans("nsenter") == ["nsenter"])
        // 助詞と次の語の頭まで合わせて別の語(wok)に見えても，助詞で切る
        #expect(spans("testwohiraku") == ["test"])
    }

    @Test("R-02: もう英単語にした部分の前に 1 文字だけかなが残るなら，つないだ名前とみなす(「ぬshell」→ nushell)．助詞なら日本語のまま")
    func extendsKnownWord() {
        #expect(spans("nushell", known: [2..<7]) == ["nushell"])
        #expect(spans("noshell", known: [2..<7]) == ["shell"])
        #expect(spans("docker-compose", known: [0..<6, 7..<14]) == ["docker-compose"])
    }

    @Test("R-02: 1 か所の打ち間違いとみなすほうがもっともらしい日本語は，英字にしない", arguments: ["tkitou", "watsiha", "kyouhak", "owarimasit", "zenz", "kouteihyouwok"])
    func japaneseTypo(keys: String) {
        #expect(spans(keys).isEmpty)
    }

    @Test("R-02: 綴りの誤りとして直した語は，英字のまま入れるほうがもっともらしければ，直すのをやめる(「usbtunaide」の sbtun → stun)")
    func corrected() {
        let search = EnglishSpanSearch(keys: "usbtunaide", known: [], corrected: [1..<6], isFinal: true, isTerm: { $0 == "usb" }, isWord: { _ in false },
                                       plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 })
        #expect(search.spans() == [.init(keys: 0..<3, kind: .term)])
        let misspelling = EnglishSpanSearch(keys: "pthonwotukau", known: [], corrected: [0..<5], isFinal: true, isTerm: { _ in false }, isWord: { _ in false },
                                            plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 })
        #expect(misspelling.spans() == [.init(keys: 0..<5, kind: .corrected)])
    }

    @Test("R-02: 大文字は英字として打ったものだが，まわりの日本語まで英字にしない(「AtoBwo」「Tshatu」)")
    func uppercaseAmongJapanese() {
        #expect(spans("AtoBwo").isEmpty)
        #expect(spans("Tshatu").isEmpty)
        #expect(spans("Aha").isEmpty)
        #expect(spans("Asanhakuru").isEmpty)
        #expect(spans("AsantoBsan").isEmpty)
        #expect(spans("Tsyatuwokau").isEmpty)
        #expect(spans("iGPU") == ["iGPU"])
        #expect(spans("DaVincide") == ["DaVinci"])
    }

    @Test("打鍵が止まっただけのときは，末尾の打ちかけの子音と，読めない英字が 1 つだけの並びを決めない")
    func undecidedAtPause() {
        #expect(spans("pixiv", isFinal: false).isEmpty)
        #expect(spans("usbtunaide", isFinal: false) == ["usb"])
        #expect(spans("chezmoi", isFinal: false).isEmpty)
        #expect(spans("xbps", isFinal: true) == ["xbps"])
        #expect(spans("xbpsde", isFinal: false) == ["xbps"])
    }

    @Test("ローマ字として読める並びは調べない")
    func readableKeys() {
        #expect(spans("kyouhaiitennki").isEmpty)
        #expect(spans("sudo").isEmpty)
    }
}
