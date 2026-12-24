import Foundation

/// macOS の更新用のアプリ(Hajime IME Updater)に頼むこと(R-19)．IME の本体が，更新用のアプリの URL スキームで渡す．
///
/// IME の本体はサンドボックスの中で動き，そこから渡した起動の引数と環境変数は OS が捨てる(macOS 15.8 で確かめた)．
/// 引数で渡していたあいだは，自動の確認が手動の確認と同じ動きになり，最新でも知らせが出ていた．URL は捨てられずに届く
public enum UpdaterRequest: String, Sendable, CaseIterable {
    /// 利用者が「更新を確認」を選んだ．最新のときも，失敗したときも知らせる
    case check
    /// 自動の確認．新しいバージョンがあるときだけ，通知で知らせる
    case autoCheck = "auto-check"
    /// 通知を選んだ．新しいバージョンがあれば更新するかを聞き，最新なら何も出さない
    case notice

    public func url(scheme: String) -> URL? { URL(string: scheme + ":" + rawValue) }

    public init?(_ url: URL, scheme: String) {
        guard url.scheme?.lowercased() == scheme.lowercased() else { return nil }
        self.init(rawValue: String(url.absoluteString.dropFirst(scheme.count + 1)))
    }

    /// Info.plist に書いた URL スキーム(CFBundleURLTypes の 1 つ目)
    public static func scheme(in information: [String: Any]?) -> String? {
        let types = information?["CFBundleURLTypes"] as? [[String: Any]]
        return (types?.first?["CFBundleURLSchemes"] as? [String])?.first
    }
}
