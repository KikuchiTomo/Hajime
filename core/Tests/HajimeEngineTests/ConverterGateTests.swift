import Foundation
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// キーの処理が変換器を使うあいだ，途中でやめた裏の計算が取り直して割り込まないこと．割り込めると，求め直しとやめさせることの
/// 繰り返しになり，Space が何秒も固まる．
/// 時間の上限(timeLimit)は付けない．MainActor の空きを待つ時間も数えられ，ほかのテストが多いと何もしないうちに越える．代わりに，裏の計算の回数と待つ時間に上限を置く
@Suite("変換器の順番")
@MainActor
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

    @Test("キーの処理が何度変換器を使っても，裏の計算はあいだに入らない")
    func backgroundStaysOutDuringKeyHandling() {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let background = Background()
        Thread.detachNewThread { background.run(gate) }
        while background.startCount == 0 { Thread.sleep(forTimeInterval: 0.001) }

        var intrusions = 0
        for _ in 0..<20 {
            gate.setUrgent(true)
            gate.use { _ in }
            let before = background.startCount
            for _ in 0..<20 { gate.use { _ in } ; Thread.sleep(forTimeInterval: 0.0002) }
            intrusions += background.startCount - before
            gate.setUrgent(false)
            Thread.sleep(forTimeInterval: 0.003)
        }
        #expect(intrusions == 0)
        #expect(background.startCount > 1)
        background.stop()
        #expect(background.finished.wait(timeout: .now() + 30) == .success)
    }

    @Test("キーの処理の中で裏の計算を待つあいだは，裏が変換器を使える")
    func waitingLetsBackgroundRun() {
        let gate = ConverterGate(KanaKanjiConverter.withDefaultDictionary())
        let done = DispatchSemaphore(value: 0)
        var result = DispatchTimeoutResult.timedOut
        gate.setUrgent(true)
        Thread.detachNewThread {
            _ = gate.infer { _ in }
            done.signal()
        }
        gate.waitForBackground { result = done.wait(timeout: .now() + 30) }
        gate.setUrgent(false)
        #expect(result == .success)
    }
}
