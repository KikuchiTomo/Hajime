#if os(Windows)
import CWindowsControl
import Foundation
import HajimeDomain

/// コマンド(hajime-ime)から，前に出ているアプリの入力欄の入力モードを変える(R-40)．
/// エンジンからアプリの中の DLL に頼む口は無いので，OS の入力モードを直接変える．変わったことは DLL がエンジンに知らせる
public enum ForegroundInputMode {
    /// 頼めなければ false
    public static func select(_ mode: InputMode, timeout: TimeInterval) -> Bool {
        hajime_control_select_mode(mode == .japanese, UInt32(timeout * 1000))
    }
}
#endif
