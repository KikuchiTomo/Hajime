#if os(Windows)
import CWindowsProcess
import Foundation

/// Windows で，動いているエンジンに終わるように頼む口．
///
/// ウィンドウを持たないプロセスには，終わるように頼む決まった方法が無く，taskkill /F で終わらせると，まだ書いていない学習を失う．
/// 名前付きのイベントで頼み，エンジンは学習と記録を書き出してから終わる．頼む側(インストーラー)は，時間のうちに終わらなければ強制で終わらせる
public enum ExitRequest {
    public enum Outcome: Int32 {
        case finished = 0
        case timedOut = 1
        /// 動いていないか，頼みを受けない古い版
        case notRunning = 2
    }

    /// 頼まれたら handler を呼ぶ(専用のスレッドで呼ぶ)
    public static func listen(_ handler: @escaping @Sendable () -> Void) {
        Thread.detachNewThread {
            guard hajime_exit_request_wait() else { return }
            handler()
            // エンジンが生きている印はこのスレッドが持つので，プロセスが終わるまで残る
            while true { Thread.sleep(forTimeInterval: 60) }
        }
    }

    /// 動いているエンジンに頼み，終わるまで seconds だけ待つ
    public static func send(waiting seconds: Double) -> Outcome {
        Outcome(rawValue: Int32(bitPattern: hajime_exit_request_send(UInt32(seconds * 1000)))) ?? .notRunning
    }

    /// 静的な変数を片づけずに，すぐ終える
    public static func exitNow() { hajime_exit_now() }
}
#endif
