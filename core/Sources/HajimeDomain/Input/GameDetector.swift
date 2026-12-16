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
        /// 実行ファイルの名前とウィンドウのクラス名の組が，既知のゲームと同じ
        case knownWindow
        /// 前面のウィンドウが排他のフルスクリーン(Direct3D)で動いている．フルスクリーンで動くのはほぼゲームだけで，
        /// ボーダーレスのウィンドウ・動画・プレゼンは含まれない(Windows が別の状態にする)
        case exclusiveFullScreen
    }

    /// 実行ファイルの名前だけでは決まらないゲームの，実行ファイルの名前とウィンドウのクラス名の組
    /// (javaw.exe はゲームでない Java のアプリも動かすので，名前だけで見分けると，ふつうのアプリまで英数にしてしまう)
    public struct KnownWindow: Sendable, Hashable {
        public let application: String
        public let windowClass: String

        public init(application: String, windowClass: String) {
            self.application = application
            self.windowClass = windowClass
        }

        /// 大文字と小文字を区別せずに比べるための形(Windows のファイル名とクラス名はどちらも区別しない)
        fileprivate var lowercased: KnownWindow {
            KnownWindow(application: application.lowercased(), windowClass: windowClass.lowercased())
        }
    }

    /// 既知のゲームの識別子(Windows は実行ファイルの名前)．小文字で持つ
    private let knownApplications: Set<String>
    private let knownWindows: Set<KnownWindow>

    public init(knownApplications: [String] = DefaultSettings.knownGameApplications, knownWindows: [KnownWindow] = DefaultSettings.knownGameWindows) {
        self.knownApplications = Set(knownApplications.map { $0.lowercased() })
        self.knownWindows = Set(knownWindows.map(\.lowercased))
    }

    /// ゲームと見分けた理由．ゲームと見分けなければ nil．大文字と小文字は区別しない．
    /// windowClass は入力先のウィンドウのクラス名，exclusiveFullScreen は排他のフルスクリーンかどうか．
    /// 知らせない入力先(macOS・Linux・古い DLL)では nil にし，実行ファイルの名前だけで見分ける
    public func reason(forApplication identifier: String?, windowClass: String? = nil, exclusiveFullScreen: Bool? = nil) -> Reason? {
        let identifier = identifier?.lowercased()
        if let identifier, knownApplications.contains(identifier) { return .knownApplication }
        if let identifier, let windowClass, knownWindows.contains(KnownWindow(application: identifier, windowClass: windowClass).lowercased) {
            return .knownWindow
        }
        return exclusiveFullScreen == true ? .exclusiveFullScreen : nil
    }
}
