/// 使われなくなってから決まった時間がたったときに，1 回だけ動かす処理．
///
/// 使われるたびに noteActivity を呼ぶ．待つあいだにまた使われたら，そこから数え直す．動かしたあとは，次に使われるまで動かさない
@MainActor
public final class IdleAction {
    /// 秒を渡すと，そのあとに処理を呼ぶもの
    public typealias Schedule = @MainActor (_ seconds: Double, _ body: @escaping @MainActor () -> Void) -> Void

    private let delay: Double
    private let now: @MainActor () -> ContinuousClock.Instant
    private let schedule: Schedule
    private let action: @MainActor () -> Void
    private var lastActivity: ContinuousClock.Instant?
    private var isWaiting = false

    /// - Parameters:
    ///   - delay: 使われなくなってから動かすまでの時間(秒)
    ///   - schedule: 時間がたったあとに呼ぶ仕組み(テストでは手で進める)
    public init(delay: Double, now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }, schedule: @escaping Schedule,
                action: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.now = now
        self.schedule = schedule
        self.action = action
    }

    public func noteActivity() {
        lastActivity = now()
        // 待っているあいだは予約を足さない(1 打ごとに増やさない)．時間が来たときに，最後に使われてからの時間を見て待ち直す
        guard !isWaiting else { return }
        isWaiting = true
        wait(delay)
    }

    private func wait(_ seconds: Double) {
        schedule(seconds) { [weak self] in self?.check() }
    }

    private func check() {
        guard let lastActivity else { return }
        let remaining = delay - (now() - lastActivity) / .seconds(1)
        if remaining > 0 {
            wait(remaining)
        } else {
            isWaiting = false
            action()
        }
    }
}
