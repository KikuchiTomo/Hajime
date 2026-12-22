/// AI モデルが使える状態か(設定の「情報」に出す)
public enum LanguageModelStatus: String, Sendable, Equatable, CaseIterable {
    /// 使える(要るときに読むので，まだ読んでいないことがある)
    case available
    /// 設定で使わないことにしている
    case unused
    /// ファイルが無いか，確かめた結果が合わない
    case missing
    /// ファイルはあるが，読めなかった(しばらくして読み直す)
    case failed
}

/// 変換に使うモデル(main)と，合議の相手のモデル(second)の状態
public struct LanguageModelStatuses: Sendable, Equatable {
    public var main: LanguageModelStatus
    public var second: LanguageModelStatus

    public init(main: LanguageModelStatus, second: LanguageModelStatus) {
        self.main = main
        self.second = second
    }
}
