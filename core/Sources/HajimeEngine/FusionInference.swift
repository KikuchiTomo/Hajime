import Foundation
import KanaKanjiConverterModule

/// 合議の推論 1 回を裏のスレッドで動かし，結果を受け取る入れ物．
/// 推論は 1 回で数十ミリ秒かかることがあり，メインスレッドで動かすと次のキーを待たせる
final class FusionInference: @unchecked Sendable {
    /// どの合議の，どの推論か．同じものを頼み直したときに，動いている推論の結果を受け取るのに使う
    struct Key: Equatable {
        enum Kind: Equatable {
            /// 別のモデルの変換を進める(何歩目か)
            case generating(step: Int)
            /// 言語モデルを使わない変換で，文全体の候補を集める
            case searching
            /// メインのモデル・別のモデルの採点
            case scoringMain([String])
            case scoringOther([String])
            /// 分岐図の文節の候補の採点(合議の番号は使わない．問いを文字にしたもの)
            case scoringSegment(String)
        }

        /// 合議の番号(読みや左の文脈が替わると別の番号になる)
        var job: Int
        var kind: Kind
    }

    enum Output {
        case progress(ExperimentalJinen.ConversionProgress)
        case scores([Double?])
        /// 文全体の候補と，学習した重みで求めた候補ごとの点数
        case candidates([KanaKanjiConverterModule.Candidate], learned: LearnedScores)
        /// キーの処理に変換器を譲るため，途中でやめた．結果は無い
        case interrupted
    }

    let key: Key
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var stored: Output?

    init(key: Key) {
        self.key = key
    }

    var output: Output? { lock.withLock { stored } }

    func finish(_ output: Output) {
        lock.withLock { stored = output }
        done.signal()
    }

    /// 終わるまで待つ．deadline を過ぎたら待つのをやめて false を返す(推論は裏で続く)
    @discardableResult
    func wait(until deadline: ContinuousClock.Instant? = nil) -> Bool {
        guard output == nil else { return true }
        guard let deadline else {
            done.wait()
            return true
        }
        return done.wait(until: deadline)
    }
}

extension DispatchSemaphore {
    /// signal を待つ．deadline を過ぎたら false
    func wait(until deadline: ContinuousClock.Instant) -> Bool {
        let rest = max(.zero, ContinuousClock.now.duration(to: deadline))
        return wait(timeout: .now() + rest / .seconds(1)) == .success
    }
}

/// jinen を裏のスレッドに渡すための入れ物．推論は合議のスレッド(AzooKeyConverterEngine.fusionQueue)だけで行う
struct FusionModel: @unchecked Sendable {
    let jinen: ExperimentalJinen
}
