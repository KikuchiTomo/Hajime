/// 入力先のアプリがゲームかを見分ける．
///
/// ゲームの多くは入力欄の無いあいだも IME を切らないので，日本語のモードのままだと移動のキー(WASD など)を IME が受け取ってしまう．
/// ゲームと見分けたアプリでは，入力先を移したときに英数のモードにする(Settings.modeProfile)．
/// 見分けるのは設定(Settings.autoDirectModeInGames)がオンのときだけで，除外設定に決まりのあるアプリでは使わない．
/// 誤って見分けても，利用者は半角/全角などのキーで日本語のモードにできる
public struct GameDetector: Sendable, Equatable {
    /// ゲームと見分けた理由
    public enum Reason: Sendable, Equatable {
        /// 既知のゲームの実行ファイルの名前と同じ
        case knownApplication
    }

    /// 既知のゲームの識別子(Windows は実行ファイルの名前)．小文字で持つ
    private let knownApplications: Set<String>

    public init(knownApplications: [String] = DefaultSettings.knownGameApplications) {
        self.knownApplications = Set(knownApplications.map { $0.lowercased() })
    }

    /// ゲームと見分けた理由．ゲームと見分けなければ nil．大文字と小文字は区別しない
    public func reason(forApplication identifier: String?) -> Reason? {
        guard let identifier = identifier?.lowercased() else { return nil }
        return knownApplications.contains(identifier) ? .knownApplication : nil
    }
}
