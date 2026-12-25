import Foundation
import Testing
@testable import HajimeDomain

@Suite("R-19: 更新を自動で確認する時刻と知らせる版")
struct UpdateNoticeTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let interval = DefaultSettings.updateAutoCheckInterval

    @Test("既定ではオフで，自動の確認は 1 日に 1 回まで")
    func defaults() {
        #expect(DefaultSettings.checksForUpdates == false)
        #expect(Settings().checksForUpdates == false)
        #expect(DefaultSettings.updateAutoCheckInterval == 24 * 60 * 60)
        #expect(DefaultSettings.updateAutoCheckPollInterval < DefaultSettings.updateAutoCheckInterval)
    }

    @Test("更新用のアプリへの頼みは URL で渡し，受けた側で同じものに戻る．知らない頼みとほかのスキームは受けない")
    func requestsByURL() throws {
        for request in UpdaterRequest.allCases {
            #expect(UpdaterRequest(try #require(request.url(scheme: "hajime-ime-updater")), scheme: "hajime-ime-updater") == request)
        }
        #expect(UpdaterRequest(try #require(URL(string: "hajime-ime-updater:install")), scheme: "hajime-ime-updater") == nil)
        #expect(UpdaterRequest(try #require(URL(string: "https:check")), scheme: "hajime-ime-updater") == nil)
        #expect(UpdaterRequest.scheme(in: ["CFBundleURLTypes": [["CFBundleURLSchemes": ["hajime-ime-updater"]]]]) == "hajime-ime-updater")
        #expect(UpdaterRequest.scheme(in: [:]) == nil)
    }

    @Test("記録が無いか，間隔が空いていれば確かめる")
    func dueWhenNoRecordOrIntervalPassed() {
        #expect(UpdateNoticePolicy.isDue(UpdateNoticeRecord(), now: Self.now))
        #expect(UpdateNoticePolicy.isDue(UpdateNoticeRecord(lastAttemptAt: Self.now - Self.interval), now: Self.now))
        #expect(UpdateNoticePolicy.isDue(UpdateNoticeRecord(lastAttemptAt: Self.now - Self.interval * 3), now: Self.now))
    }

    @Test("間隔が空いていなければ確かめない．失敗したあとも同じ")
    func notDueInsideInterval() {
        #expect(!UpdateNoticePolicy.isDue(UpdateNoticeRecord(lastAttemptAt: Self.now), now: Self.now))
        #expect(!UpdateNoticePolicy.isDue(UpdateNoticeRecord(lastAttemptAt: Self.now - Self.interval + 1), now: Self.now))
    }

    @Test("時計が戻って記録が未来にあるときは，確かめられなくならないよう確かめる")
    func dueWhenClockWentBack() {
        #expect(UpdateNoticePolicy.isDue(UpdateNoticeRecord(lastAttemptAt: Self.now + 60), now: Self.now))
    }

    @Test("新しい版は 1 度だけ知らせる")
    func notifiesOncePerVersion() throws {
        let installed = try #require(ReleaseVersion("0.2.7"))
        let latest = try #require(ReleaseVersion("0.2.8"))
        #expect(UpdateNoticePolicy.shouldNotify(latest: latest, installed: installed, record: UpdateNoticeRecord()))
        #expect(!UpdateNoticePolicy.shouldNotify(latest: latest, installed: installed, record: UpdateNoticeRecord(notifiedVersion: "0.2.8")))
        let newer = try #require(ReleaseVersion("0.2.9"))
        #expect(UpdateNoticePolicy.shouldNotify(latest: newer, installed: installed, record: UpdateNoticeRecord(notifiedVersion: "0.2.8")))
    }

    @Test("リリース候補も 1 度だけ知らせ，正式版はもう一度知らせる")
    func notifiesCandidatesOnce() throws {
        let installed = try #require(ReleaseVersion("0.4.22"))
        let candidate = try #require(ReleaseVersion("0.5.0-rc1"))
        #expect(UpdateNoticePolicy.shouldNotify(latest: candidate, installed: installed, record: UpdateNoticeRecord()))
        #expect(!UpdateNoticePolicy.shouldNotify(latest: candidate, installed: installed, record: UpdateNoticeRecord(notifiedVersion: "0.5.0-rc1")))
        let release = try #require(ReleaseVersion("0.5.0"))
        #expect(UpdateNoticePolicy.shouldNotify(latest: release, installed: candidate, record: UpdateNoticeRecord(notifiedVersion: "0.5.0-rc1")))
        #expect(!UpdateNoticePolicy.shouldNotify(latest: candidate, installed: release, record: UpdateNoticeRecord()))
    }

    @Test("同じか古い版は知らせない")
    func doesNotNotifyForSameOrOlder() throws {
        let installed = try #require(ReleaseVersion("0.2.7"))
        #expect(!UpdateNoticePolicy.shouldNotify(latest: installed, installed: installed, record: UpdateNoticeRecord()))
        let older = try #require(ReleaseVersion("0.2.6"))
        #expect(!UpdateNoticePolicy.shouldNotify(latest: older, installed: installed, record: UpdateNoticeRecord()))
    }

    @Test("記録は時刻と知らせた版だけを書く")
    func recordHoldsOnlyTimeAndVersion() throws {
        let record = UpdateNoticeRecord(lastAttemptAt: Self.now, notifiedVersion: "0.2.8")
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        #expect(Set(object.keys) == ["lastAttemptAt", "notifiedVersion"])
    }

    @Test("設定の項目として同期の対象外のまとまりに入る")
    func notSynced() {
        #expect(SyncGroup.updates.fieldNames == ["checksForUpdates"])
        #expect(!SyncGroup.updates.isSyncable)
        #expect(!SyncGroup.syncableCases.contains(.updates))
    }
}
