/// 候補のウィンドウをマウスで押した対象．ウィンドウの描き方を知るアプリ側が押した位置から決め，InputSession.choose に渡す
public enum PointerTarget: Sendable, Hashable {
    /// 分岐図の幹の文節(左から 0)
    case segment(Int)
    /// 注目している文節の下の枝(変換の候補)．見えているページの中の位置(上から 0)
    case alternative(Int)
    /// 注目している文節の上の枝(字種)．幹に近いものから 0
    case variant(Int)
    /// 候補の一覧の見えている行(上から 0)
    case entry(Int)
    /// 候補の一覧の上の字種の行(左から 0．ScriptVariant.allCases の順)
    case listVariant(Int)
    /// 候補に添えたユーザー辞書のコメント．一覧なら見えている行，分岐図なら注目している文節の下の枝の位置(上から 0)．
    /// 候補の代わりにコメントそのものを入れる
    case comment(Int)

    /// 候補の一覧の行か
    var isEntry: Bool {
        if case .entry = self { true } else { false }
    }
}
