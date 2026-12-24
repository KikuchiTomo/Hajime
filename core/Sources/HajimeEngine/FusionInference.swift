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
            /// メインのモデルの変換で，文全体の候補を集める(AI を使わずに第 1 候補を決めた読みの，2 番目から後ろに使う)
            case converting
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

    /// 終わるまで待つ
    func wait() {
        guard output == nil else { return }
        done.wait()
    }
}

/// jinen を裏のスレッドに渡すための入れ物．推論は合議のスレッド(AzooKeyConverterEngine.fusionQueue)だけで行う
struct FusionModel: @unchecked Sendable {
    let jinen: ExperimentalJinen
}

/// jinen を読む仕事．run を呼んだスレッドで 1 度だけ読み，ほかから呼んだときは読み終わるまで待つ
final class JinenLoad: @unchecked Sendable {
    let variant: JinenModel.Variant
    private let url: URL
    private let load: @Sendable (URL) throws -> ExperimentalJinen
    /// 読んでいるあいだ持つ鍵
    private let running = NSLock()
    /// stored だけを守る鍵(isFinished を待たせないため，running と分ける)
    private let lock = NSLock()
    private var stored: Result<FusionModel, any Error>?

    init(variant: JinenModel.Variant, url: URL, load: @escaping @Sendable (URL) throws -> ExperimentalJinen) {
        self.variant = variant
        self.url = url
        self.load = load
    }

    var isFinished: Bool { lock.withLock { stored != nil } }

    func run() { _ = finished() }

    /// 読んだモデル．まだなら読み終わるまで待つ
    func result() throws -> FusionModel { try finished().get() }

    private func finished() -> Result<FusionModel, any Error> {
        running.withLock {
            if let stored = lock.withLock({ stored }) { return stored }
            let made = Result { FusionModel(jinen: try load(url)) }
            lock.withLock { stored = made }
            return made
        }
    }
}
