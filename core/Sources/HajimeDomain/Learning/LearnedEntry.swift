/// 学習した内容の一覧(設定の画面)の 1 行
public struct LearnedEntry: Sendable, Equatable, Hashable {
    public enum Kind: Sendable, Equatable, Hashable {
        /// 確定した語句．変換で上に出やすくなる
        case phrase
        /// 選び直した変換の記録(文脈学習．R-33)．rejected は，選び直す前に出ていた表記
        case correction(rejected: String)
    }

    public var kind: Kind
    /// 読み(ひらがな)
    public var reading: String
    /// 覚えた表記
    public var text: String
    /// 使った(選び直した)回数
    public var count: Int
    /// 最後に使った日(1970-01-01 からの日数)
    public var lastDay: Int

    public init(kind: Kind, reading: String, text: String, count: Int, lastDay: Int) {
        self.kind = kind
        self.reading = reading
        self.text = text
        self.count = count
        self.lastDay = lastDay
    }

    /// 同じものを指しているか(回数と日は，一覧を出したあとに変わることがあるので比べない)
    public func isSameItem(as other: LearnedEntry) -> Bool {
        kind == other.kind && reading == other.reading && text == other.text
    }
}

extension LearnedEntry: CustomStringConvertible, CustomDebugStringConvertible {
    // 読みと表記は入力した内容なので，ログには回数だけを出す
    public var description: String { "LearnedEntry(count: \(count))" }
    public var debugDescription: String { description }
}
