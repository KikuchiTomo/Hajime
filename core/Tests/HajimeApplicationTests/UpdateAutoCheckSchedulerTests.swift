import Foundation
import Testing
import HajimeDomain
@testable import HajimeApplication

@MainActor
@Suite("R-19: 更新の自動の確認を頼む時刻")
struct UpdateAutoCheckSchedulerTests {
    @MainActor
    private final class Fixture {
        var settings = Settings()
        var enabled: Bool {
            get { settings.checksForUpdates }
            set { settings.checksForUpdates = newValue }
        }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var launches = 0
        lazy var scheduler = UpdateAutoCheckScheduler(isEnabled: { [unowned self] in enabled }, now: { [unowned self] in now },
                                                      launch: { [unowned self] in launches += 1 })
    }

    @Test("オフのあいだは頼まない")
    func neverLaunchesWhenOff() {
        let fixture = Fixture()
        for _ in 0..<5 {
            #expect(!fixture.scheduler.poll())
            fixture.now += DefaultSettings.updateAutoCheckPollInterval
        }
        #expect(fixture.launches == 0)
    }

    @Test("オンなら 1 回頼み，見る間隔のうちは繰り返さない")
    func launchesOncePerPollInterval() {
        let fixture = Fixture()
        fixture.enabled = true
        #expect(fixture.scheduler.poll())
        fixture.now += DefaultSettings.updateAutoCheckPollInterval - 1
        #expect(!fixture.scheduler.poll())
        fixture.now += 1
        #expect(fixture.scheduler.poll())
        #expect(fixture.launches == 2)
    }

    @Test("オフにしたら止まり，またオンにしたら頼む")
    func stopsWhenTurnedOff() {
        let fixture = Fixture()
        fixture.enabled = true
        #expect(fixture.scheduler.poll())
        fixture.enabled = false
        fixture.now += DefaultSettings.updateAutoCheckPollInterval
        #expect(!fixture.scheduler.poll())
        fixture.enabled = true
        #expect(fixture.scheduler.poll())
    }
}
