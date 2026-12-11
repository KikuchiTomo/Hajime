/// 拡張ローマ字入力「AZIK」(木村清 氏の考案)の表．
///
/// 作者が公開している仕様「拡張ローマ字入力 AZIK 総合解説書」
/// (http://hp.vector.co.jp/authors/VA002116/azik/azikinfo.htm)を読み，このプロジェクトで行に起こした．
/// ほかの実装の表は写していない．コメントの【 】は，もとにした解説書の節の名前．
///
/// 解説書が決めていない綴りは標準の表のまま使える(【AZIKの効果】「今までのローマ字入力で打つことができます」)．
/// 同じ入力は AZIK の行を使う．AZIK の行の入力で始まるもっと長い標準の綴り(「sh」→「すう」に対する「sha」)は外す．
/// 残すと，AZIK の行が次のキーを待ち，続くキーによって読みが変わるため
extension RomajiTable {
    /// AZIK の表に，利用者が足した綴りを重ねた表．同じ入力は利用者のものを使う．
    /// 同じキーが標準の綴りとは別のかなになるので，打ったキーを標準の綴りとして読み直す機能は働かせない(isCustom)
    public static func azik(adding rules: [RomajiRule]) -> RomajiTable {
        tableDriven(base: azikRows, rows: rules, isValid: \.isValid, isCustom: true)
    }

    /// AZIK の表の行．標準の表の行(促音と「ん」の行も含む)のうち AZIK と重ならないものに，解説書の行を足したもの
    static let azikRows: [RomajiRule] = {
        let specified = Set(azikSpecificationRows.map(\.keys))
        let standardRows = RomajiTable.standard.entries.map { RomajiRule(keys: $0.key, kana: $0.value) } + standardResolutionRows
        let kept = standardRows.filter { row in
            !specified.contains(row.keys) && !row.keys.indices.dropFirst().contains { specified.contains(String(row.keys[..<$0])) }
        }
        // 辞書から作った行の並びを，実行のたびに同じにする
        return kept.sorted { $0.keys < $1.keys } + azikSpecificationRows
    }()

