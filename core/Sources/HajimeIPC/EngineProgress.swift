import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// エンジンがこれまでに計算した量．返事が遅いとき，入力側が「時間がかかっているだけか，止まっているか」を見分けるのに使う．
///
/// プロセスが使った CPU の量から，この問いに答えるために使った分を除いたもの．互いを待ち合って止まっていれば増えず，
/// 遅い PC でも計算していれば増える．終わらない繰り返しは，計算している場合と見分けられない．
/// 単位は OS によって違い，増えたかどうかだけに意味がある
enum EngineProgress {
    private static let lock = NSLock()
    /// 問いに答えるのに使った CPU の量
    nonisolated(unsafe) private static var spentOnAnswers: UInt64 = 0
    /// 前に答えた量．プロセスとスレッドの量を読む時刻のわずかなずれで，増えたり減ったりして見えないように，減らさない
    nonisolated(unsafe) private static var reported: UInt64 = 0

    /// 今の量．answered は，このスレッドが前に答え終えたか，ほかの要求を処理し終えたときの，スレッドの CPU の量．答えるたびに書き換える．
    /// 0 から始めると，それまでにスレッドが使った分が全部「答えるのに使った分」になり，計算が進んでいても，止まったように見える
    static func answer(answered: inout UInt64) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        let thread = usedByThread()
        spentOnAnswers &+= thread &- answered
        answered = thread
        let process = usedByProcess()
        reported = max(reported, process > spentOnAnswers ? process - spentOnAnswers : 0)
        return UInt32(truncatingIfNeeded: reported / unit)
    }

    #if os(Windows)
    /// 1,000 万周期(数ミリ秒)．小さすぎると，何もしていないエンジンでも，差し引ききれないわずかな分で増えて，止まったと分からない．
    /// 大きすぎると，とても遅い PC で計算していても増えない
    static let unit: UInt64 = 10_000_000

    // CPU の時間(GetProcessTimes)は，約 16 ミリ秒ごとの刻みのときに動いていた分しか増えない．CPU が足りず，細切れに動くエンジンでは，
    // 計算していても増えずに，止まったと見誤る．実際に使った周期の数なら，短く動いた分も数えられる
    static func usedByProcess() -> UInt64 {
        var cycles: ULONG64 = 0
        return QueryProcessCycleTime(GetCurrentProcess(), &cycles) ? cycles : 0
    }

    static func usedByThread() -> UInt64 {
        var cycles: ULONG64 = 0
        return QueryThreadCycleTime(GetCurrentThread(), &cycles) ? cycles : 0
    }
    #else
    /// 1 ミリ秒(CPU の時間のナノ秒で数える)
    static let unit: UInt64 = 1_000_000

    static func usedByProcess() -> UInt64 { nanoseconds(CLOCK_PROCESS_CPUTIME_ID) }

    static func usedByThread() -> UInt64 { nanoseconds(CLOCK_THREAD_CPUTIME_ID) }

    private static func nanoseconds(_ clock: clockid_t) -> UInt64 {
        var time = timespec()
        guard clock_gettime(clock, &time) == 0 else { return 0 }
        return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
    }
    #endif
}
