/// OS に依存しないキー入力．macOS の NSEvent や Windows の WPARAM はアダプタがこれに変換する．
public struct KeyEvent: Sendable, Equatable {
    public enum Key: Sendable, Equatable {
        /// 配列に従って入力された文字(Shift を含む)．英字・数字・記号
        case character(Character)
        case space
        case enter
        case backspace
        /// 右の文字を消すキー(⌦)
        case delete
        case escape
        case tab
        case up
        case down
        case left
        case right
        case home
        case end
        case pageUp
        case pageDown
        /// JIS キーボードの英数キー
        case eisu
        /// JIS キーボードのかなキー
        case kana
        /// JIS キーボードの ¥ キー(R-04)．何を入れるかは YenKeyPolicy が決める
        case yen
        /// ファンクションキー(F1〜F24 の番号)．既定では F6〜F10 で字種を変える(R-03)
        case function(Int)
        /// Windows の日本語キーボードの 半角/全角 キー
        case hankakuZenkaku
        /// Windows の日本語キーボードの 変換 キー
        case henkan
        /// Windows の日本語キーボードの 無変換 キー
        case muhenkan
        /// 左右の Alt(macOS は ⌥)と，macOS の左右の ⌘ を，ほかのキーと組み合わせずに押して離した(SoloKeyTap)．
        /// 切り替えなどのキーに割り当てたときだけ届く．割り当てていなければ，アプリの修飾キーのまま
        case leftOption
        case rightOption
        case leftCommand
        case rightCommand
        /// CapsLock キー(Shift を押していないとき)．切り替えなどのキーに割り当てたときだけ届く．割り当てていなければ，OS のまま
        /// 大文字のロックをかけるキーになる(R-09)
        case capsLock

        /// 切り替えなどのキーに割り当てたときだけエンジンが受け取るキー(単独で押した修飾キーと CapsLock)か
        public var isSolo: Bool {
            switch self {
            case .leftOption, .rightOption, .leftCommand, .rightCommand, .capsLock: true
            default: false
            }
        }
    }

    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let shift = Modifiers(rawValue: 1 << 0)
        public static let control = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public var key: Key
    public var modifiers: Modifiers
    /// 押したキーの JIS キーボードでの刻印(「q」「1」「@」など)．かな入力でかなを引くのに使う(KanaLayout)．
    /// 配列によらず位置で決まるので，アダプタが分かるときだけ入れる
    public var keyLabel: String?
    /// テンキーで打ったか(数字と + - * / . =)．テンキーの数字を半角で確定する設定に使う
    public var isKeypad: Bool
    /// OS がキーを受けた時刻(ミリ秒．起点は OS が決め，32 ビットで一周する)．同時打鍵の判定に使い，差だけを見る．
    /// 前のキーの処理を待たせても，届いた時刻と違って判定が変わらない．分からない OS では nil．
    /// 離したことを知らせるとき(InputSession.release)は，離した時刻
    public var pressedAt: UInt32?
    /// 押し続けて OS がくり返したキーか
    public var isRepeat: Bool
    /// 同時打鍵の判定で決まった文字(親指シフト入力)．判定を終えたキーにだけ入り，アダプタは入れない
    public var chordText: String?

    public init(_ key: Key, modifiers: Modifiers = [], keyLabel: String? = nil, isKeypad: Bool = false, pressedAt: UInt32? = nil, isRepeat: Bool = false) {
        self.key = key
        self.modifiers = modifiers
        self.keyLabel = keyLabel
        self.isKeypad = isKeypad
        self.pressedAt = pressedAt
        self.isRepeat = isRepeat
    }

    /// 2 つの時刻(pressedAt)の間(ミリ秒)．時刻は 32 ビットで一周するので，差を符号付きで読む．逆順に届いたら 0 とみなす
    static func interval(from first: UInt32, to second: UInt32) -> Int {
        max(Int(Int32(bitPattern: second &- first)), 0)
    }
}

extension KeyEvent: CustomStringConvertible, CustomDebugStringConvertible {
    // 入力した文字がログに出ないよう，文字そのものは伏せる(docs/dev/SECURITY-MODEL.md)
    public var description: String {
        switch key {
        case .character: "KeyEvent(character, modifiers: \(modifiers.rawValue))"
        default: "KeyEvent(\(key), modifiers: \(modifiers.rawValue))"
        }
    }

    public var debugDescription: String { description }
}
