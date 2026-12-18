import Foundation
import HajimeDomain

/// 辞書の索引(ReadingIndex)から予測を出す条件．既定は DefaultSettings(開発用の文で決めた値)．評価の道具が替えて試す
public struct PredictionTuning: Sendable, Equatable {
    /// 索引から予測を出すか
    public var usesIndex: Bool
    /// 予測する読みの始まりから数えて，これ以上打ったときから出す(文字数)
    public var minimumPrefix: Int
    /// 読みの始まりごとに，索引から取る語の数
    public var count: Int
    /// 予測する読みの始まりにする，第 1 候補の語の数(後ろから)
    public var lookbackWords: Int
    /// 補う読み 1 文字あたりに引く点
    public var lengthPenalty: Double
    /// これより順位の点が低い語は出さない
    public var minimumScore: Double

    public init(usesIndex: Bool, minimumPrefix: Int, count: Int, lookbackWords: Int, lengthPenalty: Double, minimumScore: Double) {
        self.usesIndex = usesIndex
        self.minimumPrefix = minimumPrefix
        self.count = count
        self.lookbackWords = lookbackWords
        self.lengthPenalty = lengthPenalty
        self.minimumScore = minimumScore
    }

    public static let standard = PredictionTuning(
        usesIndex: true, minimumPrefix: DefaultSettings.predictionIndexMinimumPrefix, count: DefaultSettings.predictionIndexCount,
        lookbackWords: DefaultSettings.predictionIndexLookbackWords, lengthPenalty: DefaultSettings.predictionIndexLengthPenalty,
        minimumScore: DefaultSettings.predictionIndexMinimumScore)
}

/// 予測 1 件の求め方(評価の道具が，条件を決めるために見る)
public struct PredictionTraceEntry: Sendable, Equatable {
    public enum Source: String, Sendable { case engine, index }

    public var text: String
    /// 並べるのに使った値
    public var value: Double
    public var source: Source
    public var isLearned: Bool
    /// 索引から引いたとき，読みの始まりから打った文字数
    public var prefixCount: Int
    /// 索引から引いたとき，その語だけの順位の点
    public var wordScore: Double?
}

/// 予測の候補ごとの求め方を返せる変換(評価の道具だけが使う)
@MainActor public protocol PredictionTracing: AnyObject {
    /// 条件(tuning)で求めた予測を，求め方つきで返す．覚えはしない
    func predictionTrace(for reading: String, tuning: PredictionTuning) -> [PredictionTraceEntry]
}
