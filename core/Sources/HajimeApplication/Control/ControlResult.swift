import HajimeDomain

/// コマンドの結果．標準出力・標準エラーに書く文と終了コード
public struct ControlResult: Sendable, Equatable, Codable {
    /// 標準出力に書く行(改行を除く)
    public var output: [String]
    /// 標準エラーに書く行(改行を除く)．読みと語と，渡された引数は入れない
    public var errors: [String]
    public var exitCode: ControlExitCode

    public init(output: [String] = [], errors: [String] = [], exitCode: ControlExitCode = .success) {
        self.output = output
        self.errors = errors
        self.exitCode = exitCode
    }

    /// 頼めなかった理由を知らせる結果
    public init(failure: ControlFailure) {
        self.init(errors: [ControlMessages.text(for: failure)], exitCode: failure.exitCode)
    }

    static func failure(_ message: String, _ exitCode: ControlExitCode = .failure) -> ControlResult {
        ControlResult(errors: [message], exitCode: exitCode)
    }
}

extension ControlResult: CustomStringConvertible, CustomDebugStringConvertible {
    // 出力には設定の値とユーザー辞書の語が入るので，ログには行の数だけを出す
    public var description: String { "ControlResult(outputLines: \(output.count), errorLines: \(errors.count), exitCode: \(exitCode))" }
    public var debugDescription: String { description }
}
