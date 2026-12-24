/// 入れ直したことを見分ける印(R-39)．Windows と Linux の crates/settings/src/install_mark.rs と同じ規則．
///
/// 初期設定を済ませた印は，設定と同じく，アプリを消しても残る．それだけを見ると，入れ直しても初期設定が出ない．
/// そこで，初めて入れたとき(消してから入れたときも)に，パッケージが新しい番号を書き(tools/macos/pkg/preinstall)，印の名前に付ける．
/// 番号は，上書きの更新では変わらない．番号を書かない版から更新したときは番号が無く，前の印をそのまま使う
public enum InstallMark {
    /// 番号に使う字の数の上限
    static let maximumLength = 32

    /// 印 name の，この入れ方での名前．written はパッケージが書いた値で，英数字だけを使う
    public static func name(for name: String, written: String?) -> String {
        let number = (written ?? "").unicodeScalars.filter { ("0"..."9").contains($0) || ("A"..."Z").contains($0) || ("a"..."z").contains($0) }.prefix(maximumLength)
        return number.isEmpty ? name : name + "." + String(String.UnicodeScalarView(number))
    }
}
