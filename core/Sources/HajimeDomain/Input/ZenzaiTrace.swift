import Foundation

/// 変換の求めと表示の組み立てを 1 行ずつ書き出す(調べるとき用．環境変数 HAJIME_ZENZAI_TRACE にファイルの場所があるときだけ書く)
public enum ZenzaiTrace {
    private static let handle: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["HAJIME_ZENZAI_TRACE"], !path.isEmpty else { return nil }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        return FileHandle(forWritingAtPath: path)
    }()
    private static let lock = NSLock()

    public static var isEnabled: Bool { handle != nil }

    public static func note(_ line: @autoclosure () -> String) {
        guard let handle else { return }
        let text = "\(Int(ProcessInfo.processInfo.systemUptime * 1000)) " + line()
        lock.withLock {
            try? handle.seekToEnd()
            handle.write(Data((text + "\n").utf8))
        }
    }
}