    /// 解説書が決めている行．同じ入力は後ろの行を使うので，原則の行を先に，例外の行を後ろに置く
    static let azikSpecificationRows: [RomajiRule] = {
        var rows: [RomajiRule] = []

        // 【撥音拡張】【二重母音拡張】【撥音拡張互換キー】と【変換テーブル一覧】の表．
        // 語幹は あ・い・う・え・お 段の順．空の文字列は，表でその段が空欄のところ
        let basicRows: [(String, [String])] = [
            ("k", ["か", "き", "く", "け", "こ"]),
            ("s", ["さ", "し", "す", "せ", "そ"]),
            ("t", ["た", "ち", "つ", "て", "と"]),
            ("n", ["な", "に", "ぬ", "ね", "の"]),
            ("h", ["は", "ひ", "ふ", "へ", "ほ"]),
            ("f", ["ふぁ", "ふぃ", "ふ", "ふぇ", "ふぉ"]),
            ("m", ["ま", "み", "む", "め", "も"]),
            ("y", ["や", "", "ゆ", "", "よ"]),
            ("r", ["ら", "り", "る", "れ", "ろ"]),
            ("w", ["わ", "うぃ", "", "うぇ", "うぉ"]),
            ("g", ["が", "ぎ", "ぐ", "げ", "ご"]),
            ("z", ["ざ", "じ", "ず", "ぜ", "ぞ"]),
            ("d", ["だ", "ぢ", "づ", "で", "ど"]),
            ("b", ["ば", "び", "ぶ", "べ", "ぼ"]),
            ("p", ["ぱ", "ぴ", "ぷ", "ぺ", "ぽ"]),
            // 【変換テーブル一覧】拗音(外来語、他)の v．解説書は「ヴ」と書くが，読みはひらがなで持つので標準の表と同じ「ゔ」にする
            ("v", ["ゔぁ", "ゔぃ", "ゔ", "ゔぇ", "ゔぉ"]),
            // 【入力方法(その4:その他)】ティ・ディ・ウォ．続けて拡張キーも打てる
            ("tg", ["", "てぃ", "とぅ", "", ""]),
            ("dc", ["", "でぃ", "どぅ", "", ""]),
            ("ws", ["", "", "", "", "うぉ"]),
        ]
        // 【変換テーブル一覧】拗音、拗音互換と，拗音(濁音、半濁音)．x はシャ行，c はチャ行(【シャ行・チャ行の入力】)，
        // g は拗音の y の互換キー(【入力方法(その2:互換キー)】)．表に い段は無い
        let youonRows: [(String, String)] = [
            ("ky", "き"), ("kg", "き"), ("sy", "し"), ("x", "し"), ("ty", "ち"), ("c", "ち"), ("ny", "に"), ("ng", "に"),
            ("hy", "ひ"), ("hg", "ひ"), ("my", "み"), ("mg", "み"), ("ry", "り"),
            ("gy", "ぎ"), ("zy", "じ"), ("j", "じ"), ("by", "び"), ("py", "ぴ"), ("pg", "ぴ"),
        ]
        let vowels = ["a", "i", "u", "e", "o"]
        // 撥音拡張のキーは母音キーの下(z・k・j・d・l)．n は あ段の互換キー
        let hatsuonKeys: [(String, Int)] = [("z", 0), ("n", 0), ("k", 1), ("j", 2), ("d", 3), ("l", 4)]
        // 二重母音拡張のキー(q → あい，h → うう，w → えい，p → おう)
        let diphthongKeys: [(String, Int, String)] = [("q", 0, "い"), ("h", 2, "う"), ("w", 3, "い"), ("p", 4, "う")]
        func extended(_ prefix: String, _ stems: [String]) -> [RomajiRule] {
            hatsuonKeys.filter { !stems[$0.1].isEmpty }.map { RomajiRule(keys: prefix + $0.0, kana: stems[$0.1] + "ん") }
                + diphthongKeys.filter { !stems[$0.1].isEmpty }.map { RomajiRule(keys: prefix + $0.0, kana: stems[$0.1] + $0.2) }
        }
        for (prefix, stems) in basicRows {
            // tg・dc・ws は母音の行も足す(標準の表に無い)．ほかの行の母音は標準の表のまま
            if prefix.count == 2 {
                rows += zip(vowels, stems).filter { !$0.1.isEmpty }.map { RomajiRule(keys: prefix + $0.0, kana: $0.1) }
            }
            // わ行の「えい」は表で空欄(ww)．撥音拡張の wd(うぇん)はある
            rows += extended(prefix, stems).filter { $0.keys != "ww" }
        }
        for (prefix, head) in youonRows {
            let stems = [head + "ゃ", "", head + "ゅ", head + "ぇ", head + "ょ"]
            rows += zip(vowels, stems).filter { !$0.1.isEmpty }.map { RomajiRule(keys: prefix + $0.0, kana: $0.1) }
            rows += extended(prefix, stems)
        }

        rows += [
            // 【「っ」の入力】【「ん」の入力】【「ー」(長音記号)の入力】と【変換テーブル一覧】促音、撥音、長音符．
            // 「-」→「ー」は標準の表のまま
            RomajiRule(keys: ";", kana: "っ"), RomajiRule(keys: "q", kana: "ん"), RomajiRule(keys: ":", kana: "ー"),
            // 【撥音拡張互換キー】nn は「ん」，mn は特殊拡張の「もの」
            RomajiRule(keys: "nn", kana: "ん"), RomajiRule(keys: "mn", kana: "もの"),
            // 【入力方法(その4:その他)】外来語にしか見られない読みは長音記号にする
            RomajiRule(keys: "wp", kana: "うぉー"), RomajiRule(keys: "fp", kana: "ふぉー"),
        ]
        // 【入力方法(その2:互換キー)】同指打鍵互換キー(母音キーの代わりに f)
        rows += [
            ("kf", "き"), ("jf", "じゅ"), ("hf", "ふ"), ("yf", "ゆ"), ("mf", "む"), ("nf", "ぬ"), ("df", "で"), ("cf", "ちぇ"), ("pf", "ぽん"),
        ].map { RomajiRule(keys: $0.0, kana: $0.1) }
        // 【入力方法(その4:その他)】打ちにくいパターンの別の打ち方
        rows += [
            ("wf", "わい"), ("sf", "さい"), ("ss", "せい"), ("zc", "ざ"), ("zv", "ざい"), ("zf", "ぜ"), ("zx", "ぜい"),
        ].map { RomajiRule(keys: $0.0, kana: $0.1) }
        // 【入力方法(その3:特殊拡張)】解説書の表の 27 個すべて(mn は上の行)
        rows += [
            ("kt", "こと"), ("st", "した"), ("tt", "たち"), ("ht", "ひと"), ("wt", "わた"), ("ms", "ます"), ("ds", "です"),
            ("km", "かも"), ("tm", "ため"), ("dm", "でも"), ("kr", "から"), ("sr", "する"), ("tr", "たら"), ("nr", "なる"), ("yr", "よる"),
            ("rr", "られ"), ("zr", "ざる"), ("mt", "また"), ("tb", "たび"), ("nb", "ねば"), ("bt", "びと"), ("gr", "がら"), ("gt", "ごと"),
            ("nt", "にち"), ("dt", "だち"), ("wr", "われ"),
        ].map { RomajiRule(keys: $0.0, kana: $0.1) }

        // 同じ入力は後ろの行だけを残す(mn・nn・wp・fp)
        var seen = Set<String>()
        return rows.reversed().filter { seen.insert($0.keys).inserted }.reversed()
    }()
}
