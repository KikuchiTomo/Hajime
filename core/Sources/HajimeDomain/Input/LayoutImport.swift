/// 利用者が持っている配列の表のファイルを読んで，Hajime IME の表(ローマ字の表の行・同時打鍵の配列の行)に直す．
///
/// 読める形式は，ファイルの中身から見分ける(LayoutFileReader.read)．
/// - ローマ字の表: Google 日本語入力と同じ「入力<タブ>出力<タブ>次の入力」
/// - 同時打鍵の表(Hajime IME): 先頭の行が「# hajime-chord」．「キー<タブ>出力」の行で，キーは `a`(単打)，`a+s`(同時打鍵)，
///   `x>a`(前置シフト)，`space&a`(連続シフト)，`space=a`(同時打鍵の連続シフト)．親指キーは `space` `henkan` `muhenkan`，設定の親指キーは `thumbL` `thumbR`
/// - DvorakJ の配列定義: `[` ... `]` の段を `|` で区切った表．公開されている説明にある範囲(かななどの文字を出す単打の表と，
///   `{f}[` で始まる「先に f を打つ」表)を読み，操作キーの指定(`{Enter}` `^c`)・Shift の表・同時打鍵の節は読まずに数える
/// - やまぶき R の配列定義(.yab): `[ローマ字シフト無し]` などの節に，段ごとの行をコンマで区切った表．ローマ字の節の
///   シフト無し・左親指シフト・右親指シフトを読む．出力のローマ字は，標準のローマ字の表でかなにする
///
/// ほかの IME のコードや配列の表は写していない．形式は公開されている説明から読み取った．読めなかった行は理由ごとに数える
public struct LayoutImport: Sendable, Equatable {
    public enum Format: String, Sendable, Equatable, CaseIterable {
        case romajiTable
        case chord
        case dvorakJ
        case yamabuki
    }

    /// 読めなかった理由
    public enum Reason: String, Sendable, Equatable, CaseIterable, Error {
        /// 行の形が合わない(キーが読めない，出力が長すぎる，など)
        case malformedRow
        /// 同じ入力の行が重なっていて，後ろの行だけを使った
        case duplicateRow
        /// 新しいキーを打たずに当たり続ける行(ローマ字の表)
        case loopingRow
        /// 操作キーの指定や特殊なキーの名前(Enter・矢印・Ctrl の組み合わせなど)で，文字を出す行ではない
        case unsupportedOutput
        /// 読めない節(Shift の表・同時打鍵の節・英数の節・小指シフトなど)
        case unsupportedSection
        /// キーの位置が決まらない(段の中の数が合わない)
        case unknownKey
        /// 出力のローマ字が途中で終わっていて，かなにならない
        case unfinishedRomaji
        /// 設定の上限を超えた
        case overLimit

        /// 利用者に見せる理由
        public var label: String {
            switch self {
            case .malformedRow: "形が合わない"
            case .duplicateRow: "同じ入力が重なっている"
            case .loopingRow: "キーボードから打てない，または新しいキーを打たずに当たり続ける"
            case .unsupportedOutput: "操作キーなどの指定で，文字を出す行ではない"
            case .unsupportedSection: "対応していない節"
            case .unknownKey: "キーの位置が決まらない"
            case .unfinishedRomaji: "ローマ字が途中で終わっている"
            case .overLimit: "行の数の上限を超えた"
            }
        }
    }

    public var format: Format
    /// format が romajiTable のときの行(確かめる前)
    public var romajiRows: [RuleListRow] = []
    public var chordRules: [ChordRule] = []
    public var skipped: [Reason: Int] = [:]

    public init(format: Format) {
        self.format = format
    }

    /// 読めなかった行の理由と数を，「理由 n 行，…」の 1 つの文にする．無ければ空
    public var note: String {
        Reason.allCases.compactMap { reason in skipped[reason].map { "\(reason.label) \($0) 行" } }.joined(separator: "，")
    }

    public var skippedCount: Int { skipped.values.reduce(0, +) }
    public var acceptedCount: Int { format == .romajiTable ? romajiRows.count : chordRules.count }

    public mutating func skip(_ reason: Reason, _ count: Int = 1) {
        guard count > 0 else { return }
        skipped[reason, default: 0] += count
    }
}
