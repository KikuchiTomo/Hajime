import AppKit
import HajimeDomain

/// 更新用のアプリ(Hajime IME Updater)．IME の本体(Hajime.app)の Contents/Helpers に入れ，入力メニューと設定の画面の「更新を確認」から起動する．
///
/// IME の本体はサンドボックスの中で通信の権限を持たず，すべてのキー入力を受け取る．
/// 通信と管理者の権限でのインストールは，キー入力を受け取らないこの別のアプリだけが行う(SECURITY-MODEL.md の通信)．
/// 起動されたら 1 回だけ更新を確かめて終わる．自動の確認の引数(DefaultSettings.updateAutoCheckArgument)で起動されたときは，
/// 確認の間隔が空いていれば最新のバージョンを確かめ，新しいバージョンがあるときだけ通知を出して終わる(AutoChecker)．ここがこのアプリの composition root
enum UpdaterIdentity {
    static let subsystem = Bundle.main.bundleIdentifier ?? "men.haji.inputmethod.Hajime.Updater"
    static let displayName = Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? "Hajime IME Updater"
    /// 本体と同じバージョン(apps/macos/project.yml の MARKETING_VERSION を共有する)
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
}

@MainActor
final class UpdaterDelegate: NSObject, NSApplicationDelegate {
    private let run: @MainActor () async -> Void

    init(run: @escaping @MainActor () async -> Void) {
        self.run = run
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await run()
            NSApp.terminate(nil)
        }
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    // Dock に出さない．ウィンドウと警告だけを出す
    application.setActivationPolicy(.accessory)
    // 管理者の権限で配布物を入れるために，自分自身から起動された(PackageInstaller)
    if let status = InstallCommand.run(CommandLine.arguments) { exit(status.rawValue) }
    let installedVersion = ReleaseVersion(UpdaterIdentity.version)
    let client = UpdateClient(version: UpdaterIdentity.version)
    let delegate: UpdaterDelegate
    if CommandLine.arguments.contains(DefaultSettings.updateAutoCheckArgument) {
        let checker = AutoChecker(installedVersion: installedVersion, client: client)
        delegate = UpdaterDelegate(run: { await checker.run() })
    } else {
        let updater = Updater(installedVersion: installedVersion, client: client, verifier: PackageVerifier(), installer: PackageInstaller())
        delegate = UpdaterDelegate(run: { await updater.run() })
    }
    application.delegate = delegate
    withExtendedLifetime(delegate) {
        application.run()
    }
}
