import Foundation
import HajimeApplication
import HajimeDomain
#if os(Windows)
import CWindowsControl
#endif

/// コマンド(hajime-ime)の標準入力から，ユーザー辞書のファイルと同じ形の行を読む
public struct StandardInputWords: WordLinesSource {
    private let input: FileHandle

    public init(input: FileHandle) {
        self.input = input
    }

    public func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int) {
        do {
            let result = try UserDictionaryFile.readCounting(from: input)
            return (result.entries, result.skipped)
        } catch UserDictionaryFile.FileError.fileTooLarge {
            throw .tooLarge
        } catch {
            throw .unreadableInput
        }
    }
}

/// コマンド(hajime-ime)の結果を書く先
public enum StandardStreams {
    public static func write(_ result: ControlResult) {
        write(result.output, isError: false)
        write(result.errors, isError: true)
    }

    private static func write(_ lines: [String], isError: Bool) {
        guard !lines.isEmpty else { return }
        let text = lines.joined(separator: "\n") + "\n"
        #if os(Windows)
        // コンソールには，コンソールの文字コード(日本語の Windows では Shift_JIS)によらず読めるよう，UTF-16 のまま渡す．
        // ファイルやほかのプログラムに渡すときは，下で UTF-8 で書く
        let units = Array(text.utf16)
        if units.withUnsafeBufferPointer({ hajime_control_write_console(isError, $0.baseAddress, $0.count) }) { return }
        #endif
        // 受け取る側が先に閉じたときは，残りを捨てて終わる
        try? (isError ? FileHandle.standardError : .standardOutput).write(contentsOf: Data(text.utf8))
    }
}
