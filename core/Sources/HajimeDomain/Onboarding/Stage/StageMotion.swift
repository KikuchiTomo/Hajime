import Foundation

func sine(_ x: Double) -> Double { sin(x) }
func cosine(_ x: Double) -> Double { cos(x) }
func exponential(_ x: Double) -> Double { exp(x) }
func power(_ x: Double, _ y: Double) -> Double { pow(x, y) }
func length(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
func clamped(_ x: Double, _ low: Double = 0, _ high: Double = 1) -> Double { min(max(x, low), high) }
/// 0 から 1 までを，出だしと終わりをゆるめて進める
func eased(_ x: Double) -> Double { smoothstep(0, 1, x) }
func smoothstep(_ from: Double, _ to: Double, _ value: Double) -> Double {
    let t = clamped((value - from) / (to - from))
    return t * t * (3 - 2 * t)
}

/// 動きの曲線(3 次ベジェ曲線の 2 つの制御点)．行き過ぎて戻る曲線も書ける
struct StageEasing: Sendable {
    let x1, y1, x2, y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    func callAsFunction(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        var (low, high, s) = (0.0, 1.0, t)
        for _ in 0..<24 {
            let x = bezier(s, x1, x2)
            if abs(x - t) < 1e-5 { break }
            if x < t { low = s } else { high = s }
            s = (low + high) / 2
        }
        return bezier(s, y1, y2)
    }
}

/// ばねで目標に寄る値．硬さと抵抗で，弾み方を決める
struct StageSpring: Sendable {
    var value: Double
    var speed = 0.0
    var goal: Double
    var stiffness: Double
    var drag: Double

    init(_ value: Double, _ stiffness: Double, _ drag: Double) {
        self.value = value
        goal = value
        self.stiffness = stiffness
        self.drag = drag
    }

    mutating func step(_ seconds: Double) {
        speed += ((goal - value) * stiffness - speed * drag) * seconds
        value += speed * seconds
    }

    mutating func set(_ value: Double) {
        self.value = value
        goal = value
        speed = 0
    }

    mutating func tune(_ goal: Double, _ stiffness: Double, _ drag: Double) {
        self.goal = goal
        self.stiffness = stiffness
        self.drag = drag
    }

    var isMoving: Bool {
        let unit = max(abs(goal), 1)
        return abs(goal - value) > 0.002 * unit || abs(speed) > 0.01 * unit
    }
}

/// 乱れ(開くたびに違う形にする．同じ種からは同じ並びになる)
struct StageChance: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed ^ 0x9E37_79B9_7F4A_7C15
        if state == 0 { state = 1 }
    }

    mutating func unit() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state >> 40) / Double(1 << 24)
    }

    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
    mutating func around(_ middle: Double, _ reach: Double) -> Double { between(middle - reach, middle + reach) }
}

/// 時刻の来たことを，早い順に取り出す予定
struct StageAgenda<Item> {
    private var items: [(at: Double, order: Int, item: Item)] = []
    private var count = 0

    mutating func add(_ at: Double, _ item: Item) {
        count += 1
        items.append((at, count, item))
    }

    mutating func clear() { items = [] }

    /// now までに来た予定のうち，いちばん早いもの(同じ時刻なら足した順)
    mutating func due(_ now: Double) -> (at: Double, item: Item)? {
        let index = items.indices.filter { items[$0].at <= now }.min { (items[$0].at, items[$0].order) < (items[$1].at, items[$1].order) }
        guard let index else { return nil }
        let found = items.remove(at: index)
        return (found.at, found.item)
    }

    /// 次の予定の時刻
    var next: Double? { items.map(\.at).min() }
}

let turnAround = 2 * Double.pi
func arctangent(_ y: Double, _ x: Double) -> Double { atan2(y, x) }
