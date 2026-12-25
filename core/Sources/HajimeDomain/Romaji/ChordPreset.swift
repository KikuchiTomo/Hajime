/// 親指シフト入力で使う配列(設定)．親指シフトのほか，かなを直接打つ配列と，文字のキーどうしの同時打鍵の配列を持つ．
/// 値は設定のファイルに書く名前．並びは設定の画面での順(グループは画面の側で分ける)．出典は THIRD_PARTY_NOTICES.md
public enum ThumbShiftLayoutChoice: String, Sendable, Equatable, Codable, CaseIterable {
    // 親指シフト
    /// 「NICOLA配列規格書」の配列
    case nicola
    /// NICOLA-F．富士通の親指シフトキーボードと同じ位置に Backspace などを置く
    case nicolaF
    /// NICOLA の Shift の面に，拗音と半濁音を足したもの
    case nicolaHandakuon
    /// orz 配列．NICOLA の右手側を 1 キー右にずらしたもの
    case orz
    /// 中指NICOLA．親指キーの代わりに，中指のキー(d・k)を先に打つ
    case nakayubiNicola
    /// 飛鳥カナ配列の最終版(作者 Ray)．親指キーを押しているあいだは続く文字にも効く(連続シフト)
    case asuka
    /// 飛鳥123．数字の段を 1・2・3 の順にした版
    case asuka123
    /// かえでレフティあすか．飛鳥を調整した配列
    case kaedeLefty
    /// 蜂蜜小梅配列 2.5.6．親指シフトに，拗音を打つ文字のキーどうしの同時打鍵を足したもの
    case hachimitsuKoume
    /// シン蜂蜜小梅配列．半濁音も清音と同じキーにまとめたもの
    case shinHachimitsuKoume
    /// TRON かな配列．左右の親指キー(Shift)と文字のキーの同時打鍵
    case tron
    // かなを直接打つ配列
    /// JIS かな配列に，親指キーで打つ濁音・半濁音を足したもの
    case jisKanaThumb
    /// JIS かな改 6.7(作者 MadKod)．JIS かなを組み替え，4 段目のかなを Shift でも打てるようにしたもの
    case kanaKai
    /// 新 JIS 配列(JIS X 6004)．スペースキーをシフトにする(規格が認めているセンターシフト)
    case shinJIS
    /// 新50音順配列(作者 南堂久史)
    case gojuon
    /// ナラコード(作者 奈良總一郎)．「きょう」「しゅう」なども 1 打で打つ
    case nara
    // 中指シフト
    /// 月配列 U9 完成版(作者 U ジロー)
    case tsukiU9
    /// 花配列(作者 冨樫雅文)
    case hana
    // 文字のキーどうしの同時打鍵
    /// 下駄配列 1.11(作者 kouy)
    case geta
    /// 新下駄配列(作者 kouy)．中指・薬指のシフトと拗音を，文字のキーどうしの同時打鍵で打つ
    case shinGeta
    /// 薙刀式 v18(作者 大岡俊彦)．スペースのシフトと，キーの重なりで決める相互シフト
    case naginata
    /// よだか配列(作者 semialt)
    case yodaka
    /// かわせみ配列(作者 semialt)
    case kawasemi
    /// ローマ字入力用 QWERTY．子音と母音のキーを同時に打つと，どちらが先でもかなになる
    case romajiChord

    /// 同時打鍵の配列の行．親指シフトの判定(ThumbShiftJudge)を使う配列では nil
    public var rules: [ChordRule]? { ChordPreset.rules[self] }

    /// 親指シフトの判定で使う表．同時打鍵の配列では nil
    public var thumbShiftLayout: ThumbShiftLayout? { ChordPreset.thumbShiftLayouts[self] }
}

