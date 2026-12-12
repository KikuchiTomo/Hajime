/// 固有名詞の種類(辞書の品詞)
public enum NameKind: String, Sendable, Equatable, Hashable {
    case person
    case place
    case organization
    /// 種類の分からない固有名詞
    case other

    /// 片方で覚えた表記を，もう片方に使ってよいか．「福嶋」(人名)を「福島県」(地名)に使わない．
    /// 種類の分からない固有名詞は，地名のほかと同じとみる(地名は「県」「市」が続いて，人名と同じ読みになることが多い)
    public func matches(_ other: NameKind) -> Bool {
        self == other || (self == .other && other != .place) || (other == .other && self != .place)
    }
}
