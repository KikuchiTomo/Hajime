import AppKit
import HajimeDomain
import UserNotifications

/// 更新用のアプリ(Hajime IME Updater)．IME の本体(Hajime.app)の Contents/Helpers に入れ，入力メニューと設定の画面の「更新を確認」から起動する．
///
/// IME の本体はサンドボックスの中で通信の権限を持たず，すべてのキー入力を受け取る．
/// 通信と管理者の権限でのインストールは，キー入力を受け取らないこの別のアプリだけが行う(SECURITY-MODEL.md の通信)．
/// 頼みは URL で受ける(UpdaterRequest)．手動の確認は，最新のときも結果を出す．自動の確認は，間隔が空いていれば最新のバージョンを確かめ，
/// 新しいバージョンがあるときだけ通知を出す(AutoChecker)．頼みを終えたらこのアプリも終わる．ここがこのアプリの composition root
enum UpdaterIdentity {
    static let subsystem = Bundle.main.bundleIdentifier ?? "men.haji.inputmethod.Hajime.Updater"
    static let displayName = Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? "Hajime IME Updater"
    /// 本体と同じバージョン(apps/macos/project.yml の MARKETING_VERSION と HAJIME_VERSION_LABEL を共有する)．リリース候補なら 0.5.0-rc1
    static let version = ReleaseVersion(bundleInfo: Bundle.main.infoDictionary)
}

@MainActor
final class UpdaterDelegate: NSObject, NSApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    private let run: @MainActor (UpdaterRequest) async -> Void
    private var waiting: [UpdaterRequest] = []
    private var current: UpdaterRequest?
    private var isLaunched = false

    init(run: @escaping @MainActor (UpdaterRequest) async -> Void) {
        self.run = run
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 知らせを出したままログアウトしても，次のログインで OS に起動させない(頼まれていない確認になる)
        NSApp.disableRelaunchOnLogin()
        UNUserNotificationCenter.current().delegate = self
    }

    /// 起動の前に頼まれた URL は，applicationDidFinishLaunching より先に届く
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let scheme = UpdaterRequest.scheme(in: Bundle.main.infoDictionary) else { return }
        urls.compactMap { UpdaterRequest($0, scheme: scheme) }.forEach(receive)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if notification.userInfo?[NSApplication.launchUserNotificationUserInfoKey] != nil { receive(.notice) }
        isLaunched = true
        // 頼みが分からない起動は，自動の確認として扱う(更新の直後は，ログアウトするまで前のバージョンの本体が，引数を捨てられた形で起動する)
        if waiting.isEmpty { waiting = [.autoCheck] }
        Task {
            while !waiting.isEmpty {
                let request = waiting.removeFirst()
                current = request
                await run(request)
                current = nil
            }
            NSApp.terminate(nil)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        receive(.notice)
    }

    /// 確かめている途中に届いた頼みは，画面を出す頼みだけを，あとに 1 つ残す
    private func receive(_ request: UpdaterRequest) {
        guard isLaunched else {
            if !waiting.contains(request) { waiting.append(request) }
            return
        }
        guard request != .autoCheck else { return }
        if let current, current != .autoCheck {
            NSApp.activate()
        } else if waiting.isEmpty {
            waiting.append(request)
        }
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    // Dock に出さない．ウィンドウと警告だけを出す
    application.setActivationPolicy(.accessory)
    // 管理者の権限で配布物を入れるために，自分自身から起動された(PackageInstaller)
    if let status = InstallCommand.run(CommandLine.arguments) { exit(status.rawValue) }
    let installedVersion = UpdaterIdentity.version
    let client = UpdateClient(version: installedVersion?.description ?? "")
    let delegate = UpdaterDelegate { request in
        switch request {
        case .autoCheck:
            await AutoChecker(installedVersion: installedVersion, client: client).run()
        case .check, .notice:
            await Updater(installedVersion: installedVersion, client: client, verifier: PackageVerifier(), installer: PackageInstaller())
                .run(announcesUpToDate: request == .check)
        }
    }
    application.delegate = delegate
    withExtendedLifetime(delegate) {
        application.run()
    }
}
