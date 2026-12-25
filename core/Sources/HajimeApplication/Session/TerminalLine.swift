import HajimeDomain

/// ターミナルでのキーの扱いを決める(R-07)．行の状態は CommandLineState が持つ．
///
/// 入口は 6 つ．
/// - `enter`: キーを処理する前．入力先のウィンドウが変わったら，そのウィンドウの行に替える
/// - `decide`: InputSession がキーを処理する前．コマンドの行で英字を流すか，コマンドの名前を確定するかを決める．
///   状態を変えるのは，コマンドの名前を確定してコマンドの行に入るときだけ
/// - `didHandle`: キーを処理したあと．確定した文字とアプリに渡ったキー(Enter・Backspace など)を行の状態に数える．
///   確定したかアプリに渡ったかは処理の結果でしか分からないので，キーによる変化はここにまとめる
/// - `didCommit`: キーを伴わずに確定したとき(候補やパレットのウィンドウをマウスで押した，手書きで選んだ)．確定した文字だけを数える
/// - `didLeave`: キーを伴わずに入力欄を離れたとき．確定した文字を数え，行の中身を分からないものとして扱う
/// - `endLine`: キーを伴わずに英数に切り替わったとき(OS の入力メニューから)
@MainActor
final class TerminalLine {
    enum Decision: Equatable {
        /// ふつうの処理に回す
        case `continue`
        /// 組み立てずにアプリへ渡す
        case passThrough
        /// 打ったとおりの英字にして確定し，コマンドの行に入る
        case commitCommand(String)
        /// 組み立て中の文字を確定してから，キーをアプリへ渡す(閉じる引用符)
        case commitAndPass
    }

    private(set) var state = CommandLineState()
    /// 今の行のウィンドウ(InputContext.windowID)と，ほかのウィンドウの行．新しく使った順に並べる
    private var window: String?
    private var others: [(window: String, state: CommandLineState)] = []
    /// 行を覚えておくウィンドウの数．閉じたことは知らされないので，古いものから忘れる
    private static let rememberedWindows = 16

    /// 入力先のウィンドウを知らせる．初めてのウィンドウは，何も入れていない行の頭から始める．
    /// 分からない(nil)ときは，前の行のまま続ける
    func enter(_ next: String?) {
        guard let next, next != window else { return }
        if let window { others.insert((window, state), at: 0) }
        // どのウィンドウか分からないまま数えた行は，初めに分かったウィンドウのものとする
        if window != nil {
            state = others.first { $0.window == next }?.state ?? CommandLineState()
        }
        others.removeAll { $0.window == next }
        others = Array(others.prefix(Self.rememberedWindows))
        window = next
    }

    /// - Parameters:
    ///   - composingKeys: 読みを組み立てているなら，その打ったキー(ローマ字)．組み立てていなければ nil
    ///   - isComposing: 何かを組み立てているか(EN 入力の英字を含む)
    ///   - holdsLetters: 英字入力のときは true．コマンドの行でも英字を流さずに組み立て，Tab で日本語にできるようにする
    func decide(_ event: KeyEvent, isComposing: Bool, composingKeys: String?, holdsLetters: Bool = false) -> Decision {
        guard !event.modifiers.contains(.control) else { return .continue }
        switch event.key {
        case .space where !isComposing:
            return .continue
        case .space:
            guard let keys = composingKeys, state.didTypeFirstWord(keys) else { return .continue }
            return .commitCommand(keys)
        case .character(let character) where state.passesThrough && !isComposing && !(holdsLetters && character.isASCII && character.isLetter):
            // コマンドの行では英字も記号もそのまま流す(英字入力の英字は組み立てる)
            return .passThrough
        case .character(let character) where isComposing && state.region == .quoted(character):
            // 引用符の中の日本語は，閉じる引用符で確定し，引用符はそのまま流す
            return .commitAndPass
        default:
            return .continue
        }
    }

    /// キーを処理したあとに呼ぶ．確定した文字(どの入力方式のものも)を数えてから，アプリに渡ったキーを数える
    func didHandle(_ event: KeyEvent, result: KeyResult) {
        didCommit(result.actions)
        if event.modifiers.contains(.command) {
            // Command 付きのキーはアプリのショートカットで，ふつうは行に文字を入れない(Cmd+K で "k" を数えない)．
            // ただし Cmd+Backspace は行の頭まで消し，Cmd+V は中身の分からない文字を貼り付ける
            if !result.handled, event.key == .backspace { state.endLine() }
            if !result.handled, case .character(let character) = event.key, character.lowercased() == "v" { state.didInsertUnknownText() }
            return
        }
        if event.modifiers.contains(.option), !result.handled, case .character = event.key {
            // Option+文字は，ターミナルの設定によって特殊な文字が入るか(å など)，メタキーとしてカーソルを動かすかが変わる．
            // どちらか分からないので，行の中身を分からないものとして扱う
            // 何も入れていない行の頭でも，å などが入ったかもしれないので文の行にする(分からないときは日本語へ倒す)
            state.didInsertUnknownText()
            state.becomeUnknown()
            return
        }
        if result.actions.contains(.selectMode(.direct)) {
            // 英数にしたあとは Vim のコマンドなどを打つことが多く，行の頭の判断と関係なくなるので行を終える
            state.endLine()
            return
        }
        guard !result.handled else { return }
        if event.modifiers.contains(.control) {
            // Ctrl+C・Ctrl+U がシェルに届いたら行を捨てる
            if case .character(let character) = event.key, ["c", "u"].contains(character.lowercased()) { state.endLine() }
            return
        }
        switch event.key {
        case .enter, .up, .down:
            // 行を実行したか，履歴を呼び出して行の中身が分からなくなった
            state.endLine()
        case .backspace:
            state.didDeleteBackward()
        case .tab where !event.modifiers.contains(.shift):
            // シェルの補完で何が入ったかは分からない．ただし何も入れていない行の頭の Tab は補完ではない
            // (タブ文字が入るか何も起きない)ので，行の頭のままにする．Shift+Tab は補完ではない(Claude Code のモードの切り替えなど)
            state.didCompleteWithTab()
        case .space:
            state.didPass(" ")
        case .character(let character):
            state.didPass(character)
        default:
            break
        }
    }

    /// 入力欄を離れた．確定した文字を数え，行の中身を分からないものとして扱う(何度呼んでも同じ結果になる)
    func didLeave(committing actions: [ClientAction]) {
        didCommit(actions)
        state.becomeUnknown()
    }

    /// 確定した文字を行の長さに数える
    func didCommit(_ actions: [ClientAction]) {
        for action in actions {
            if case .commit(let text) = action { state.didCommitText(text) }
        }
    }

    func endLine() { state.endLine() }
}

extension TerminalLine.Decision: CustomStringConvertible, CustomDebugStringConvertible {
    var debugDescription: String { description }
    // 確定するコマンドは打った文字なので，ログには長さだけを出す
    var description: String {
        switch self {
        case .continue: "continue"
        case .passThrough: "passThrough"
        case .commitCommand(let keys): "commitCommand(length: \(keys.count))"
        case .commitAndPass: "commitAndPass"
        }
    }
}
