/// 入力中の読みの途中に置いた入力位置(R-38)．読みを入力位置の左(left)と右(right)に分けて持ち，文字は left の末尾に足す．
/// left はローマ字を打ちかけにできるよう Composition で持つ．right はもう打ち終えた読みなので文字列で持つ
public struct ReadingCaret: Sendable, Equatable {
    public enum Move: Sendable, Equatable {
        case left, right, start, end
    }

    /// 入力位置の左の読み．打った文字はここに足す
    public private(set) var left: Composition
    /// 入力位置の右の読み
    public private(set) var right: String
    /// 空の読み．入力位置を動かして左の読みを作り直すときに使う(ローマ字の表の設定を引き継ぐため)
    private let empty: Composition

    /// 読みの末尾に入力位置を置く．打ちかけのローマ字(「k」)は，打ったままの文字として扱う
    public init(reading: String, empty: Composition) {
        self.empty = empty
        left = Self.composition(reading, empty: empty)
        right = ""
    }

    /// 読み全体．打ちかけのローマ字は，その位置で打ち終えたものとして読む(末尾の「n」は「ん」)
    public var reading: String { left.conversionReading + right }
    /// 画面に出す読み．打ちかけのローマ字もそのまま見せる
    public var displayReading: String { left.displayReading + right }
    /// 画面に出す読みの中の入力位置(文字数)
    public var offset: Int { left.displayReading.count }
    public var isAtEnd: Bool { right.isEmpty }

    /// 入力位置を動かす．端では動かない
    /// - Returns: 動いたか
    @discardableResult
    public mutating func move(_ move: Move) -> Bool {
        let before = left.conversionReading
        let all = Array(before + right)
        let target = switch move {
        case .left: max(0, before.count - 1)
        case .right: min(all.count, before.count + 1)
        case .start: 0
        case .end: all.count
        }
        guard target != before.count else { return false }
        left = Self.composition(String(all[..<target]), empty: empty)
        right = String(all[target...])
        return true
    }

    /// 入力位置の左の読みに文字を足す
    public mutating func insert(_ body: (inout Composition) -> Void) { body(&left) }

    /// 左の 1 文字を消す．無ければ false
    public mutating func deleteBackward() -> Bool {
        guard !left.isEmpty else { return false }
        left.deleteBackward()
        return true
    }

    /// 右の 1 文字を消す．無ければ false
    public mutating func deleteForward() -> Bool {
        guard !right.isEmpty else { return false }
        right.removeFirst()
        return true
    }

    private static func composition(_ reading: String, empty: Composition) -> Composition {
        var composition = empty
        if !reading.isEmpty { composition.insertKana(reading) }
        return composition
    }
}
