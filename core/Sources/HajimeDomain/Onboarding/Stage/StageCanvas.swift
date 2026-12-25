/// 初期設定の舞台が使う，点・四角・色・形と，描く口．
/// 舞台の動きと配置(StageTheatre など)は OS に頼らず，描くところだけをアプリが受け持つ(macOS は CoreGraphics)．
/// Windows と Linux の舞台(apps/windows の settings::app::wizard::show)と，同じ式と数で動く

public struct StagePoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    func distance(to other: StagePoint) -> Double { length(x - other.x, y - other.y) }
}

public struct StageRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
}

public struct StageColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// 0xRRGGBB
    public init(_ hex: Int) {
        self.init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255)
    }

    public func opacity(_ share: Double) -> StageColor {
        StageColor(red, green, blue, alpha * min(max(share, 0), 1))
    }

    public func mixed(_ other: StageColor, _ share: Double) -> StageColor {
        let t = min(max(share, 0), 1)
        return StageColor(red + (other.red - red) * t, green + (other.green - green) * t, blue + (other.blue - blue) * t, alpha + (other.alpha - alpha) * t)
    }
}

/// 輪郭の 1 区切り(曲線は制御点が 1 つの 2 次の曲線)
public enum StageSegment: Sendable, Equatable {
    case move(StagePoint)
    case line(StagePoint)
    case curve(StagePoint, StagePoint)
    case close
}

/// 塗る形．何度も同じ形を塗るので，描く側は参照ごとに，作った形を覚えておける
public final class StageOutline: Sendable {
    public let segments: [StageSegment]

    init(_ segments: [StageSegment]) {
        self.segments = segments
    }
}

/// 形の移し方．点 (x, y) を (a x + c y + dx, b x + d y + dy) に移す
public struct StageAffine: Sendable, Equatable {
    public var a: Double
    public var b: Double
    public var c: Double
    public var d: Double
    public var dx: Double
    public var dy: Double

    public init(a: Double, b: Double, c: Double, d: Double, dx: Double, dy: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.dx = dx
        self.dy = dy
    }

    static func placed(_ x: Double, _ y: Double, _ size: Double) -> StageAffine { stretched(x, y, size, size) }

    static func stretched(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> StageAffine {
        StageAffine(a: width, b: 0, c: 0, d: height, dx: x, dy: y)
    }

    /// 角度 angle(ラジアン．時計回り)に傾けて置く
    static func turned(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ angle: Double) -> StageAffine {
        let (s, c) = (sine(angle), cosine(angle))
        return StageAffine(a: c * width, b: s * width, c: -s * height, d: c * height, dx: x, dy: y)
    }

    public func apply(_ x: Double, _ y: Double) -> StagePoint { StagePoint(a * x + c * y + dx, b * x + d * y + dy) }
}

/// 行ごとに分けられる計算(行の数と，1 行の計算)を動かす口．アプリが，いくつかのスレッドに分けて同時に動かせる
public typealias StageSpread = @Sendable (_ rows: Int, _ row: @Sendable (Int) -> Void) -> Void

/// 引き伸ばして塗る小さい画像(アルファを掛けた RGBA)
public struct StagePicture: Sendable, Equatable {
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var pixels: [UInt8] = []

    init() {}

    mutating func resize(_ width: Int, _ height: Int) {
        guard width != self.width || height != self.height else { return }
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    mutating func clear() {
        pixels.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
    }

    mutating func set(_ x: Int, _ y: Int, _ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        let width = width
        pixels.withUnsafeMutableBufferPointer { Self.write($0, (y * width + x) * 4, StageColor(red, green, blue, alpha)) }
    }

    /// 全部の点の色を求めて塗る．行ごとに分けて動かす
    mutating func paint(_ spread: StageSpread, _ color: @escaping @Sendable (_ column: Int, _ row: Int) -> StageColor) {
        let width = width, height = height
        pixels.withUnsafeMutableBufferPointer { all in
            // 行ごとに別の場所だけを書く
            nonisolated(unsafe) let all = all
            spread(height) { row in
                for column in 0..<width { Self.write(all, (row * width + column) * 4, color(column, row)) }
            }
        }
    }

    private static func write(_ pixels: UnsafeMutableBufferPointer<UInt8>, _ at: Int, _ color: StageColor) {
        let a = min(max(color.alpha, 0), 1)
        func level(_ value: Double) -> UInt8 { UInt8(min(max(value, 0), 1) * a * 255 + 0.5) }
        pixels[at] = level(color.red)
        pixels[at + 1] = level(color.green)
        pixels[at + 2] = level(color.blue)
        pixels[at + 3] = UInt8(a * 255 + 0.5)
    }
}

/// 候補ウィンドウの字(OS の書体)
public struct StageFont: Sendable, Equatable, Hashable {
    public var size: Double
    public var weight: Int
    public var isSerif: Bool
}

/// 描く口．座標は左上が原点で，下が正
public protocol StageCanvas: AnyObject {
    func fill(_ outline: StageOutline, _ place: StageAffine, _ color: StageColor)
    func stroke(_ points: [StagePoint], width: Double, _ color: StageColor)
    /// picture を area に引き伸ばし，閉じた折れ線の中だけに塗る．shape が無ければ area の全体に，今の濃さで重ねる
    func fill(_ picture: StagePicture, in area: StageRect, shape: [StagePoint]?)
    func fillRound(_ rect: StageRect, radius: Double, _ color: StageColor)
    /// 線は rect の内側に引く
    func strokeRound(_ rect: StageRect, radius: Double, width: Double, _ color: StageColor)
    /// 左の端 left から，上下の真ん中を middle にそろえて 1 行を描く
    func text(_ text: String, left: Double, middle: Double, _ font: StageFont, _ color: StageColor)
    func textWidth(_ text: String, _ font: StageFont) -> Double
    func pushClip(_ rect: StageRect)
    func popClip()
    func translate(_ dx: Double, _ dy: Double)
    var opacity: Double { get set }
    /// sheet の一部を，順に重ねる
    func draw(_ sheet: StageSpriteSheet, _ sprites: [StageSprite])
    /// 輪郭を place で移し，area に引き伸ばした picture で塗る
    func fill(_ outline: StageOutline, _ place: StageAffine, picture: StagePicture, in area: StageRect)
}

public extension StageCanvas {
    func draw(_ sheet: StageSpriteSheet, _ sprites: [StageSprite]) {}
    func fill(_ outline: StageOutline, _ place: StageAffine, picture: StagePicture, in area: StageRect) {}
}
