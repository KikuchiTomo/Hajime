import Foundation
import HajimeApplication
import HajimeTestSupport
import Testing

/// 上限は手で進める時計(ManualClock)で測る．実際の時計で測ると，ほかのテストやビルドで混んでいるときに，
/// 仕事が動き出す前に上限が過ぎたり，取り消しが届くのを待つあいだに時間切れになったりして，結果が変わる
@Suite("待つものの時間の上限")
struct DeadlineTests {
    /// 取り消されるまで返さない仕事
    private final class Work: Sendable {
        /// 仕事が動き出したら終わる
        let started = Gate()
        /// 取り消しを受けたら終わる
        private let cancelled = Gate()

        var isCancelled: Bool { cancelled.isOpen }

        func run() async -> Int {
            await withTaskCancellationHandler {
                started.open()
                await cancelled.wait()
                return 1
            } onCancel: {
                cancelled.open()
            }
        }
    }

    @Test("上限を過ぎたら nil を返し，仕事に取り消しを伝える(CPU を使い続けない)")
    func timeoutCancelsWork() async {
        let clock = ManualClock()
        let work = Work()
        async let value = Deadline.run(seconds: 5, clock: clock) { await work.run() }
        await work.started.wait()
        await clock.waitForSleeper()
        // 上限の手前では，まだ待っている
        clock.advance(by: .seconds(4.9))
        #expect(!work.isCancelled)
        clock.advance(by: .seconds(0.1))
        #expect(await value == nil)
        // 取り消しは nil を返す前に伝えるので，返ったときにはもう届いている
        #expect(work.isCancelled)
    }

    @Test("呼んだ側が取り消されたら，上限を待たずに仕事にも取り消しを伝える")
    func callerCancellationReachesWork() async {
        let clock = ManualClock()
        let work = Work()
        let caller = Task { await Deadline.run(seconds: 60, clock: clock) { await work.run() } }
        await work.started.wait()
        caller.cancel()
        // 仕事が取り消しを受けて返した値が，そのまま返る
        #expect(await caller.value == 1)
        #expect(work.isCancelled)
    }

    @Test("仕事が動き出す前に呼んだ側が取り消されても，仕事に取り消しを伝える")
    func earlyCancellationReachesWork() async {
        let clock = ManualClock()
        let work = Work()
        let caller = Task { await Deadline.run(seconds: 60, clock: clock) { await work.run() } }
        caller.cancel()
        #expect(await caller.value == 1)
        #expect(work.isCancelled)
    }

    @Test("上限より早く終われば値を返す")
    func returnsValue() async {
        #expect(await Deadline.run(seconds: 5, clock: ManualClock()) { 7 } == 7)
    }
}
