import Foundation
@testable import HajimeEngine
import Testing

/// 裏の計算が放してすぐ取り直し続けても，キーの処理に順番が回ること
@Suite("急ぐ側が先に使う鍵")
struct UrgentLockTests {
    /// やめるよう頼まれると放し，すぐに取り直して初めからやり直す裏の計算
    private final class Background: @unchecked Sendable {
        let lock = UrgentLock()
        private let state = NSLock()
        private var stopped = false
        private var requested = false
        private var restarts = 0

        private var isStopped: Bool { state.withLock { stopped } }
        func stop() { state.withLock { stopped = true } }
        /// やめるよう頼む．取り消すときは，頼んでいるあいだに裏が使い始めた回数を返す
        func request() { state.withLock { requested = true; restarts = 0 } }
        func withdraw() -> Int { state.withLock { requested = false; return restarts } }

        func run() {
            while !isStopped {
                lock.acquire()
                // 順番が回らない作りに戻ったとき，テストが終わらなくならないよう，取り直しが多すぎればやめる
                state.withLock {
                    if requested { restarts += 1 }
                    if restarts >= 1000 { stopped = true }
                }
                while !state.withLock({ requested || stopped }) { Thread.sleep(forTimeInterval: 0.0001) }
                lock.release()
            }
        }
    }

    /// 時間の上限を守らせるため，別のスレッドで動かして待つ
    private func onThread<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { continuation.resume(returning: body()) }
        }
    }

    @Test("急ぐ側が待っているあいだ，裏は 1 度も取り直さない", .timeLimit(.minutes(1)), arguments: [1, 3])
    func backgroundDoesNotRestartWhileUrgentWaits(threads: Int) async {
        let background = Background()
        for _ in 0..<threads { Thread.detachNewThread { background.run() } }
        let restarts = await onThread {
            var restarts = 0
            for _ in 0..<300 {
                background.lock.beginUrgent()
                background.lock.acquire { background.request() }
                restarts += background.withdraw()
                background.lock.release()
                background.lock.endUrgent()
                Thread.sleep(forTimeInterval: 0.0005)
            }
            background.stop()
            return restarts
        }
        #expect(restarts == 0)
    }

    @Test("急ぐ処理が続くあいだは，放しても裏は入らない．終われば入る", .timeLimit(.minutes(1)))
    func holdKeepsBackgroundOut() async {
        let lock = UrgentLock()
        let entered = DispatchSemaphore(value: 0)
        let (during, after) = await onThread {
            lock.beginUrgent()
            Thread.detachNewThread {
                lock.acquire()
                entered.signal()
                lock.release()
            }
            for _ in 0..<20 {
                lock.acquire()
                lock.acquire()
                lock.release()
                lock.release()
            }
            let during = entered.wait(timeout: .now() + 0.2)
            lock.endUrgent()
            return (during, entered.wait(timeout: .now() + 30))
        }
        #expect(during == .timedOut)
        #expect(after == .success)
    }

    @Test("待つ時刻の上限を過ぎたら，取らずにあきらめる．あとで空けば取れる", .timeLimit(.minutes(1)))
    func acquireGivesUpAtDeadline() async {
        let lock = UrgentLock()
        let held = DispatchSemaphore(value: 0), releases = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0)
        let (first, second, taken) = await onThread {
            Thread.detachNewThread {
                lock.acquire()
                held.signal()
                releases.wait()
                lock.release()
                released.signal()
            }
            held.wait()
            var taken = 0
            let first = lock.acquire(until: .now + .milliseconds(30), whenTaken: { taken += 1 })
            releases.signal()
            released.wait()
            let second = lock.acquire(until: .now + .seconds(30), whenTaken: { taken += 1 })
            if second { lock.release() }
            return (first, second, taken)
        }
        #expect(!first)
        #expect(second)
        #expect(taken == 1)
    }
}
