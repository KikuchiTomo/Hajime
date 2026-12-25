import HajimeDomain

/// 動いている Hajime IME に頼めなかった理由．語や設定の値は持たない
public enum ControlFailure: Error, Sendable, Equatable {
    /// Hajime IME が動いていない
    case notRunning
    /// 今の入力先では Hajime IME が使われていない
    case notActive
    /// 動いている Hajime IME のバージョンが違い，頼みを受け付けない
    case unsupported
    /// 応答が無い，設定のファイルに書けないなど
    case failed
    /// 一度に受け渡しできる大きさを超えている
    case tooLarge
    /// 標準入力をユーザー辞書の行として読めない
    case unreadableInput
    /// 画面を開けない
    case cannotOpen
}

/// 今の入力先の入力モードを読み，変える
public protocol InputModeControl {
    func currentMode() throws(ControlFailure) -> InputMode
    func setMode(_ mode: InputMode) throws(ControlFailure)
}

/// 動いている Hajime IME のバージョン
public protocol RunningVersionSource {
    /// 分からなければ nil
    func runningVersion() throws(ControlFailure) -> String?
}

/// 設定の項目を，設定のファイルと同じ名前と値で読み書きする
public protocol SettingsFieldAccess {
    /// names が空なら，すべての項目．そのときは，一覧の項目の中身を空にして返す
    func fields(_ names: [String]) throws(ControlFailure) -> [String: JSONValue]
    /// 書いたあとの値を返す．使えない値は書かれず，範囲の外の数は範囲に収まる
    func write(_ value: JSONValue, to name: String) throws(ControlFailure) -> JSONValue
}

/// ユーザー辞書の語を読み，足し，消す
public protocol UserDictionaryAccess {
    func words() throws(ControlFailure) -> [UserDictionaryEntry]
    func add(_ word: UserDictionaryEntry) throws(ControlFailure)
    /// 登録済みの語はそのままにして足す．足した数を返す
    func merge(_ words: [UserDictionaryEntry]) throws(ControlFailure) -> Int
    func remove(_ word: UserDictionaryEntry) throws(ControlFailure)
}

/// 標準入力から，ユーザー辞書のファイルと同じ形の行を読む
public protocol WordLinesSource {
    /// 読めた語と，形の誤った行の数
    func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int)
}

/// コマンド 1 回分を，動いている Hajime IME に渡して答えを待つ
public protocol ControlRequestSending {
    func send(_ request: ControlRequest) throws(ControlFailure) -> ControlResult
}

/// 設定の画面と初期設定を開く
public protocol ControlScreenOpener {
    func open(_ screen: ControlScreen) throws(ControlFailure)
}
