import Dispatch
import Foundation
@testable import HajimeEngine
import Testing

@Suite("並べて進める仕事")
struct ConcurrentWorkTests {
    @Test("結果は渡した順に返す")
    func keepsOrder() {
        #expect(ConcurrentWork.map(Array(0..<100)) { $0 * 2 } == (0..<100).map { $0 * 2 })
        #expect(ConcurrentWork.mapJobs(Array(0..<6)) { $0 * 2 } == (0..<6).map { $0 * 2 })
        #expect(ConcurrentWork.mapJobs([Int]()) { $0 }.isEmpty)
    }

    /// 内側の 2 つの仕事が，互いに始まるのを待ち合わせる．1 つずつしか進まなければ待ち合わせに失敗する
    @Test("仕事の中でさらに並べても，内側が 1 つずつにならない", .enabled(if: ProcessInfo.processInfo.activeProcessorCount > 1))
    func nestedWorkStaysConcurrent() {
        let met = ConcurrentWork.mapJobs(Array(0..<6)) { job -> Bool in
            guard job == 0 else { return true }
            let arrivals = [DispatchSemaphore(value: 0), DispatchSemaphore(value: 0)]
            return ConcurrentWork.map([0, 1]) { index in
                arrivals[index].signal()
                return arrivals[1 - index].wait(timeout: .now() + 10) == .success
            }.allSatisfy { $0 }
        }
        #expect(met.allSatisfy { $0 })
    }
}
