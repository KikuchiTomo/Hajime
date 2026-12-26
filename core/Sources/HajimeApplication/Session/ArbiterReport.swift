/// 仲裁役(CandidateArbiter)で比べた候補と点数(評価の道具用)．モデルを学習した側が，決まりの値を開発用の文で選ぶために書き出す
public struct ArbiterReport: Sendable, Equatable {
    /// 比べた候補 1 つ
    public struct Scored: Sendable, Equatable {
        public var text: String
        /// 古典の点．古典の上位の候補は上から下がるようにそろえた点，モデルが作った文は罰を足す前の点
        public var score: Double
        /// モデルの対数確率．採点しなかったか，採点できなければ nil
        public var model: Double?

        public init(text: String, score: Double, model: Double?) {
            self.text = text
            self.score = score
            self.model = model
        }
    }

    /// 選び直す条件に当たったか
    public var called: Bool
    /// 古典の上位の候補(上から)
    public var listed: [Scored]
    /// モデルに文を作らせたか
    public var generationTried: Bool
    /// モデルが作った文の表記(古典の上位の候補と同じ表記でも入れる)．作らなかったか，作れなければ nil
    public var generatedText: String?
    /// 比べた，モデルが作った文．作らなかったか，古典の上位の候補と同じ表記か，読みにそろえられなければ nil
    public var generated: Scored?
    /// 選んだ候補の番号(古典の上位の候補のあとに，作った文を続けた番号)．選び直さなければ 0
    public var choice: Int

    public init(called: Bool, listed: [Scored], generationTried: Bool = false, generatedText: String? = nil, generated: Scored? = nil, choice: Int = 0) {
        self.called = called
        self.listed = listed
        self.generationTried = generationTried
        self.generatedText = generatedText
        self.generated = generated
        self.choice = choice
    }
}

extension ArbiterReport: CustomStringConvertible, CustomDebugStringConvertible {
    // 表記は入力内容そのものなので，ログには数だけを出す
    public var description: String { "ArbiterReport(called: \(called), listed: \(listed.count), generated: \(generated != nil), choice: \(choice))" }
    public var debugDescription: String { description }
}

/// 仲裁役で比べた候補と点数を出せるもの(評価の道具が，変換のセッションから取り出す)
@MainActor
public protocol ArbiterReporting: AnyObject {
    /// 読みの最後の仲裁役の記録．記録していないか，仲裁役を通っていなければ nil
    func arbiterReport(for reading: String) -> ArbiterReport?
}
