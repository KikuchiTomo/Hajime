import Foundation
@testable import HajimeIPC
import Testing

@Suite("エンジンがどこまで計算したかの答え", .serialized)
struct EngineProgressTests {
    /// OS の時計の刻み(約 16 ミリ秒)より短く動いては休むのをくり返す(CPU が足りないときのエンジンと同じ動き方)
    private static func workInSlices(count: Int) {
        for _ in 0..<count {
            // 混んだ機械でも同じだけ計算するように，実際の時間ではなく，使った CPU の量で数える
            let start = EngineProgress.usedByThread()
            while EngineProgress.usedByThread() &- start < EngineProgress.unit {}
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    /// いま動いているスレッドで尋ねる．await のあとは別のスレッドに移ることがあるので，差し引く量は，尋ねるたびに同じスレッドで測る
    private static func ask() -> UInt32 {
        var answered = EngineProgress.usedByThread()
        return EngineProgress.answer(answered: &answered)
    }

    @Test("細切れに動いていても，計算すれば増える")
    func growsWhileWorkingInSlices() async {
        let before = Self.ask()
        await withCheckedContinuation { continuation in
            Thread {
                Self.workInSlices(count: 100)
                continuation.resume()
            }.start()
        }
        // 1 回に 1 単位ずつ計算した
        #expect(Self.ask() >= before &+ 99)
    }

    @Test("答えた量は減らない")
    func neverDecreases() {
        var answered = EngineProgress.usedByThread()
        var last = EngineProgress.answer(answered: &answered)
        for _ in 0..<200 {
            let next = EngineProgress.answer(answered: &answered)
            #expect(next >= last)
            last = next
        }
    }
}
