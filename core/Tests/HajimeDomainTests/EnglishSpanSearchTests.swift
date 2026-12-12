import HajimeDomain
import Testing

/// 打ったキーの並びから，英字のまま入れる範囲を選ぶ決まり(R-02)．もっともらしさは実際の辞書で測った値に近い数を渡す
@Suite("英字のまま入れる範囲")
struct EnglishSpanSearchTests {
    private let scores: [String: Double] = [
        "つないで": -19, "う": -10, "をさす": -15, "めもりをさす": -24, "をつかう": -17, "でつくる": -14, "きとう": -11, "てきとう": -9,
        "きょうは": -10.5, "きょう": -8, "ぜん": -9.7, "わ": -11, "しは": -13, "わたしは": -8, "ぬ": -11.7, "の": -8, "こうにゅう": -9,
        "さん": -8, "さんと": -25, "しゃつをかう": -22, "やつをかう": -20, "で": -10, "をひらく": -15, "こうていひょうを": -20.6, "こうていひょう": -14, "おわりまし": -22, "おわりました": -9, "と": -9, "を": -9, "しゃつ": -11, "い": -10,
    ]

    private func spans(_ keys: String, known: [Range<Int>] = [], isFinal: Bool = true) -> [String] {
        let terms: Set<String> = ["usb", "os"]
        let words: Set<String> = ["deep", "seek", "screen", "shot", "shell", "check", "in", "up", "to", "date", "docker", "compose", "map", "street", "open", "aha", "test", "wok", "window"]
        let all = Array(keys)
        return EnglishSpanSearch(keys: keys, known: known, isFinal: isFinal, isTerm: { terms.contains($0) }, isWord: { words.contains($0.lowercased()) },
                                 plausibility: { scores[$0] ?? -3.5 * Double($0.count) - 12 })
            .spans().map { String(all[$0.keys]) }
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
