import Foundation
import HajimeDomain

/// 「更新を自動で確認」(R-19)を，更新用のアプリ(macOS)や設定の画面の自動の確認(Windows・Linux)に頼む時刻を決める．
///
/// ここでは通信しない．設定がオンのときだけ，DefaultSettings.updateAutoCheckPollInterval ごとに 1 回，頼む処理(launch)を呼ぶ．
/// 頼まれた側が前に確かめようとした時刻を記録に持ち，DefaultSettings.updateAutoCheckInterval を過ぎていなければ通信せずに終わる
/// (UpdateNoticePolicy)ので，このプロセスが起動し直されても確認は 1 日に 1 回までになる．
/// 呼ぶ間隔は composition root のタイマーが決める(最初の呼びは起動から DefaultSettings.updateAutoCheckStartDelay のあと)
@MainActor
public final class UpdateAutoCheckScheduler {
    private let isEnabled: () -> Bool
    private let now: () -> Date
    private let launch: () -> Void
    private var lastLaunch: Date?

    public init(isEnabled: @escaping () -> Bool, now: @escaping () -> Date, launch: @escaping () -> Void) {
        self.isEnabled = isEnabled
        self.now = now
        self.launch = launch
    }

    /// 頼む時刻なら頼む．頼んだかを返す
    @discardableResult
    public func poll() -> Bool {
        guard isEnabled() else { return false }
        let current = now()
        if let last = lastLaunch, last <= current, current.timeIntervalSince(last) < DefaultSettings.updateAutoCheckPollInterval { return false }
        lastLaunch = current
        launch()
        return true
    }
}
