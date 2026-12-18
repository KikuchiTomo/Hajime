import Foundation

/// 「更新を自動で確認」(R-19)の判断．通信と知らせは OS ごとの更新用のアプリが行い，ここは何をいつ行うかだけを決める．
///
/// 更新用のアプリは，確かめようとした最後の時刻(lastAttemptAt)と，知らせた最後のバージョン(notifiedVersion)だけを記録に持つ．
/// 入力した文字・読み・設定・利用者を識別できる情報は記録にも通信にも入れない
public struct UpdateNoticeRecord: Sendable, Equatable, Codable {
    /// 確かめようとした最後の時刻．通信の前に書くので，失敗したときも同じ間隔が空くまで繰り返さない
    public var lastAttemptAt: Date?
    /// 知らせた最後のバージョン(「0.2.7」の形)．同じバージョンを 2 度知らせない
    public var notifiedVersion: String?

    public init(lastAttemptAt: Date? = nil, notifiedVersion: String? = nil) {
        self.lastAttemptAt = lastAttemptAt
        self.notifiedVersion = notifiedVersion
    }
}

public enum UpdateNoticePolicy {
    /// 自動の確認を行う時刻か．前に確かめようとしてから interval 秒が経っていれば行う．
    /// 記録が無いときは行う．時計が戻って記録が未来にあるときも，確かめられなくなるのを避けるため行う
    public static func isDue(_ record: UpdateNoticeRecord, now: Date, interval: TimeInterval = DefaultSettings.updateAutoCheckInterval) -> Bool {
        guard let last = record.lastAttemptAt else { return true }
        guard last <= now else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// 知らせるか．今より新しいバージョンで，まだ知らせていないときだけ知らせる
    public static func shouldNotify(latest: ReleaseVersion, installed: ReleaseVersion, record: UpdateNoticeRecord) -> Bool {
        guard latest > installed else { return false }
        return record.notifiedVersion.flatMap(ReleaseVersion.init) != latest
    }
}
