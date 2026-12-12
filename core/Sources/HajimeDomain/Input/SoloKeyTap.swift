/// 修飾キーを，ほかのキーと組み合わせずに押して離したか(「左の Alt を 1 回押す」)を見分ける(R-09)．
/// Windows と Linux は apps/windows/crates/tsf/src/solo.rs が同じ判定をする
public struct SoloKeyTap: Sendable, Equatable {
    private struct Held: Sendable, Equatable {
        var key: KeyEvent.Key
        var time: UInt32
        var activity: UInt32
    }

    private var held: Held?

    public init() {}

    /// 修飾キーを押した．time は OS がキーを受けた時刻(ミリ秒)，activity はほかのキーとマウスのボタンを押した回数(分からなければ 0)
    public mutating func press(_ key: KeyEvent.Key, at time: UInt32, activity: UInt32 = 0) {
        // 先に別の修飾キーを押していれば，組み合わせなので単独にしない
        held = held == nil ? Held(key: key, time: time, activity: activity) : nil
    }

    /// ほかのキーを押した・入力欄を離れた
    public mutating func interrupt() { held = nil }

    /// 修飾キーを離した
    /// - Returns: 単独で押して離したか．押し続けた(DefaultSettings.soloKeyMilliseconds より長い)ときは false
    public mutating func release(_ key: KeyEvent.Key, at time: UInt32, activity: UInt32 = 0) -> Bool {
        defer { held = nil }
        guard let held, held.key == key, held.activity == activity else { return false }
        return time &- held.time <= UInt32(DefaultSettings.soloKeyMilliseconds)
    }
}
