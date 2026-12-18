/// 分岐図の窓の大きさと，幹の位置(窓の上の端から幹の文節の上の端まで)．枝が伸びる長さの違いは，この 3 つの値に出る
public struct BranchExtent: Equatable, Sendable {
    public var width: Double
    public var height: Double
    /// 窓の上の端から幹の文節の上の端まで．文字種の行や連想の見出しがあると大きくなる
    public var top: Double

    public init(width: Double, height: Double, top: Double) {
        self.width = width
        self.height = height
        self.top = top
    }

    /// 3 つの値のうち，どれか 1 つでも other より大きいか
    fileprivate func exceeds(_ other: BranchExtent) -> Bool {
        width > other.width + BranchShrinkHold.tolerance || height > other.height + BranchShrinkHold.tolerance
            || top > other.top + BranchShrinkHold.tolerance
    }

    fileprivate func larger(than other: BranchExtent) -> BranchExtent {
        BranchExtent(width: max(width, other.width), height: max(height, other.height), top: max(top, other.top))
    }

    fileprivate func moved(to target: BranchExtent, by fraction: Double) -> BranchExtent {
        func step(_ from: Double, _ to: Double) -> Double { (from + (to - from) * fraction).rounded() }
        return BranchExtent(width: step(width, target.width), height: step(height, target.height), top: step(top, target.top))
    }
}

/// 速さの曲線(CSS の cubic-bezier と同じ．始まりは (0, 0)，終わりは (1, 1))．制御点は design/tokens の動きのトークンから渡す
public struct CubicBezier: Equatable, Sendable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// 時間の進み time(0〜1)に対する動きの進み(0〜1)
    public func progress(at time: Double) -> Double {
        let time = min(max(time, 0), 1)
        func coordinate(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - s
            return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s
        }
        // 時間(x)が time になる媒介変数を，二分法で求める(x は媒介変数について増える)
        var low = 0.0
        var high = 1.0
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if coordinate(middle, x1, x2) < time { low = middle } else { high = middle }
        }
        return coordinate((low + high) / 2, y1, y2)
    }
}

/// 分岐図の枝が小さくなったとき，すぐには縮めず，大きいほうの大きさと位置を保つための覚え書き(R-17)．
///
/// - 大きくなるとき(窓や枝が広がる・伸びる)は，すぐ反映する．小さくなる分だけを遅らせる
/// - 最後の操作から delay 秒が過ぎたら，保っていた大きさと位置から新しい大きさと位置へ，duration 秒で動かす．
///   動かさない設定(視差効果を減らす)では，delay 秒が過ぎたときにすぐ切り替える
/// - delay が 0 なら，小さくなるときもすぐ反映する(保たない)
/// - 動いている途中に操作があれば，その時点の大きさから保ち直す
///
/// 時刻は呼び出し側が渡す秒(単調に増える時計)．表示の側だけが持ち，エンジンとのやり取りやキーの処理は待たせない
public struct BranchShrinkHold: Equatable, Sendable {
    /// 大きさの比較で，同じとみなす差(ピクセル)
    fileprivate static let tolerance = 0.01

    /// 次に呼び出し側がすること
    public enum Wake: Equatable, Sendable {
        /// 保っているものも動いているものも無い
        case none
        /// seconds 秒後にもう一度 floor を呼ぶ(保っていた大きさを縮め始める時刻)
        case after(seconds: Double)
        /// 動いている途中．毎フレーム floor を呼ぶ
        case frame
    }

    private struct Glide: Equatable, Sendable {
        var from: BranchExtent
        var start: Double
    }

    private var held: BranchExtent?
    private var shown: BranchExtent?
    private var touched: Double = 0
    private var glide: Glide?
    private var pending = false

    public init() {}

    /// 保っている大きさと動きを捨てる(変換を始め直したとき・確定したとき・窓を閉じたとき)
    public mutating func reset() {
        self = BranchShrinkHold()
    }

    /// 操作があった．保つ時間を数え直し，動いている途中なら今の大きさで止める
    public mutating func touch(at now: Double) {
        touched = now
        if glide != nil {
            held = shown
            glide = nil
        }
    }

    /// 窓の大きさと幹の位置の下限．natural は，保たずに決めた今の大きさと位置
    public mutating func floor(natural: BranchExtent, now: Double, delay: Double, duration: Double, curve: CubicBezier,
                               animates: Bool) -> BranchExtent {
        guard delay > 0 else {
            reset()
            return natural
        }
        guard let current = held else {
            held = natural
            shown = natural
            touched = now
            pending = false
            return natural
        }
        if let glide {
            let fraction = duration > 0 ? min(max((now - glide.start) / duration, 0), 1) : 1
            if fraction >= 1 {
                return settle(on: natural)
            }
            // 動いている途中に大きくなる分は待たずに反映する
            let value = glide.from.moved(to: natural, by: curve.progress(at: fraction)).larger(than: natural)
            shown = value
            held = value
            pending = value.exceeds(natural)
            return value
        }
        // 大きくなる分はすぐ反映し，小さくなる分は保つ
        let kept = current.larger(than: natural)
        held = kept
        shown = kept
        guard kept.exceeds(natural) else { return settle(on: natural) }
        pending = true
        guard now - touched >= delay else { return kept }
        guard animates, duration > 0 else { return settle(on: natural) }
        glide = Glide(from: kept, start: now)
        return kept
    }

    /// 呼び出し側が次にすること．floor を呼んだあとに調べる
    public func wake(at now: Double, delay: Double) -> Wake {
        if glide != nil { return .frame }
        guard pending, delay > 0 else { return .none }
        return .after(seconds: max(touched + delay - now, 0))
    }

    private mutating func settle(on natural: BranchExtent) -> BranchExtent {
        held = natural
        shown = natural
        glide = nil
        pending = false
        return natural
    }
}
