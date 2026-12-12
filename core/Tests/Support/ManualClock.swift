import Foundation

/// 一度だけ開く印．開くまで待てる．「終わった」「始まった」を，時間を決めて待つ代わりに知らせで待つのに使う
public final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let flag = Flag()

    public init() {
        (stream, signal) = AsyncStream<Void>.makeStream()
    }

    public var isOpen: Bool { flag.value }

    public func open() {
        flag.set()
        signal.finish()
    }

    /// 開くまで待つ．もう開いていればすぐ返る．待っているタスクが取り消されたときも返る
    public func wait() async {
        for await _ in stream {}
    }

    /// どのスレッドからも読み書きする値(macOS 14 で動かすので Mutex の代わりに NSLock で守る)
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false

        var value: Bool { lock.withLock { isSet } }
        func set() { lock.withLock { isSet = true } }
    }
}

/// 手で進める時計．advance で進めるまで，sleep は何秒たっても終わらない．
/// どのスレッドからも使うので NSLock で守る(macOS 14 で動かすので Mutex は使えない)
public final class ManualClock: Clock, @unchecked Sendable {
    public struct Instant: InstantProtocol {
        var offset: Duration

        public func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        public func duration(to other: Instant) -> Duration { other.offset - offset }
        public static func < (left: Instant, right: Instant) -> Bool { left.offset < right.offset }
    }

    private let lock = NSLock()
    private var time = Instant(offset: .zero)
    private var sleepers: [(deadline: Instant, gate: Gate)] = []
    private let firstSleeper = Gate()

    public init() {}

    public var now: Instant { lock.withLock { time } }
    public var minimumResolution: Duration { .zero }

    public func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        let gate = Gate()
        lock.withLock {
            if deadline <= time {
                gate.open()
            } else {
                sleepers.append((deadline, gate))
            }
        }
        firstSleeper.open()
        await gate.wait()
        try Task.checkCancellation()
    }

    /// 時計を進め，時刻になった sleep を終わらせる
    public func advance(by duration: Duration) {
        let due = lock.withLock {
            time = time.advanced(by: duration)
            let due = sleepers.filter { $0.deadline <= time }
            sleepers.removeAll { $0.deadline <= time }
            return due
        }
        for sleeper in due { sleeper.gate.open() }
    }

    /// 誰かが sleep を始めるまで待つ(始める前に進めると，そのあとの sleep は進めた時刻から数える)
    public func waitForSleeper() async {
        await firstSleeper.wait()
    }
}
