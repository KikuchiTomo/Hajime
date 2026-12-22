import AppKit
import Carbon

/// 日本語を打てる状態になっているか(OS の入力ソースに Hajime IME があるか)と，無いときに開くシステム設定．
///
/// ふつうはインストーラーが入力ソースに登録して有効にし(tools/macos/pkg/postinstall)，一覧から外れても補助のアプリが登録し直す
/// (InputSourceRegistration)．それでも無いのは，利用者がシステム設定で外したときなので，ここから勝手に戻さず，設定の場所だけを開く
@MainActor
struct OnboardingInputSource {
    enum State {
        /// 確かめられない(ビルドしたフォルダから動かしているときと，見本の画像を書き出すとき)．何も出さない
        case unknown
        case added
        /// 入力ソースに無いので，打てない
        case missing
    }

    let state: () -> State
    /// 入力ソースを足すシステム設定の画面を開く．開けなければ false
    let openSettings: () -> Bool

    static let unchecked = OnboardingInputSource(state: { .unknown }, openSettings: { false })

    /// この Mac の入力ソース．サンドボックスの中では，OS の一覧の自分用の写しを読む(InputSourceRegistration)ので，変わったことが遅れて分かることがある．
    /// そのため案内は一度だけにし，足されたことを確かめられなくても，ウィザードは終えられるようにする
    static func system(bundle: Bundle = .main) -> OnboardingInputSource {
        guard bundle.bundleURL.deletingLastPathComponent().lastPathComponent == "Input Methods", let identifier = bundle.bundleIdentifier else {
            return .unchecked
        }
        return OnboardingInputSource(state: {
            let filter = [kTISPropertyBundleID as String: identifier] as CFDictionary
            guard let enabled = TISCreateInputSourceList(filter, false)?.takeRetainedValue() else { return .unknown }
            return CFArrayGetCount(enabled) > 0 ? .added : .missing
        }, openSettings: {
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension").map(NSWorkspace.shared.open) ?? false
        })
    }
}