/// 同梱する同時打鍵の配列の表(出典は THIRD_PARTY_NOTICES.md)．新下駄・新 JIS・TRON・飛鳥は，作者が公開している文字の表を
/// このプロジェクトで書き起こした．ほかの配列は LayoutSheet の書式で書く(ChordPreset+Sheets.swift)．キーは JIS キーボードの刻印で書く(ChordLayout.keyName)．
/// 空白で区切ったセルが 1 つの打鍵で，「-」は割り当てなしを表す
enum ChordPreset {
    static let rules: [ThumbShiftLayoutChoice: [ChordRule]] = {
        var rules: [ThumbShiftLayoutChoice: [ChordRule]] = [.asuka: asuka, .tron: tron, .shinGeta: shinGeta, .shinJIS: shinJIS].mapValues(keepingOwnKeys)
        for (choice, text) in chordSheets { rules[choice] = LayoutSheet(text).rules }
        return rules
    }()

    static let thumbShiftLayouts: [ThumbShiftLayoutChoice: ThumbShiftLayout] = {
        thumbShiftSheets.mapValues { ThumbShiftLayout(LayoutSheet($0)) }.merging([.nicola: .nicola]) { first, _ in first }
    }()

    private static let numberRow = "1234567890-^¥".map(String.init)
    private static let upperRow = "qwertyuiop@[".map(String.init)
    private static let homeRow = "asdfghjkl;:]".map(String.init)
    private static let lowerRow = "zxcvbnm,./_".map(String.init)

    /// ほかのキーとの組だけにあって，単打の行が無いキー(数字の段など)に，そのキーの元のはたらきの行を足す．足さないと，単独で打っても何も入らない
    private static func keepingOwnKeys(_ rules: [ChordRule]) -> [ChordRule] {
        let singles = Set(rules.filter { $0.keys.count == 1 }.flatMap(\.keys))
        let names = Set((numberRow + upperRow + homeRow + lowerRow).filter { !singles.contains($0) })
        let used = names.intersection(rules.flatMap(\.keys))
        return rules + used.sorted().map { ChordRule(keys: [$0], output: ChordOutput.ownKey) }
    }

    /// 刻印の並びの先頭から，セルを順に当てる．「-」のセルは行にしない
    private static func place(_ keys: [String], _ cells: String) -> [(key: String, output: String)] {
        zip(keys, cells.split(separator: " ")).compactMap { $1 == "-" ? nil : (key: $0, output: String($1)) }
    }

    /// 単打(1 キー)の行
    private static func singles(_ cells: [(key: String, output: String)]) -> [ChordRule] {
        cells.map { ChordRule(keys: [$0.key], output: $0.output) }
    }

    /// シフトのキーと文字のキーの組の行
    private static func shifted(by shift: String, _ cells: [(key: String, output: String)], kind: ChordRule.Kind = .simultaneous) -> [ChordRule] {
        cells.map { ChordRule(keys: [shift, $0.key], kind: kind, output: $0.output) }
    }

    // MARK: 新下駄配列
    // 作者 kouy の「新下駄配列を作りました」(https://kouy.exblog.jp/13627994/)の【主要部】【拗音】【同手同時押し】【最上段の中指・薬指シフト】．
    // 左手のキーは右手の中指(K)・薬指(L)，右手のキーは左手の中指(D)・薬指(S)と同時に打つ．拗音は I か O と左手のキーを同時に打つ．
    // 「[FG]」「[HJ]」は，かっこを入れてカーソルを間に動かす

