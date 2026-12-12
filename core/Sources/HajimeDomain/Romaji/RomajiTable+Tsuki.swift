/// かなの配列「月配列 2-263 式」の表．
///
/// 公開されている配列図(http://jisx6004.client.jp/tsuki.html)を読み，このプロジェクトで行に起こした．ほかの実装の表は写していない．
///
/// 1 つのキーで 1 つのかなを打つ．よく使うかなはそのまま，ほかのかなはシフトのキー(d か k)を先に押してから打つ(前置シフト)．
/// 配列図は，左手のかなは k，右手のかなは d のあとに打つと決めている．同じ手のシフトのあとに打っても英字を残さないよう，
/// どちらのシフトのあとでも同じかなにする．
/// 濁点(l)と半濁点(/)は，かなのあとに打って前のかなと合わせる(RomajiTable.combinesMarks)
extension RomajiTable {
    /// 月配列の表に，利用者が足した綴りを重ねた表．同じ入力は利用者のものを使う
    public static func tsuki(adding rules: [RomajiRule]) -> RomajiTable {
        var table = tableDriven(base: tsukiRows, rows: rules, isValid: \.isValid, isCustom: true)
        table.combinesMarks = true
        return table
    }

    static let tsukiRows: [RomajiRule] = {
        let shiftKeys = "dk"
        // キーの列と，そのまま打つかな・シフトのあとに打つかな．「★」はシフトのキー，「　」は割り当ての無いところ
        let rows: [(keys: String, plain: String, shifted: String)] = [
            ("qwertyuiop@", "そこしてょつんいのりち", "ぁひほふめぬえみやぇ「"),
            ("asdfghjkl;:", "はか★とたくう★゛きれ", "ぃをらあよまおもわゆ」"),
            ("zxcvbnm,./_", "すけになさっる　　゜・", "ぅへせゅゃむろねーぉ　"),
            // US 配列のキーボードで「@」「:」と同じ位置にあるキー
            ("['", "ちれ", "「」"),
        ]
        var result: [RomajiRule] = []
        for row in rows {
            for (key, (plain, shifted)) in zip(row.keys, zip(row.plain, row.shifted)) {
                // 「,」と「.」は，そのまま打てば設定の句読点になるので行にしない
                if plain != "★", plain != "　" { result.append(RomajiRule(keys: String(key), kana: String(plain))) }
                guard shifted != "　" else { continue }
                for shift in shiftKeys { result.append(RomajiRule(keys: "\(shift)\(key)", kana: String(shifted))) }
            }
        }
        return result
    }()
}
