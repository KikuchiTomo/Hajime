/// 利用者が設定の画面から追加する，大きいかな漢字変換の辞書(追加の語彙)の版．
///
/// 同梱の辞書の語をすべて含むので，入れたあとは同梱の辞書の代わりに使う．配布物は大きいのでアプリには入れない．
/// 外から来るファイルなので，配布物と，展開した辞書のファイルの一覧(SHA256SUMS)の SHA-256 をここに書き，どちらも一致したものだけを使う
/// (docs/dev/SECURITY-MODEL.md)．版を変えるときは，hajime-dictionary の配布物から 3 つの値を写す
public struct ExtraVocabularyRelease: Sendable, Equatable {
    public var version: String
    /// 同梱の辞書より多い語の数．設定の画面に出す
    public var wordCount: Int
    /// 配布物(tar.gz)の大きさ(バイト)と SHA-256
    public var archiveBytes: Int
    public var archiveSHA256: String
    /// 展開した辞書の SHA256SUMS の SHA-256
    public var manifestSHA256: String

    public init(version: String, wordCount: Int, archiveBytes: Int, archiveSHA256: String, manifestSHA256: String) {
        self.version = version
        self.wordCount = wordCount
        self.archiveBytes = archiveBytes
        self.archiveSHA256 = archiveSHA256
        self.manifestSHA256 = manifestSHA256
    }

    /// 配布物を展開してできるディレクトリの名前
    public var directoryName: String { "hajime-dictionary-\(version)" }
    /// 配布物のファイルの名前．設定の画面で，選ぶファイルとして案内する
    public var archiveFileName: String { "\(directoryName).tar.gz" }
    /// 入れる場所の名前．版が変われば別の場所になり，使っている途中の辞書を書き換えない
    public var identifier: String { String(manifestSHA256.prefix(16)) }
}

/// 追加の語彙の状態．設定の画面に出す
public struct ExtraVocabularyStatus: Sendable, Equatable {
    public enum State: String, Sendable, Equatable, CaseIterable {
        case notInstalled
        /// 変換に使っている
        case inUse
        /// 入れてあり，次に起動したときから使う
        case startsNextTime
        /// 使っているが，次に起動したときに消す
        case endsNextTime
        /// 入れてあるが，確かめた結果が合わなかったので，同梱の辞書を使っている
        case rejected
    }

    public var state: State
    public var release: ExtraVocabularyRelease

    public init(state: State, release: ExtraVocabularyRelease) {
        self.state = state
        self.release = release
    }
}
