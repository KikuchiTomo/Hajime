import Foundation

/// 急ぐ側(キーの処理)と急がない側(裏の計算)が，1 つのものを順番に使うための鍵．
///
/// 急ぐ処理が続くあいだ(beginUrgent から endUrgent まで)，ほかのスレッドは新しく取らない．ふつうの鍵だけでは，急がない側が
/// 放してすぐ取り直すと，待っている急ぐ側に順番が回らないことがある(裏の計算をやめさせても，求め直しがすぐ始まって Space が固まる)．
/// 急ぐ側は，急ぐ処理を始めたスレッドで見分ける(エンジンのプロセスは dispatchMain で動くので，MainActor の処理が
/// メインスレッドで動くとは限らない)．持っているスレッドは重ねて取れる
final class UrgentLock: @unchecked Sendable {
    private let condition = NSCondition()
    private var owner: Thread?
    private var depth = 0
    /// 急ぐ処理をしているスレッド
    private var urgentThread: Thread?

    func beginUrgent() { setUrgentThread(Thread.current) }
    func endUrgent() { setUrgentThread(nil) }

    /// このスレッドが急ぐ処理の中か
    var isUrgent: Bool { condition.withLock { urgentThread === Thread.current } }

    /// ほかのスレッドが持っているか(聞いた時点の答え)
    var isHeldByOther: Bool { condition.withLock { owner != nil && owner !== Thread.current } }

    /// 取る．急ぐ処理の中で，ほかが使っていれば，待つ前に whenBusy を呼ぶ(使っている側にやめてもらうため)．
    /// - Parameters:
    ///   - deadline: 待つのをあきらめる時刻．nil なら取れるまで待つ
    ///   - whenTaken: 新しく取ったときに，ほかのスレッドが whenBusy を呼べないうちに呼ぶ(前に使っていた側への頼みを消すため)
    /// - Returns: 取れたか．false なら release を呼ばない
    @discardableResult
    func acquire(until deadline: ContinuousClock.Instant? = nil, whenBusy: () -> Void = {}, whenTaken: () -> Void = {}) -> Bool {
        let current = Thread.current
        condition.lock()
        defer { condition.unlock() }
        if owner === current {
            depth += 1
            return true
        }
        if urgentThread === current, owner != nil { whenBusy() }
        while owner != nil || (urgentThread != nil && urgentThread !== current) {
            guard let deadline else {
                condition.wait()
                continue
            }
            let rest = ContinuousClock.now.duration(to: deadline)
            guard rest > .zero else { return false }
            _ = condition.wait(until: Date(timeIntervalSinceNow: rest / .seconds(1)))
        }
        owner = current
        depth = 1
        whenTaken()
        return true
    }

    func release() {
        condition.lock()
        defer { condition.unlock() }
        depth -= 1
        guard depth == 0 else { return }
        owner = nil
        condition.broadcast()
    }

    private func setUrgentThread(_ thread: Thread?) {
        condition.lock()
        defer { condition.unlock() }
        urgentThread = thread
        condition.broadcast()
    }
}
