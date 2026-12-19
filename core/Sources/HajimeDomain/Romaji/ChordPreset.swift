/// 親指シフト入力で使う配列(設定)．NICOLA のほかに，作者が公開している文字の表から起こした同時打鍵・シフトの配列を持つ．
/// 値は設定のファイルに書く名前．あとから用意した配列を case として足せる
public enum ThumbShiftLayoutChoice: String, Sendable, Equatable, Codable, CaseIterable {
    /// 「NICOLA配列規格書」の配列(ThumbShiftLayout)
    case nicola
    /// 飛鳥カナ配列(作者 Ray)．左右の親指キーと文字のキーの同時打鍵で，親指キーを押しているあいだは続く文字にも効く(連続シフト)
    case asuka
    /// TRON かな配列．左右の親指キー(Shift)と文字のキーの同時打鍵
    case tron
    /// 新下駄配列(作者 kouy)．中指・薬指のシフトと拗音を，文字のキーどうしの同時打鍵で打つ
    case shinGeta
    /// 新 JIS 配列(JIS X 6004)．スペースキーをシフトにする(規格が認めているセンターシフト)
    case shinJIS

    /// 同時打鍵の配列の行．NICOLA は専用の判定(ThumbShiftJudge)を使うので nil
    public var rules: [ChordRule]? {
        switch self {
        case .nicola: nil
        case .asuka: ChordPreset.asuka
        case .tron: ChordPreset.tron
        case .shinGeta: ChordPreset.shinGeta
        case .shinJIS: ChordPreset.shinJIS
        }
    }
}

/// 同梱する同時打鍵の配列の表．配列の作者が公開している文字の表を，このプロジェクトで書き起こした
/// (出典は THIRD_PARTY_NOTICES.md)．キーは JIS キーボードの刻印で書く(ChordLayout.keyName)．
/// 空白で区切ったセルが 1 つの打鍵で，「-」は割り当てなしを表す
enum ChordPreset {
    private static let numberRow = "1234567890-^\\".map(String.init)
    private static let upperRow = "qwertyuiop@[".map(String.init)
    private static let homeRow = "asdfghjkl;:]".map(String.init)
    private static let lowerRow = "zxcvbnm,./_".map(String.init)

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
    // 「[FG]」「[HJ]」(かっこを入れてカーソルを間に動かす)は，文字を出すだけの行にできないので含めない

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
        for (row, cells) in [(upperRow, "うぃ ぱ よ み うぇ うぉ"), (homeRow, "へ あ - - え"), (lowerRow, "せ ね べ ぷ ヴ")] {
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
        for (keys, output) in [(["r", "f"], "・"), (["r", "g"], "・"), (["h", "u"], "／"), (["f", "v"], "！"), (["f", "b"], "！"), (["n", "j"], "？")] {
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
        rules += shifted(by: "space", place(upperRow, "ぁ ゜ ほ ふ め ひ え み や ぬ 「"), kind: .held)
        rules += shifted(by: "space", place(homeRow, "ぃ へ ら ゅ よ ま お も わ ゆ 」"), kind: .held)
        rules += shifted(by: "space", place(lowerRow, "ぅ ぇ ぉ ね ゃ む ろ ・ ー"), kind: .held)
        return rules
    }()

    // MARK: TRON かな配列
    // 「μTRON キーボード 取扱説明書［Windows 用 TRON 配列ドライバ編］」の文字配列表(ひらがな．シフトなし・左シフト・右シフト)と，
    // 別の文字の表で，食い違わないセルだけを入れた．食い違ったセル(ゐ・ゑ・ヵ・ヶ・ゎ・「，」「．」・長音のキーの位置)は入れない．
    // 左シフト・右シフトは，設定の親指キーの左・右

    static let tron: [ChordRule] = {
        var rules: [ChordRule] = []
        let upper = Array(upperRow.prefix(10)), home = Array(homeRow.prefix(10)), lower = Array(lowerRow.prefix(10))
        rules += singles(place(upper, "ら る こ は ょ き の く あ れ"))
        rules += singles(place(home, "た と か て も を い う し ん"))
        rules += singles(place(lower, "ま り に さ な す つ 、 。 っ"))
        let left = ChordLayout.leftThumbName, right = ChordLayout.rightThumbName
        for (row, cells) in [(upper, "ひ そ ・ ゃ ほ ぎ げ ぐ - -"), (home, "ぬ ね ゅ よ ふ ゛ ぢ ヴ じ -"), (lower, "ぇ ぉ せ ゆ へ ず づ - - -")] {
            rules += place(row, cells).map { ChordRule(keys: [$0.key, left], output: $0.output) }
        }
        for (row, cells) in [(upper, "び ぞ ご ば ぼ え け め む ろ"), (home, "だ ど が で ぶ お ち ー み や"), (lower, "- - ぜ ざ べ わ ぃ ぁ ゜ ぅ")] {
            rules += place(row, cells).map { ChordRule(keys: [$0.key, right], output: $0.output) }
        }
        return rules
    }()

    // MARK: 飛鳥カナ配列
    // 作者 Ray の公開している配列テキスト(2010/07/13 の記事の「飛鳥カナ配列」)に，2011/10/18 の記事の変更(パを R の右親指シフトへ，
    // ペを G の右親指シフトへ，プを Z の右親指シフトへ)を当てた．機能キー(Enter・BackSpace・矢印など)と，数字の段の記号は含めない
    // (濁点と半濁点の 2 つだけ入れる)．小指シフトは普通の Shift なので含めない

    static let asuka: [ChordRule] = {
        var rules: [ChordRule] = []
        rules += singles(place(upperRow, "「 ー - び - - - と は ぽ 」"))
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
