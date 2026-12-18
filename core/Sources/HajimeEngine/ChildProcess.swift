import Foundation
#if os(Windows)
import CWindowsProcess

/// Windows で子プロセスを起動する．開いているファイルを子に引き継がせない．
///
/// Foundation の Process は，開いているものをすべて引き継がせて起動する(CreateProcessW の bInheritHandles が true)．書いている途中の一時ファイルを
/// 子が開いたままにすると，名前を変えて置き換える所がエラー 32(ほかが使っている)で失敗する．設定の画面のように長く動く子では，閉じるまで続く
public final class ChildProcess: @unchecked Sendable {
    public struct LaunchFailed: Error, Equatable {
        /// Win32 のエラーの番号
        public var code: UInt32
    }

    private let process: OpaquePointer

    /// - Parameter executable: 実行ファイル．PATH からは探さない
    public init(_ executable: URL, arguments: [String] = []) throws {
        let path = Self.nativePath(executable)
        // 起動の処理がコマンドの行を書き換えることがあるので，書ける場所に置いて渡す
        var line = Array(WindowsCommandLine.make([path] + arguments).utf16) + [0]
        var code: UInt32 = 0
        guard let process = path.withCString(encodedAs: UTF16.self, { hajime_process_start($0, &line, &code) }) else { throw LaunchFailed(code: code) }
        self.process = process
    }

    deinit { hajime_process_release(process) }

    /// 終わるまで待ち，終わりの値を返す
    public func waitUntilExit() -> UInt32 { hajime_process_wait(process) }

    public func terminate() { hajime_process_terminate(process) }

    /// 子プロセスが前に出ることを許す．このプロセスが前に出る許しを持っているときだけ効く．
    /// 入力先のアプリが，エンジンに許す(AllowSetForegroundWindow)．エンジンが起動した設定の画面は，この許しを子に渡さないと後ろに開く
    @discardableResult
    public func allowForeground() -> Bool { hajime_process_allow_foreground(process) }

    private static func nativePath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? url.path
    }
}
#endif

/// 引数の並びを Windows のコマンドの行にする．受け取る側(CommandLineToArgvW と C のランタイム)が元の並びに戻せる形に囲む
enum WindowsCommandLine {
    static func make(_ arguments: [String]) -> String { arguments.map(quoted).joined(separator: " ") }

    /// 空白・タブ・引用符を含むか空の引数は引用符で囲む．引用符と，囲む引用符の前に並ぶ \ は，\ を重ねて文字として渡す
    private static func quoted(_ argument: String) -> String {
        guard argument.isEmpty || argument.contains(where: { " \t\n\u{B}\"".contains($0) }) else { return argument }
        var result = "\""
        var backslashes = 0
        for character in argument {
            if character == "\\" {
                backslashes += 1
                continue
            }
            result += String(repeating: "\\", count: character == "\"" ? backslashes * 2 + 1 : backslashes)
            backslashes = 0
            result.append(character)
        }
        return result + String(repeating: "\\", count: backslashes * 2) + "\""
    }
}
