import Foundation

/// 急ぐ側(キーの処理)と急がない側(裏の計算)が，1 つのものを順番に使うための鍵．
///
/// 急ぐ側が待っているあいだと，急ぐ処理が続くあいだ(hold)は，急がない側は取らない．ふつうの鍵だけでは，急がない側が
/// 放してすぐ取り直すと，待っている急ぐ側に順番が回らないことがある(裏の計算をやめさせても，求め直しがすぐ始まって Space が固まる)．
/// 急ぐ側は 1 つのスレッド(メイン)だけ．同じスレッドは重ねて取れる
final class UrgentLock: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let condition = NSCondition()
    /// 順番を待っている急ぐ側があるか
    private var isUrgentWaiting = false
    /// 急ぐ処理が続いているか
    private var isHeld = false

    /// 急ぐ側として取る．ほかが使っていれば，待つ前に whenBusy を呼ぶ(使っている側にやめてもらうため)
    func lockUrgently(whenBusy: () -> Void) {
        guard !lock.try() else { return }
        update { isUrgentWaiting = true }
        whenBusy()
        lock.lock()
        update { isUrgentWaiting = false }
    }

    /// 急がない側として取る．急ぐ側が待っているか，急ぐ処理が続いていれば，それが済むまで取らない
    func lockPatiently() {
        while true {
            condition.lock()
            while isUrgentWaiting || isHeld { condition.wait() }
            condition.unlock()
            lock.lock()
            // 確かめてから取るまでのあいだに急ぐ側が来ていたら，譲る
            condition.lock()
            let yields = isUrgentWaiting || isHeld
            condition.unlock()
            guard yields else { return }
            lock.unlock()
        }
    }

    func unlock() {
        lock.unlock()
    }

    /// 急ぐ処理を始めた・終えた．続くあいだに急ぐ側が何度取って放しても，急がない側はあいだに入らない
    func setHeld(_ held: Bool) {
        update { isHeld = held }
    }

    private func update(_ body: () -> Void) {
        condition.lock()
        body()
        condition.broadcast()
        condition.unlock()
    }
}
