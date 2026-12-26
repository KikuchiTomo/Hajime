/// 仲裁役: 古典エンジン(AI を使わない変換)の読み全体の上位の候補を，迷ったときだけ別のモデル(nihongoKit)の点数で選び直す規則．
///
/// - 候補は，古典エンジンが返した順の，読み全体の候補(同じ表記は 1 つ)の上から candidateCount 個
/// - 古典エンジンの点数は，上から順に下がるようにそろえてから使う(s_j = min(s_0, …, s_j))
/// - 選び直すのは，読みが minimumReadingLength 字以上で，そろえた点数の 1 番と 2 番の差が scoreGap より小さいときだけ
/// - 選ぶ候補は argmax_j (s_j + w × LM_j)．LM_j は log P(表記, 出力の終わり | 読み, 左の文脈)．w は，読みが shortReadingLength 字より短ければ
///   shortReadingWeight，それ以外は modelWeight
/// - generates なら，モデルが読みに沿って作った文(上位の候補に無いもの)も 1 つ比べる．その古典の点は，辞書で表記を読みにそろえた道の点(aligned)の
///   差から決め(generatedScore)，generationPenalty を足す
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
    /// 読みがこの字数より短いときは，モデルの対数確率に shortReadingWeight をかける(0 なら分けない)
    public var shortReadingLength: Int
    /// 短い読み(shortReadingLength 字より短い)で，モデルの対数確率にかける重み
    public var shortReadingWeight: Double
    /// モデルが読みに沿って作った文も比べるか
    public var generates: Bool
    /// モデルが作った文の古典の点に足す点(罰)
    public var generationPenalty: Double
    /// 文を作るのは，選び直す読みのうち，そろえた点数の 1 番と 2 番の差がこれより小さく，読みが generationMinimumReadingLength 字以上のときだけ
    public var generationScoreGap: Double
    public var generationMinimumReadingLength: Int

    public init(minimumReadingLength: Int, scoreGap: Double, candidateCount: Int, modelWeight: Double, shortReadingLength: Int,
                shortReadingWeight: Double, generates: Bool, generationPenalty: Double, generationScoreGap: Double, generationMinimumReadingLength: Int) {
        self.minimumReadingLength = minimumReadingLength
        self.scoreGap = scoreGap
        self.candidateCount = candidateCount
        self.modelWeight = modelWeight
        self.shortReadingLength = shortReadingLength
        self.shortReadingWeight = shortReadingWeight
        self.generates = generates
        self.generationPenalty = generationPenalty
        self.generationScoreGap = generationScoreGap
        self.generationMinimumReadingLength = generationMinimumReadingLength
    }

    /// 選び直す読みで，モデルに文も作らせるか．scores は古典エンジンの点数(上から順．そろえる前)
    public func generates(readingLength: Int, scores: [Double]) -> Bool {
        let ordered = Self.monotone(Array(scores.prefix(candidateCount)))
        guard generates, calls(readingLength: readingLength, scores: scores), readingLength >= generationMinimumReadingLength else { return false }
        return ordered[0] - ordered[1] < generationScoreGap
    }

    /// モデルが作った文の古典の点(罰を足す前)．古典の 1 位の点 + (作った文のそろえた道の点 − 1 位のそろえた道の点)．
    /// どちらかを読みにそろえられなければ nil(足さない)
    public static func generatedScore(topScore: Double, topAligned: Double?, aligned: Double?) -> Double? {
        guard let topAligned, let aligned, topAligned.isFinite, aligned.isFinite else { return nil }
        return topScore + (aligned - topAligned)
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

    /// その読みの字数で，モデルの対数確率にかける重み
    public func weight(readingLength: Int) -> Double {
        readingLength < shortReadingLength ? shortReadingWeight : modelWeight
    }

    /// 選ぶ候補の番号．番号は，古典の候補(scores の上から candidateCount 個)のあとに，モデルが作った文(generatedScores の順)を続けたもの．
    /// readingLength は読みの字数(重みを決める)，scores は古典エンジンの点数(そろえる前)，generatedScores はモデルが作った文の古典の点(罰を足す前)，
    /// logProbabilities は同じ並びのモデルの対数確率．
    /// 採点できなかった候補(nil か，数でないもの)は選ばない．1 番を採点できなかったときは，比べる基準が無いので 1 番のまま(0)
    public func choice(readingLength: Int, scores: [Double], generatedScores: [Double] = [], logProbabilities: [Double?]) -> Int {
        let ordered = Self.monotone(Array(scores.prefix(candidateCount))) + generatedScores.map { $0 + generationPenalty }
        let weight = weight(readingLength: readingLength)
        func total(_ index: Int) -> Double? {
            guard logProbabilities.indices.contains(index), let value = logProbabilities[index], value.isFinite else { return nil }
            let sum = ordered[index] + weight * value
            return sum.isFinite ? sum : nil
        }
        guard !scores.isEmpty, var best = total(0) else { return 0 }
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
