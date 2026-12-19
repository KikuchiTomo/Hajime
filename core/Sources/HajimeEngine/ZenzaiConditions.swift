/// Zenzai(v3 のモデル)に変換の条件として渡すタグ．モデルは「プロフィール・話題・文体・好み」を文の前に付けた形で学習されている．
/// 各タグはモデル側で後ろから 25 字に切られる．空のタグは渡さないので，すべて空なら何も渡さないときと同じ結果になる
public struct ZenzaiConditions: Sendable, Equatable {
    public var profile: String?
    public var topic: String?
    public var style: String?
    public var preference: String?

    public init(profile: String? = nil, topic: String? = nil, style: String? = nil, preference: String? = nil) {
        self.profile = profile
        self.topic = topic
        self.style = style
        self.preference = preference
    }

    public var isEmpty: Bool { [profile, topic, style, preference].allSatisfy { $0?.isEmpty ?? true } }
}
