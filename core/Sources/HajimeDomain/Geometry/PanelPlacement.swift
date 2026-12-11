/// 画面の座標(左下が原点，上が y の正)の長方形．OS の型に依存しないための自前の型．
public struct Rect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

/// 候補ウィンドウを入力位置の近くに置く規則．画面からはみ出すときは上に出し，左右は画面の中に収める．
public enum PanelPlacement {
    /// 入力位置の行と候補ウィンドウのあいだの隙間
    public static let gap: Double = 4

    /// 候補ウィンドウを入力位置の行の下と上のどちらに置くか
    public enum Side: Sendable, Equatable {
        case below
        case above
    }

    /// 置いたウィンドウ．次に置くときに，同じ側や候補が並び始める辺を保つのに使う
    public struct Placement: Sendable, Equatable {
        /// ウィンドウの左下の座標と大きさ
        public var frame: Rect
        /// 置いたときの入力位置の行
        public var caret: Rect
        /// 入力位置の行の下と上のどちらに置いたか
        public var side: Side

        public init(frame: Rect, caret: Rect, side: Side) {
            self.frame = frame
            self.caret = caret
            self.side = side
        }
    }

    /// - Parameters:
    ///   - caret: 入力位置の行の長方形
    ///   - size: 候補ウィンドウの大きさ(x と y は使わない)
    ///   - screen: 入力位置がある画面の，使える範囲
    /// - Returns: 候補ウィンドウの左下の座標
    public static func origin(caret: Rect, size: Rect, screen: Rect) -> (x: Double, y: Double) {
        let frame = place(caret: caret, size: size, screen: screen, keeping: nil).frame
        return (frame.x, frame.y)
    }

    /// 前に置いた側(keeping)をなるべく保つ置き方．文節を移ってウィンドウの高さが変わるたびに上と下を行き来しないよう，
    /// ウィンドウを出しているあいだは同じ側に置く．下に入らなくなったら上に移し，そのあとは下が空いても上のまま(上下に跳ねない)．
    /// 上に置いていて上にも入らないときだけ下に戻す．
    ///
    /// holding に前のウィンドウを渡すと，候補が並び始める辺(上と左)を動かさない．候補を選んでいるあいだに使い，
    /// 使い分けの欄が出たりページが変わったりしてウィンドウの大きさが変わっても，同じ候補を同じ位置に出す．
    /// - 上に置くときは，入力位置の行が上下に動いていなければ上の辺を保つ．ウィンドウが低くなっても下げない．
    ///   高くなって入力位置の行に重なるときだけ上に伸ばす(下に置くときは，もともと上の辺が入力位置の行の下にある)
    /// - 入力位置が左右に動いていなければ左の辺を保つ．画面の右からはみ出すときだけ左に寄せる
    /// - 入力位置の行が，左右に動かず，上下にも 1 行の高さより小さくしか動いていなければ，前の行のまま置く．
    ///   組み立て中の文字が絵文字になると，行の長方形が数ポイント高くなる．候補を移るたびにウィンドウが上下に動かないようにする
    /// - Returns: 候補ウィンドウの位置と大きさ，置いた側
    public static func place(caret: Rect, size: Rect, screen: Rect, keeping side: Side?, holding held: Placement? = nil) -> Placement {
        var caret = caret
        if let held, held.caret.x == caret.x {
            let line = min(held.caret.height, caret.height)
            if abs(held.caret.y - caret.y) < line, abs(held.caret.maxY - caret.maxY) < line { caret = held.caret }
        }
        let below = caret.y - gap - size.height
        let above = caret.maxY + gap
        let fitsBelow = below >= screen.y
        let fitsAbove = above + size.height <= screen.maxY
        let chosen: Side = switch side {
        case .above?: fitsAbove || !fitsBelow ? .above : .below
        case .below?, nil: fitsBelow ? .below : .above
        }
        var y = chosen == .below ? below : above
        if chosen == .above, let held, held.side == .above, held.caret.maxY == caret.maxY {
            y = max(held.frame.maxY - size.height, above)
        }
        y = min(max(y, screen.y), screen.maxY - size.height)
        var x = min(max(caret.x, screen.x), screen.maxX - size.width)
        if let held, held.caret.x == caret.x {
            x = max(min(held.frame.x, screen.maxX - size.width), screen.x)
        }
        return Placement(frame: Rect(x: x, y: y, width: size.width, height: size.height), caret: caret, side: chosen)
    }

    /// 入力モードの表示を置く．入力モードを切り替えると，OS も入力位置の行のすぐ下に自分の表示を出すことがある(macOS 14 以降)．
    /// 重ならないよう，入力位置の行の上に置く．上に入らなければ，OS の表示の分(clearance)だけ離して下に置く．
    /// どちらにも入らなければ画面の中に収める．左右も画面の中に収める．縦書きでも入力位置の字の長方形に同じ規則を当てる
    /// - Parameters:
    ///   - caret: 入力位置の行の長方形
    ///   - size: 表示の大きさ(x と y は使わない)
    ///   - screen: 入力位置がある画面の，使える範囲
    ///   - clearance: 入力位置の行の下に OS が出す表示のために空ける高さ．OS が出さなければ 0
    public static func placeIndicator(caret: Rect, size: Rect, screen: Rect, clearance: Double) -> Placement {
        let above = caret.maxY + gap
        let below = caret.y - gap - clearance - size.height
        let side: Side = above + size.height <= screen.maxY || below < screen.y ? .above : .below
        let y = min(max(side == .above ? above : below, screen.y), screen.maxY - size.height)
        let x = min(max(caret.x, screen.x), screen.maxX - size.width)
        return Placement(frame: Rect(x: x, y: y, width: size.width, height: size.height), caret: caret, side: side)
    }
}
