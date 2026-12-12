import HajimeApplication
import Testing

@Suite("使われなくなってから 1 回だけ動かす処理")
@MainActor
struct IdleActionTests {
    /// 手で進める時計と予約
    private final class Clock {
        private let start = ContinuousClock.now
        private(set) var seconds = 0.0
        private(set) var waiting: [(due: Double, body: @MainActor () -> Void)] = []

        func now() -> ContinuousClock.Instant { start + .seconds(seconds) }
        func schedule(_ delay: Double, _ body: @escaping @MainActor () -> Void) { waiting.append((seconds + delay, body)) }

        @MainActor func advance(to time: Double) {
            while let index = waiting.indices.filter({ waiting[$0].due <= time }).min(by: { waiting[$0].due < waiting[$1].due }) {
                let next = waiting.remove(at: index)
                seconds = max(seconds, next.due)
                next.body()
            }
            seconds = time
        }
    }

    @Test("最後に使われてから決まった時間がたったら 1 回だけ動き，次に使われるまで動かない")
    func runsOncePerIdlePeriod() {
        let clock = Clock()
        var count = 0
        let idle = IdleAction(delay: 5, now: { clock.now() }, schedule: { clock.schedule($0, $1) }, action: { count += 1 })
        idle.noteActivity()
        clock.advance(to: 4)
        idle.noteActivity()
        clock.advance(to: 8)
        #expect(count == 0)
        clock.advance(to: 10)
        #expect(count == 1)
        clock.advance(to: 100)
        #expect(count == 1)
        idle.noteActivity()
        clock.advance(to: 106)
        #expect(count == 2)
    }

    @Test("続けて使われても，待つ予約は 1 つだけ")
    func keepsSingleSchedule() {
        let clock = Clock()
        let idle = IdleAction(delay: 5, now: { clock.now() }, schedule: { clock.schedule($0, $1) }, action: {})
        for _ in 0..<100 { idle.noteActivity() }
        #expect(clock.waiting.count == 1)
    }
}
