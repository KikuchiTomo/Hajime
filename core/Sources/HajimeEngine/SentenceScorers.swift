// azooKey の fork を組み込むときだけ(Package.swift の trait AzooKey)
#if AzooKey
import HajimeApplication
import HajimeDomain
import KanaKanjiConverterModuleWithDefaultDictionary

// 「文と読みを渡すと対数確率が返る口」(SentenceScoring)の，変換器を通す実装．
// 合議で候補を選ぶ処理(CombinedSelectionJob)はこの口だけを使うので，モデルの呼び方を替えるときは，ここに別の実装を足して差し替える

/// メインのモデル(Zenzai)．変換器の検証木の採点(候補をまとめて 1 回の推論で採点する)を使う
@MainActor
final class ZenzaiSentenceScorer: SentenceScoring {
    private unowned let session: AzooKeyConverterSession
    let scoresTogether = true

    init(session: AzooKeyConverterSession) {
        self.session = session
    }

    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]? {
        session.zenzaiLogProbabilities(of: texts, reading: reading, leftContext: leftContext)
    }
}

/// 別のモデル(ConversionModel)
@MainActor
final class ConversionModelScorer: SentenceScoring {
    private unowned let session: AzooKeyConverterSession
    private let model: any ConversionModel
    /// 表記ごとに推論するので，1 つずつ渡してもらう
    let scoresTogether = false

    init(session: AzooKeyConverterSession, other model: any ConversionModel) {
        self.session = session
        self.model = model
    }

    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]? {
        session.otherLogProbabilities(of: texts, other: model, reading: reading, leftContext: leftContext)
    }
}

extension AzooKeyConverterSession: CombinedSelectionReporting {}
extension AzooKeyConverterSession: ArbiterReporting {}
#endif
