import AppKit
import HajimeDomain
import UserNotifications
import os

/// 「更新を自動で確認」(R-19)．IME の本体が自動の確認(UpdaterRequest.autoCheck)を頼んだときに，
/// 前の確認から 1 日が経っていれば最新のバージョンを確かめ，新しいバージョンがあるときだけ通知で 1 度知らせて終わる．
///
/// - 通信は手動の「更新を確認」と同じ(UpdateClient.manifest)．GET の要求だけで，入力の中身・設定・識別子は送らない
/// - 確かめようとした時刻は通信の前に書く．失敗しても 1 日は繰り返さない
/// - 知らせたバージョンを書き，同じバージョンは 2 度知らせない．通知が出せなかったとき(許可がない)は書かない
/// - 通知を選ぶと，OS がこのアプリを起動する．それは手動の「更新を確認」と同じ流れ(Updater)で，最新なら何も出さない
@MainActor
final class AutoChecker {
    private enum Key {
        static let lastAttemptAt = "lastAttemptAt"
        static let notifiedVersion = "notifiedVersion"
    }

    private let installedVersion: ReleaseVersion?
    private let client: UpdateClient
    private let defaults: UserDefaults
    private let now: () -> Date
    private let logger = Logger(subsystem: UpdaterIdentity.subsystem, category: "update")

    init(installedVersion: ReleaseVersion?, client: UpdateClient, defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.installedVersion = installedVersion
        self.client = client
        self.defaults = defaults
        self.now = now
    }

    func run() async {
        guard let current = installedVersion else { return }
        await removeOutdatedNotices(current)
        var record = load()
        guard UpdateNoticePolicy.isDue(record, now: now()) else { return }
        record.lastAttemptAt = now()
        save(record)
        let manifest: UpdateManifest
        do {
            manifest = try await client.manifest()
        } catch {
            logger.notice("自動の確認で最新のバージョンを取れませんでした: \(String(describing: error), privacy: .public)")
            return
        }
        guard UpdateNoticePolicy.shouldNotify(latest: manifest.version, installed: current, record: record) else { return }
        guard await notify(manifest.version) else { return }
        record.notifiedVersion = manifest.version.description
        save(record)
    }

    private func load() -> UpdateNoticeRecord {
        UpdateNoticeRecord(lastAttemptAt: defaults.object(forKey: Key.lastAttemptAt) as? Date,
                           notifiedVersion: defaults.string(forKey: Key.notifiedVersion))
    }

    private func save(_ record: UpdateNoticeRecord) {
        defaults.set(record.lastAttemptAt, forKey: Key.lastAttemptAt)
        defaults.set(record.notifiedVersion, forKey: Key.notifiedVersion)
    }

    private static let noticePrefix = "\(UpdaterIdentity.subsystem).available."

    /// 入れ終えたバージョンの知らせが通知センターに残っていれば消す(選んでも，することが無いため)
    private func removeOutdatedNotices(_ current: ReleaseVersion) async {
        let center = UNUserNotificationCenter.current()
        let outdated = await center.deliveredNotifications().map(\.request.identifier).filter { identifier in
            guard identifier.hasPrefix(Self.noticePrefix), let version = ReleaseVersion(String(identifier.dropFirst(Self.noticePrefix.count))) else { return false }
            return version <= current
        }
        if !outdated.isEmpty { center.removeDeliveredNotifications(withIdentifiers: outdated) }
    }

    /// 通知を出す．出せたか(許可されていて，追加できたか)を返す．許可は初めて出すときに 1 度だけ尋ねる
    private func notify(_ version: ReleaseVersion) async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return false }
        case .denied:
            return false
        case .authorized, .provisional, .ephemeral:
            break
        @unknown default:
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = UIStrings.noticeTitle
        content.body = UIStrings.noticeBody(version)
        let request = UNNotificationRequest(identifier: Self.noticePrefix + version.description, content: content, trigger: nil)
        do {
            try await center.add(request)
            return true
        } catch {
            logger.notice("新しいバージョンの通知を出せませんでした: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}