    static let shinGeta: [ChordRule] = {
        func leftCells(_ row: [String], _ cells: String) -> [(key: String, output: String)] { place(Array(row.prefix(5)), cells) }
        func rightCells(_ row: [String], _ cells: String) -> [(key: String, output: String)] { place(Array(row.dropFirst(5)), cells) }
        var rules: [ChordRule] = []
        rules += singles(place(upperRow, "ー に は 、 ち ぐ ば こ が ひ げ"))
        rules += singles(place(homeRow, "の と か ん っ く う い し な"))
        rules += singles(place(lowerRow, "す ま き る つ て た で 。 ぶ"))
        // 中指シフト
        for (row, cells) in [(upperRow, "ふぁ ご ふ ふぃ ふぇ"), (homeRow, "ほ じ れ も ゆ"), (lowerRow, "づ ぞ ぼ む ふぉ")] {
            rules += shifted(by: "k", leftCells(row, cells))
        }
        for (row, cells) in [(upperRow, "うぃ ぱ よ み うぇ うぉ"), (homeRow, "へ あ - - え"), (lowerRow, "せ ね べ ぷ ゔ")] {
            rules += shifted(by: "d", rightCells(row, cells))
        }
        // 薬指シフト．「[TL]」は「でぃ」，「[SP]」は「じぇ」
        for (row, cells) in [(upperRow, "ぢ め け てぃ でぃ"), (homeRow, "を さ お り ず"), (lowerRow, "ぜ ざ ぎ ろ ぬ")] {
            rules += shifted(by: "l", leftCells(row, cells))
        }
        for (row, cells) in [(upperRow, "しぇ ぺ ど や じぇ -"), (homeRow, "び ら - - そ"), (lowerRow, "わ だ ぴ ぽ ちぇ")] {
            rules += shifted(by: "s", rightCells(row, cells))
        }
        // 最上段(数字の段)の中指・薬指シフトと，拗音の I・O シフト
        let rightNumbers = Array(numberRow.dropFirst(6))
        rules += shifted(by: "k", place(numberRow, "ぁ ぃ ぅ ぇ ぉ"))
        rules += shifted(by: "d", place(rightNumbers, "， 「 」 ； ＠"))
        rules += shifted(by: "l", place(numberRow, "ゃ みゃ みゅ みょ ゎ"))
        rules += shifted(by: "s", place(rightNumbers, "． （ ） ： ＊"))
        rules += shifted(by: "i", place(numberRow, "ゅ びゃ びゅ びょ"))
        rules += shifted(by: "o", place(numberRow, "ょ ぴゃ ぴゅ ぴょ"))
        for (shift, cells) in [("i", ["ひゅ しゅ しょ きゅ ちゅ", "ひょ - - きょ ちょ", "ひゃ - しゃ きゃ ちゃ"]),
                               ("o", ["りゅ じゅ じょ ぎゅ にゅ", "りょ - - ぎょ にょ", "りゃ - じゃ ぎゃ にゃ"])] {
            for (row, text) in zip([upperRow, homeRow, lowerRow], cells) { rules += shifted(by: shift, leftCells(row, text)) }
        }
        // 同手同時押し
        for (keys, output) in [(["r", "f"], "・"), (["r", "g"], "・"), (["h", "u"], "／"), (["f", "v"], "！"), (["f", "b"], "！"), (["n", "j"], "？"),
                               (["f", "g"], "「」{left}"), (["h", "j"], "（）{left}")] {
            rules.append(ChordRule(keys: keys, output: output))
        }
        return rules
    }()

    // MARK: 新 JIS 配列(JIS X 6004)
    // 規格の配列を文字で書いた 2 か所(日本語入力用キーボード配列の解説ページと，百科事典の配列図の文字起こし)で，濁点(゛)の位置以外は一致した．
    // 濁点は後者による．シフトはスペースキーを押しているあいだ(連続シフト)

    static let shinJIS: [ChordRule] = {
        var rules: [ChordRule] = []
        rules += singles(place(upperRow, "そ け せ て ょ つ ん の を り ち"))
        rules += singles(place(homeRow, "は か し と た く う い ゛ き な"))
        rules += singles(place(lowerRow, "す こ に さ あ っ る 、 。 れ"))
        rules += shifted(by: ChordLayout.spaceName, place(upperRow, "ぁ ゜ ほ ふ め ひ え み や ぬ 「"), kind: .held)
        rules += shifted(by: ChordLayout.spaceName, place(homeRow, "ぃ へ ら ゅ よ ま お も わ ゆ 」"), kind: .held)
        rules += shifted(by: ChordLayout.spaceName, place(lowerRow, "ぅ ぇ ぉ ね ゃ む ろ ・ ー"), kind: .held)
        return rules
    }()

