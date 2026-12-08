#if os(Linux)
import Foundation
import HajimeDomain

/// 読みで呼び出すコマンド(LauncherCommand)を Linux で動かす(R-22．macOS の CommandLauncher，Windows の WindowsCommandLauncher と同じ役)．
///
/// エンジンのプロセス(hajime-engine-host)で動かす．行き先だけを渡し，引数は渡さない(打った文字や候補を差し込まない)．シェルは通さない
public enum LinuxCommandLauncher {
    /// 道具(xdg-open・gio)を探す場所
    private static let toolDirectories = ["/usr/bin", "/bin", "/usr/local/bin"]

    public static func run(_ command: LauncherCommand) {
        guard command.isValid else { return }
        switch command.kind {
        case .openApplication:
            // アプリは，デスクトップエントリ(.desktop)か実行ファイルで指す．スクリプトをシェルに渡して動かすことはしない
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: command.target, isDirectory: &isDirectory), !isDirectory.boolValue else { return }
            if command.target.hasSuffix(".desktop") {
                launch(tool: "gio", arguments: ["launch", command.target])
            } else if FileManager.default.isExecutableFile(atPath: command.target) {
                start(URL(fileURLWithPath: command.target), arguments: [])
            }
        case .openFile:
            guard FileManager.default.fileExists(atPath: command.target) else { return }
            launch(tool: "xdg-open", arguments: [command.target])
        case .openURL:
            launch(tool: "xdg-open", arguments: [command.target])
        case .runShortcut:
            // ショートカット App は macOS だけ
            break
        }
    }

    private static func launch(tool: String, arguments: [String]) {
        guard let path = toolDirectories.map({ "\($0)/\(tool)" }).first(where: FileManager.default.isExecutableFile(atPath:)) else { return }
        start(URL(fileURLWithPath: path), arguments: arguments)
    }

    private static func start(_ executable: URL, arguments: [String]) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
#endif
