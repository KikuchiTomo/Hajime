/// 合議(別のモデルでも読み全体を変換し，今の第 1 候補と比べる．ADR 0016 の案 2)の結果の種類．
///
/// 打鍵が止まったあとの読み直しが，別のモデルの文を推論し直さずに受け取るために使う
public enum FusionOutcome: Sendable, Equatable {
    /// 別のモデルの表記が今の第 1 候補と同じだった
    case agreed
    /// 別のモデルの表記が違った．challenger は読みにそろえた別のモデルの候補，current は比べた第 1 候補．
    /// adopted なら challenger を第 1 候補にした．margin は 2 つのモデルの点数の重み付きの和の差(challenger − current)．採点できなければ nil
    case differs(challenger: Candidate, current: Candidate, adopted: Bool, margin: Double?)
    /// 別のモデルの表記を読みにそろえられなかった
    case unaligned
    /// 別のモデルが変換できなかった
    case failed
}

extension FusionOutcome: CustomStringConvertible, CustomDebugStringConvertible {
    // 候補の文字列は入力内容そのものなので，ログには種類だけを出す
    public var description: String {
        switch self {
        case .agreed: "FusionOutcome.agreed"
        case .differs(_, _, let adopted, _): "FusionOutcome.differs(adopted: \(adopted))"
        case .unaligned: "FusionOutcome.unaligned"
        case .failed: "FusionOutcome.failed"
        }
    }

    public var debugDescription: String { description }
}
