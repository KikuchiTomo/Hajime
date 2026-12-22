import Foundation
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// キーの処理が変換器を使うあいだ，途中でやめた裏の計算が取り直して割り込まないこと．割り込めると，求め直しとやめさせることの
/// 繰り返しになり，Space が何秒も固まる．
/// キーの処理の側は MainActor ではなく専用のスレッドで動かす(MainActor の空きを待つ時間が，時間の上限に数えられないように)．
/// 守りが外れたときも止まらずに失敗するよう，裏の計算の回数と待つ時間にも上限を置く
@Suite("変換器の順番")
struct ConverterGateTests {
    /// 終わってはすぐ次を始めることを繰り返す裏の計算
    private final class Background: @unchecked Sendable {
        private let state = NSLock()
        private var stopped = false
        private var starts = 0
        let finished = DispatchSemaphore(value: 0)

        var startCount: Int { state.withLock { starts } }
        func stop() { state.withLock { stopped = true } }

        func run(_ gate: ConverterGate) {
            while !state.withLock({ stopped }) {
                _ = gate.infer { _ in
                    // 順番が回らない作りに戻ったとき，テストが終わらなくならないよう，多すぎればやめる
                    state.withLock {
                        starts += 1
                        if starts >= 3000 { stopped = true }
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
            }
            finished.signal()
        }
    }

    /// 別のスレッドで動かして，終わるまで待つ
    private func onThread<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { continuation.resume(returning: body()) }
        }
    }

    @Test("キーの処理が何度変換器を使っても，裏の計算はあいだに入らない", .timeLimit(.minutes(2)))
    func backgroundStaysOutDuringKeyHandling() async {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let background = Background()
        Thread.detachNewThread { background.run(gate) }
        let intrusions = await onThread {
            while background.startCount == 0 { Thread.sleep(forTimeInterval: 0.001) }
            var intrusions = 0
            for _ in 0..<20 {
                gate.setUrgent(true)
                gate.use { _ in }
                let before = background.startCount
                for _ in 0..<20 {
                    gate.use { _ in }
                    Thread.sleep(forTimeInterval: 0.0002)
                }
                intrusions += background.startCount - before
                gate.setUrgent(false)
                Thread.sleep(forTimeInterval: 0.003)
            }
            return intrusions
        }
        #expect(intrusions == 0)
        #expect(background.startCount > 1)
        background.stop()
        // DispatchSemaphore.wait は async の中では呼べない(macOS の Swift)ので，別のスレッドで待つ
        let finished = background.finished
        let stopped = await onThread { finished.wait(timeout: .now() + 30) }
        #expect(stopped == .success)
    }

    @Test("キーの処理の中で裏の計算を待つあいだは，裏が変換器を使える", .timeLimit(.minutes(2)))
    func waitingLetsBackgroundRun() async {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let result = await onThread {
            let done = DispatchSemaphore(value: 0)
            var result = DispatchTimeoutResult.timedOut
            gate.setUrgent(true)
            Thread.detachNewThread {
                _ = gate.infer { _ in }
                done.signal()
            }
            gate.waitForBackground { result = done.wait(timeout: .now() + 30) }
            gate.setUrgent(false)
            return result
        }
        #expect(result == .success)
    }

    @Test("裏の計算が変換器を放さなくても，上限を過ぎればキーの処理は戻る", .timeLimit(.minutes(2)))
    func inputReturnsWhenBackgroundHoldsConverter() async {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let (light, model, later) = await onThread {
            let held = DispatchSemaphore(value: 0), releases = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                _ = gate.infer { _ in
                    held.signal()
                    releases.wait()
                }
                released.signal()
            }
            held.wait()
            gate.setUrgent(true)
            let light: Int? = gate.use(until: .now + .milliseconds(30)) { _ in 1 }
            let model: Int? = gate.infer(until: .now + .milliseconds(30)) { _ in 1 }
            gate.setUrgent(false)
            releases.signal()
            released.wait()
            return (light, model, gate.infer(until: .now + .seconds(30)) { _ in 1 })
        }
        #expect(light == nil)
        #expect(model == nil)
        #expect(later == 1)
    }

    @Test("要らなくなった裏の計算は，順番が来ても始めない")
    func abandonedInferenceDoesNotStart() async {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let result: Int? = await onThread { gate.infer(isAbandoned: { true }) { _ in 1 } }
        #expect(result == nil)
    }
}
