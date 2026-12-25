import Foundation
import HajimeApplication
import HajimeDomain

/// コマンド(hajime-ime)から，設定の画面のアプリ(Windows・Linux の hajime-settings)を起動する
public struct SettingsAppOpener: ControlScreenOpener {
    /// 初期設定を開く引数(apps/windows/crates/settings/src/app/mod.rs の SETUP)
    private static let setupArgument = "--setup"
    private static let pollInterval: TimeInterval = 0.02

    private let application: URL
    /// すぐに失敗して終わらないかを見ている時間(秒)
    private let watch: TimeInterval

    public init(application: URL, watch: TimeInterval) {
        self.application = application
        self.watch = watch
    }

    public func open(_ screen: ControlScreen) throws(ControlFailure) {
        let process = Process()
        process.executableURL = application
        process.arguments = screen == .setup ? [Self.setupArgument] : []
        // 画面を開いたあともコマンドの出力を持ったままにしない(持つと，出力を受け取る側が画面を閉じるまで待つ)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw .cannotOpen
        }
        // 画面に出せない環境(SSH など)では，起動してすぐに失敗して終わる．開いたと答えないよう，少しだけ見ている
        let deadline = Date(timeIntervalSinceNow: watch)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: Self.pollInterval) }
        if !process.isRunning, process.terminationStatus != 0 { throw .cannotOpen }
    }
}
