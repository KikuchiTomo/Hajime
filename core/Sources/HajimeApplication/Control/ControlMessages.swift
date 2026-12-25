import HajimeDomain

/// コマンド(hajime-ime)が書く文．読みと語と，渡された引数は入れない
enum ControlMessages {
    static let help = """
        Hajime IME を操作するコマンド

        使い方: hajime-ime <コマンド>

          mode                             今の入力モードを表示(japanese か direct)
          mode japanese | direct | toggle  入力モードを切り替え(kana と eisu も使用可能)
          status [--json]                  動作しているか，バージョン，入力モードを表示
          settings list [--json]           設定の名前と値を表示
          settings get <名前> [--json]     設定の値を表示
          settings set <名前> <値>         設定を変更
          dictionary list [--json]         ユーザー辞書の語を表示
          dictionary add <読み> <語>       ユーザー辞書に語を追加
          dictionary remove <読み> <語>    ユーザー辞書から語を削除
          dictionary add -                 標準入力の行「読み<タブ>語」を追加(remove も同じ)
          open settings | setup            設定の画面か初期設定を開く
          version                          このコマンドのバージョンを表示
          help                             この説明を表示

        終了コード: 0 成功，1 失敗，2 使い方の誤り，3 Hajime IME が動作していない，4 今の入力先で Hajime IME を使用していない
        """

    static let seeHelp = "使い方は hajime-ime help で表示します．"
    static let unknownSetting = "この名前の設定はありません．名前は hajime-ime settings list で表示します．"
    static let readOnlySetting = "この設定はコマンドでは変更できません．設定の画面で変更してください．"
    static let wrongBool = "この設定の値は true か false です．"
    static let wrongNumber = "この設定の値は数です．"
    static let refusedValue = "この設定では使えない値です．変更していません．"
    static func limitedValue(_ value: String) -> String { "範囲の外の値なので，\(value) にしました．" }
    static let invalidWord = "登録できない読みか語です．"
    static let dictionaryFull = "ユーザー辞書の語の数が上限に達しています．"
    static let unknownVersion = "バージョンが分かりません．"
    static let noSuchWord = "この語は登録されていません．"
    static func skippedLines(_ count: Int) -> String { "読めない行が \(count) 行ありました．" }

    static func text(for failure: ControlFailure) -> String {
        switch failure {
        case .notRunning: "Hajime IME が動作していません．"
        case .notActive: "今の入力先では Hajime IME を使用していません．"
        case .unsupported: "動作している Hajime IME のバージョンが，このコマンドに対応していません．"
        case .failed: "Hajime IME が応答しないか，変更を保存できませんでした．"
        case .tooLarge: "一度に扱える大きさを超えています．"
        case .unreadableInput: "標準入力を読めません．UTF-8 の「読み<タブ>語」の行を渡してください．"
        case .cannotOpen: "画面を開けませんでした．"
        }
    }

    static func text(for failure: ControlCommandParser.Failure) -> String {
        switch failure {
        case .missingCommand: "コマンドを指定してください．"
        case .unknownCommand: "このコマンドはありません．"
        case .unknownOption: "ここでは使えないオプションがあります．「-」で始まる値は，前に -- を付けてください．"
        case .missingArgument: "引数が足りません．"
        case .tooManyArguments: "引数が多すぎます．空白を含む値は引用符で囲んでください．"
        case .unknownMode: "入力モードは japanese，direct，toggle のどれかです．"
        case .unknownScreen: "開ける画面は settings と setup です．"
        }
    }
}
