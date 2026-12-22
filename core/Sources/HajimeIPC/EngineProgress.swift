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
/// プロセスが使った CPU の時間から，この問いに答えるために使った分を除いたもの．互いを待ち合って止まっていれば増えず，
/// 遅い PC でも計算していれば増える．終わらない繰り返しは，計算している場合と見分けられない
enum EngineProgress {
    private static let lock = NSLock()
    /// 問いに答えるのに使った CPU の時間(ナノ秒)
    nonisolated(unsafe) private static var spentOnAnswers: UInt64 = 0

    /// 今の量(ミリ秒)．answered は，このスレッドが前に答え終えたときの，スレッドの CPU の時間．答えるたびに書き換える
    static func answer(answered: inout UInt64) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        let thread = threadNanoseconds()
        spentOnAnswers &+= thread &- answered
        answered = thread
        let process = processNanoseconds()
        return UInt32(truncatingIfNeeded: (process > spentOnAnswers ? process - spentOnAnswers : 0) / 1_000_000)
    }

    #if os(Windows)
    static func processNanoseconds() -> UInt64 {
        times { GetProcessTimes(GetCurrentProcess(), $0, $1, $2, $3) }
    }

    static func threadNanoseconds() -> UInt64 {
        times { GetThreadTimes(GetCurrentThread(), $0, $1, $2, $3) }
    }

    private static func times(_ read: (inout FILETIME, inout FILETIME, inout FILETIME, inout FILETIME) -> Bool) -> UInt64 {
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard read(&created, &exited, &kernel, &user) else { return 0 }
        // FILETIME は 100 ナノ秒単位
        return [kernel, user].reduce(0) { $0 + (UInt64($1.dwHighDateTime) << 32 | UInt64($1.dwLowDateTime)) * 100 }
    }
    #else
    static func processNanoseconds() -> UInt64 { nanoseconds(CLOCK_PROCESS_CPUTIME_ID) }

    static func threadNanoseconds() -> UInt64 { nanoseconds(CLOCK_THREAD_CPUTIME_ID) }

    private static func nanoseconds(_ clock: clockid_t) -> UInt64 {
        var time = timespec()
        guard clock_gettime(clock, &time) == 0 else { return 0 }
        return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
    }
    #endif
}
