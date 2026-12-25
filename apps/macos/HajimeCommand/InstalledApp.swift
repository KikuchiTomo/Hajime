import AppKit
import HajimeApplication
import HajimeDomain

/// このコマンドが入っている Hajime IME のアプリ
struct InstalledApp: RunningVersionSource {
    let identifier: String
    /// ディスクにあるアプリのバージョン．更新したあとログアウトするまでは，動いているアプリより新しい
    let version: String?
    private let program: URL

    /// Hajime.app/Contents/Helpers/hajime-ime から 3 つ上がる
    init?(containing executable: URL) {
        let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", let bundle = Bundle(url: app), let identifier = bundle.bundleIdentifier, let program = bundle.executableURL else { return nil }
        self.identifier = identifier
        self.program = program
        version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty }

    /// 動いているアプリに尋ねる．答えない古いバージョンなら nil
    func runningVersion() throws(ControlFailure) -> String? {
        guard isRunning else { throw .notRunning }
        let process = Process()
        let output = Pipe()
        process.executableURL = program
        process.arguments = [DefaultSettings.controlRelayArgument, "version"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw .failed
        }
        let answer = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == ControlExitCode.success.rawValue else { return nil }
        return String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// アプリの実行ファイルに入れ替わり，頼みを動いているアプリに渡させる(CommandRelay)．標準入力・出力と終了コードは，そのまま引き継がれる．
    /// 戻るのは，入れ替われなかったときだけ
    func relay(_ arguments: [String]) -> ControlResult {
        var pointers: [UnsafeMutablePointer<CChar>?] = ([program.path, DefaultSettings.controlRelayArgument] + arguments).map { strdup($0) }
        pointers.append(nil)
        execv(program.path, pointers)
        return ControlResult(failure: .failed)
    }
}
