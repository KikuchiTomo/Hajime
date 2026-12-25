/// 入力モードの入力ソースの ID．Info.plist の ComponentInputModeDict の TISInputSourceID と合わせる．
/// アプリと，アプリに入れるコマンド(HajimeCommand)の両方でビルドする
enum InputModeID {
    static func japanese(of bundleIdentifier: String) -> String { bundleIdentifier + ".Japanese" }
    static func direct(of bundleIdentifier: String) -> String { bundleIdentifier + ".Roman" }
}
