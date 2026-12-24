import Foundation

/// 合議で，メインのモデル(Zenzai)とは別に使う，かな漢字変換の AI モデルの口．
///
/// モデルを足すときは，この口を満たす型を 1 つ書き，ファイルの情報(ConversionModelSlot.File)と，点数の重み(DefaultSettings)を足す．
/// 合議の手順(AzooKeyConverterSession・CombinedSelectionJob)と，読み込みと解放(ConversionModelSlot)は，モデルの種類を知らない．
/// 1 つのインスタンスは，合議のスレッド(AzooKeyConverterEngine.fusionQueue)だけから使う
public protocol ConversionModel: AnyObject {
    /// 読みの変換を始める．始められなければ nil
    /// - Parameter draft: 出力の見込み．まとめて確かめて速くするために使ってよい．出力は変えない
    func beginConversion(reading: String, leftContext: String, draft: String?) -> ModelConversion?
    /// 変換を 1 歩進める．1 歩は推論 1 回くらいにする(途中でやめられるように)
    func advance(_ conversion: inout ModelConversion)
    /// 表記ごとの log P(表記, 出力の終わり | 読み, 文脈)．採点できない表記は nil
    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]
    /// 左の文脈を前もって読む．次の変換を速くするためのもので，結果は変えない
    func preload(leftContext: String, shouldStop: () -> Bool)
}

/// 途中まで進めた変換
public struct ModelConversion: Sendable {
    public enum State: Sendable, Equatable {
        case running
        /// 出し終えた表記．使える表記にならなかったときは nil
        case finished(String?)
        /// 推論に失敗した
        case failed
    }

    public var state: State
    /// モデルが自分で使う途中の値
    public var progress: any Sendable

    public init(state: State = .running, progress: any Sendable) {
        self.state = state
        self.progress = progress
    }
}

extension ConversionModel {
    /// 終わるまで進めて，表記を返す
    func convert(reading: String, leftContext: String) -> String? {
        guard var conversion = beginConversion(reading: reading, leftContext: leftContext, draft: nil) else { return nil }
        while conversion.state == .running { advance(&conversion) }
        guard case .finished(let text) = conversion.state else { return nil }
        return text
    }
}

/// モデルを裏のスレッドに渡すための入れ物．推論は合議のスレッドだけで行う
struct ConversionModelBox: @unchecked Sendable {
    let model: any ConversionModel
}