    // MARK: TRON かな配列
    // パーソナルメディアの「TRON配列」のページ(https://www.personal-media.co.jp/utronkb/tron-layout.html)の図(黒・左シフト・右シフト)と，
    // 「μTRON キーボード 取扱説明書［Windows 用 TRON 配列ドライバ編］」の文字配列表による．
    // 左シフト・右シフトは，設定の親指キーの左・右．「1」の左のキー(—・！)は，JIS キーボードに同じ位置の文字のキーが無いので入れない

    static let tron: [ChordRule] = {
        var rules: [ChordRule] = []
        let upper = upperRow, home = Array(homeRow.prefix(10)), lower = Array(lowerRow.prefix(10))
        rules += singles(place(upper, "ら る こ は ょ き の く あ れ － ＝"))
        rules += singles(place(home, "た と か て も を い う し ん"))
        rules += singles(place(lower, "ま り に さ な す つ 、 。 っ"))
        let left = ChordLayout.leftThumbName, right = ChordLayout.rightThumbName
        for (row, cells) in [(numberRow, "… ‘ “ 「 『 〈 （ ｛ ［ ＼ ＊"), (upper, "ひ そ ・ ゃ ほ ぎ げ ぐ - ゐ ＋ ＃"),
                             (home, "ぬ ね ゅ よ ふ ゛ ぢ ゔ じ ゑ"), (lower, "ぇ ぉ せ ゆ へ ず づ ， ． ゎ")] {
            rules += place(row, cells).map { ChordRule(keys: [$0.key, left], output: $0.output) }
        }
        for (row, cells) in [(numberRow, "～ ’ ” 」 』 〉 ） ｝ ］ ｜ ×"), (upper, "び ぞ ご ば ぼ え け め む ろ ÷ ％"),
                             (home, "だ ど が で ぶ お ち ー み や"), (lower, "ゕ ゖ ぜ ざ べ わ ぃ ぁ ゜ ぅ")] {
            rules += place(row, cells).map { ChordRule(keys: [$0.key, right], output: $0.output) }
        }
        return rules
    }()

    // MARK: 飛鳥カナ配列
    // 作者 Ray の公開している配列テキスト(2010/07/13 の記事の「飛鳥カナ配列」)に，2011/10/18 の記事の変更(パを R の右親指シフトへ，
    // ペを G の右親指シフトへ，プを Z の右親指シフトへ)を当てた．数字の段の記号は，濁点と半濁点の 2 つだけ入れる．
    // 「[」「_」のキーのカーソルの操作と，小指シフト(普通の Shift)は含めない

    static let asuka: [ChordRule] = {
        var rules: [ChordRule] = []
        rules += singles(place(upperRow, "「 ー {enter} び ％ {delete} {escape} と は ぽ 」"))
        rules += singles(place(homeRow, "き し う て ぎ ゆ ん い か た ほ ・"))
        rules += singles(place(lowerRow, "じ ち に り ぶ ゃ っ ょ ゅ さ"))
        let left = ChordLayout.leftThumbName, right = ChordLayout.rightThumbName
        let leftCells = place(upperRow, "ぃ ひ け ぁ ぅ ヴ ！ よ ふ へ ）") + place(homeRow, "だ あ が ば ぇ ず る す ま で げ")
            + place(lowerRow, "ぜ ね せ ぴ ぉ や え 、 。 ？") + [(key: "5", output: "゛")]
        let rightCells = place(upperRow, "（ べ れ ぱ ～ ぢ ぬ ど め ぞ ご") + place(homeRow, "わ お な ら ぺ づ く の こ そ ろ")
            + place(lowerRow, "ぷ ぐ み ざ ＊ む を つ も ぼ") + [(key: "8", output: "゜")]
        rules += shifted(by: left, leftCells, kind: .sustained)
        rules += shifted(by: right, rightCells, kind: .sustained)
        return rules
    }()
}
