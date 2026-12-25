/// 仲裁役: 古典エンジン(AI を使わない変換)の読み全体の上位の候補を，迷ったときだけ別のモデル(nihongoKit)の点数で選び直す規則．
///
/// - 候補は，古典エンジンが返した順の，読み全体の候補(同じ表記は 1 つ)の上から candidateCount 個
/// - 古典エンジンの点数は，上から順に下がるようにそろえてから使う(s_j = min(s_0, …, s_j))
/// - 選び直すのは，読みが minimumReadingLength 字以上で，そろえた点数の 1 番と 2 番の差が scoreGap より小さいときだけ
/// - 選ぶ候補は argmax_j (s_j + modelWeight × LM_j)．LM_j は log P(表記, 出力の終わり | 読み, 左の文脈)
///
/// 点数の求め方を知らない値の計算だけを持つ．モデルの推論は呼ぶ側(HajimeEngine)が行う
public struct CandidateArbiter: Sendable, Equatable {
    /// 選び直す読みの字数の下限
    public var minimumReadingLength: Int
    /// そろえた点数の 1 番と 2 番の差が，これより小さいときだけ選び直す
    public var scoreGap: Double
    /// 比べる候補の数(上から)
    public var candidateCount: Int
    /// モデルの対数確率にかける重み
    public var modelWeight: Double

    public init(minimumReadingLength: Int, scoreGap: Double, candidateCount: Int, modelWeight: Double) {
        self.minimumReadingLength = minimumReadingLength
        self.scoreGap = scoreGap
        self.candidateCount = candidateCount
        self.modelWeight = modelWeight
    }

    /// 上から順に下がるようにそろえた点数(s_j = min(s_0, …, s_j))
    public static func monotone(_ scores: [Double]) -> [Double] {
        var lowest = Double.infinity
        return scores.map { score in
            lowest = min(lowest, score)
            return lowest
        }
    }

    /// 選び直すか．scores は古典エンジンの点数(上から順．そろえる前)．比べる候補が 2 つ以上なければ選び直さない
    public func calls(readingLength: Int, scores: [Double]) -> Bool {
        let ordered = Self.monotone(Array(scores.prefix(candidateCount)))
        guard readingLength >= minimumReadingLength, ordered.count >= 2 else { return false }
        return ordered[0] - ordered[1] < scoreGap
    }

    /// 選ぶ候補の番号(scores の並びで)．scores は古典エンジンの点数(そろえる前)，logProbabilities は候補ごとのモデルの対数確率．
    /// 採点できなかった候補(nil か，数でないもの)は選ばない．1 番を採点できなかったときは，比べる基準が無いので 1 番のまま(0)
    public func choice(scores: [Double], logProbabilities: [Double?]) -> Int {
        let ordered = Self.monotone(Array(scores.prefix(candidateCount)))
        func total(_ index: Int) -> Double? {
            guard logProbabilities.indices.contains(index), let value = logProbabilities[index], value.isFinite else { return nil }
            let sum = ordered[index] + modelWeight * value
            return sum.isFinite ? sum : nil
        }
        guard !ordered.isEmpty, var best = total(0) else { return 0 }
        var chosen = 0
        // 同じ点なら上の候補を残す
        for index in ordered.indices.dropFirst() {
            if let value = total(index), value > best {
                best = value
                chosen = index
            }
        }
        return chosen
    }
}
