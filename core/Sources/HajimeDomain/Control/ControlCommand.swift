/// 外のプログラム(シェル・エディタ・自動化の道具)から Hajime IME を操作するコマンド(hajime-ime)の，1 回分の頼み(R-40)．
/// 引数の列から作る．OS によらない
public enum ControlCommand: Sendable, Equatable {
    case help
    case version
    case status(format: ControlFormat)
    case readMode
    case setMode(InputMode)
    case toggleMode
    case listSettings(format: ControlFormat)
    case readSetting(name: String, format: ControlFormat)
    case writeSetting(name: String, value: String)
    case listWords(format: ControlFormat)
    case addWords(ControlWords)
    case removeWords(ControlWords)
    case open(ControlScreen)

    /// 設定・ユーザー辞書・画面を持つプログラム(エンジンか macOS のアプリ)でなければできないか．
    /// できるものは，入力ソースとバージョンだけで答えられる
    public var needsHost: Bool {
        switch self {
        case .help, .version, .status, .readMode, .setMode, .toggleMode: false
        case .listSettings, .readSetting, .writeSetting, .listWords, .addWords, .removeWords, .open: true
        }
    }

    /// 標準入力の行を読むか
    public var readsStandardInput: Bool { self == .addWords(.standardInput) || self == .removeWords(.standardInput) }
}

/// 結果の書き方
public enum ControlFormat: Sendable, Equatable {
    /// 人が読む行．シェルでも切り出せるよう，1 行に 1 つ書く
    case text
    /// 機械が読む JSON
    case json
}

/// 足す・消す語の渡し方
public enum ControlWords: Sendable, Equatable {
    /// 引数で渡した 1 語
    case word(reading: String, word: String)
    /// 標準入力の行．引数はほかのプロセスから見えるので，見せたくない語はこちらで渡す
    case standardInput
}

/// コマンドで開く画面
public enum ControlScreen: String, Sendable, Equatable, CaseIterable {
    case settings
    case setup
}

/// コマンドの終了コード．外のプログラムが見分けるので，番号を変えない
public enum ControlExitCode: Int32, Sendable, Equatable, CaseIterable, Codable {
    case success = 0
    case failure = 1
    /// 使い方の誤り(知らないコマンド・引数の過不足・使えない値)
    case usage = 2
    /// Hajime IME が動いていない
    case notRunning = 3
    /// 動いているが，今の入力先では使われていない
    case notActive = 4
}

extension ControlCommand: CustomStringConvertible, CustomDebugStringConvertible {
    // 登録する語と設定の値には入力内容が入るので，ログには種類だけを出す
    public var description: String {
        switch self {
        case .help: "help"
        case .version: "version"
        case .status: "status"
        case .readMode: "readMode"
        case .setMode(let mode): "setMode(\(mode))"
        case .toggleMode: "toggleMode"
        case .listSettings: "listSettings"
        case .readSetting: "readSetting"
        case .writeSetting: "writeSetting"
        case .listWords: "listWords"
        case .addWords(let words): "addWords(\(words))"
        case .removeWords(let words): "removeWords(\(words))"
        case .open(let screen): "open(\(screen))"
        }
    }
    public var debugDescription: String { description }
}

extension ControlWords: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        switch self {
        case .word(let reading, let word): "word(readingLength: \(reading.count), wordLength: \(word.count))"
        case .standardInput: "standardInput"
        }
    }
    public var debugDescription: String { description }
}
