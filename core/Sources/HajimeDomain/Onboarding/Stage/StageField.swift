/// 光の面(なめらかに移る 4 色)と，液体の窓の縁を，小さい画像と折れ線で求める．
/// 色はゆっくり移るだけなので，粗い格子で求めて引き伸ばしても見分けがつかない

typealias StagePalette = [StageColor]

private func fract(_ value: Double) -> Double { value - value.rounded(.down) }

private func hash(_ x: Double, _ y: Double) -> Double {
    var px = fract(x * 123.34), py = fract(y * 456.21)
    let d = px * (px + 45.32) + py * (py + 45.32)
    px += d
    py += d
    return fract(px * py)
}

/// なめらかな乱れ(0〜1)
func stageNoise(_ x: Double, _ y: Double) -> Double {
    let ix = x.rounded(.down), iy = y.rounded(.down)
    func ease(_ f: Double) -> Double { f * f * f * (f * (f * 6 - 15) + 10) }
    let fx = ease(x - ix), fy = ease(y - iy)
    let leftTop = hash(ix, iy), leftBottom = hash(ix, iy + 1)
    let top = leftTop + (hash(ix + 1, iy) - leftTop) * fx
    let bottom = leftBottom + (hash(ix + 1, iy + 1) - leftBottom) * fx
    return top + (bottom - top) * fy
}

private func layered(_ x: Double, _ y: Double) -> Double {
    0.1 + 0.55 * stageNoise(x, y) + 0.275 * stageNoise(1.6 * x - 1.2 * y + 7.3, 1.2 * x + 1.6 * y + 7.3)
}

/// 広がる波(押した所や，ページを替えたとき)
struct StageRipple: Sendable {
    var x: Double
    var y: Double
    var age = 0.0
    var strength: Double
}

/// 波で動いたあとの位置
private func rippled(_ ripples: [StageRipple], _ at: StagePoint, _ size: Double) -> StagePoint {
    var moved = at
    for ripple in ripples {
        let dx = at.x - ripple.x, dy = at.y - ripple.y
        let distance = length(dx, dy)
        let front = (distance - ripple.age * 820) / 82
        let wave = exponential(-front * front) * ripple.strength * exponential(-ripple.age * 2.4) * size / max(distance, 1)
        moved.x -= dx * wave
        moved.y -= dy * wave
    }
    return moved
}

/// 光の面の様子
struct StageLight: Sendable {
    var time: Double
    var seed: Double
    /// 日の高さ(-0.32 は夜明け前，0.3 が昼)
    var day: Double
    var centerX: Double
    /// 色を置く広さ(半分の幅と高さ)
    var width: Double
    var height: Double
    /// 全体を明るくする割合
    var flash: Double
    /// 光の当たっていない所の濃さ(1 より小さいと，後ろのデスクトップが透ける)
    var veil = 1.0

    /// 1 枚の画像のあいだ変わらない値を，先に求めておく
    func tones() -> StageTones { StageTones(self) }
}

/// 光の面の色を 1 点ずつ求める．光の置き場所は点によらないので，画像 1 枚につき 1 度だけ求める
struct StageTones: Sendable {
    private struct Lamp: Sendable {
        var x, y, sharp, strength: Double

        func light(_ px: Double, _ py: Double) -> Double {
            let dx = px - x, dy = py - y
            return exponential(-(dx * dx + dy * dy) * sharp) * strength
        }
    }

    private let light: StageLight
    private let lit: Double
    private let first, second, third, fourth, fifth: Lamp

    init(_ light: StageLight) {
        self.light = light
        let lit = smoothstep(-0.25, 0.3, light.day), u = light.day - 0.3, time = light.time
        self.lit = lit
        first = Lamp(x: -0.62 + 0.16 * sine(time * 0.23 + u * 3), y: -0.72 - 0.2 * u, sharp: 1.15, strength: 1.25)
        second = Lamp(x: 0.74 + 0.14 * cosine(time * 0.19), y: -0.42 + 0.9 * u, sharp: 1.35, strength: 1)
        third = Lamp(x: 0.5 + 0.2 * sine(time * 0.16 + 2), y: 0.86 - 1.15 * u + (1 - lit) * 0.75, sharp: 1.2, strength: 1.1)
        fourth = Lamp(x: -0.78 + 1.35 * u + 0.12 * cosine(time * 0.21), y: 0.92 - 0.35 * u + (1 - lit) * 0.9, sharp: 1.5, strength: 1)
        fifth = Lamp(x: 0.05 + 0.3 * sine(time * 0.13), y: 0.16 - 0.3 * u, sharp: 1.9, strength: 0.55)
    }

    /// 光の面の色と，光の当たっている割合
    func color(_ at: StagePoint, _ ripples: [StageRipple], _ palette: StagePalette) -> (Double, Double, Double, shown: Double) {
        let moved = ripples.isEmpty ? at : rippled(ripples, at, 46), time = light.time, seed = light.seed
        var x = clamped((moved.x - light.centerX) / max(light.width, 250), -1.25, 1.25)
        var y = clamped((moved.y - StageTheatre.center.y) / max(light.height, 200), -1.25, 1.25)
        let driftX = layered(x * 0.55 + time * 0.045, y * 0.55 + seed) - 0.47
        let driftY = layered(x * 0.55 + seed + 4, y * 0.55 - time * 0.04) - 0.47
        x += driftX * 1.15
        y += driftY * 1.15
        let w1 = first.light(x, y), w2 = second.light(x, y), w3 = third.light(x, y), w4 = fourth.light(x, y), w5 = fifth.light(x, y)
        let sum = w1 + w2 + w3 + w4 + w5 + 1e-4
        let night = clamped((w3 + w4) * 0.42 * (0.35 + lit))
        let shown = night + (1 - night) * lit
        func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ floor: Double) -> Double {
            let first = a * w1 + b * w2 + c * w3
            let color = (first + d * w4 + (b + c) / 2 * w5) / sum
            let dark = a * 0.085 + floor
            return dark + (color - dark) * shown
        }
        let (a, b, c, d) = (palette[0], palette[1], palette[2], palette[3])
        return (mix(a.red, b.red, c.red, d.red, 0.004), mix(a.green, b.green, c.green, d.green, 0.005), mix(a.blue, b.blue, c.blue, d.blue, 0.02), shown)
    }
}

/// 別の配色が，1 点から広がって替わる途中
struct StageFlood: Sendable {
    var x: Double
    var y: Double
    var radius: Double
    var to: StagePalette
}

extension StagePicture {
    /// 光の面を，area を覆う画像にする．cell は格子の幅．覆った範囲を返す
    mutating func paintSky(_ area: StageRect, cell: Double, _ light: StageLight, _ ripples: [StageRipple], _ from: StagePalette, _ flood: StageFlood?, _ spread: StageSpread) -> StageRect {
        let margin = 2
        let columns = Int((area.width / cell).rounded(.up)) + margin * 2, rows = Int((area.height / cell).rounded(.up)) + margin * 2
        let left = area.x - cell * Double(margin), top = area.y - cell * Double(margin), tones = light.tones()
        resize(columns, rows)
        paint(spread) { column, row in
            let at = StagePoint(left + (Double(column) + 0.5) * cell, top + (Double(row) + 0.5) * cell)
            var color = tones.color(at, ripples, from)
            if let flood {
                let wave = (stageNoise(at.x * 0.0026 + light.time * 0.2, at.y * 0.0026 + light.time * 0.2) - 0.5) * 260
                let share = smoothstep(190, -190, length(at.x - flood.x, at.y - flood.y) + wave - flood.radius)
                if share > 0 {
                    let next = tones.color(at, ripples, flood.to)
                    color.0 += (next.0 - color.0) * share
                    color.1 += (next.1 - color.1) * share
                    color.2 += (next.2 - color.2) * share
                }
            }
            let bright = 1 + light.flash * 0.22 * exponential(-length(at.x - light.centerX, at.y - StageTheatre.center.y) * 0.003)
            return StageColor(color.0 * bright, color.1 * bright, color.2 * bright, light.veil + (1 - light.veil) * color.shown)
        }
        return StageRect(left, top, Double(columns) * cell, Double(rows) * cell)
    }
}

/// 液体のかたまり
struct StageBlob: Sendable {
    var x = StageTheatre.center.x
    var y = StageTheatre.center.y
    var vx = 0.0
    var vy = 0.0
    var radius = 0.0
    var targetRadius = 0.0
    var goal = StageTheatre.center
    var pull = 0.0
    var drag = 6.0
    var wander = 0.0
    var growth = 9.0

    fileprivate func distance(_ p: StagePoint) -> Double {
        let tailX = -vx * 0.13, tailY = -vy * 0.13
        let dx = p.x - x, dy = p.y - y
        let square = tailX * tailX + tailY * tailY
        let along = clamped((dx * tailX + dy * tailY) / max(square, 1))
        let thin = 1 - 0.95 * power(along, 0.7)
        let share = smoothstep(0, radius * 2 + 1, square.squareRoot())
        return length(dx - tailX * along, dy - tailY * along) - radius * (1 + (thin - 1) * share)
    }
}

/// 角の丸い四角の縁までの距離(中が負)
func roundedDistance(_ p: StagePoint, _ center: StagePoint, _ halfWidth: Double, _ halfHeight: Double, _ corner: Double) -> Double {
    let x = abs(p.x - center.x) - halfWidth + corner, y = abs(p.y - center.y) - halfHeight + corner
    return length(max(x, 0), max(y, 0)) + min(max(x, y), 0) - corner
}

/// 液体の窓の形
struct StageShape: Sendable {
    static let corner = 18.0

    var blobs: [StageBlob]
    /// 窓の形になっている割合(0 はかたまり，1 は角の丸い四角)
    var united: Double
    /// 揺れの大きさ
    var sway: Double
    var time: Double
    var seed: Double
    var ripples: [StageRipple]
    /// カメラの動き(ずれと倍率)
    var shift: StagePoint
    var zoom: Double

    private func moved(_ at: StagePoint) -> StagePoint {
        let center = StageTheatre.center
        var p = StagePoint((at.x - center.x - shift.x) / zoom + center.x, (at.y - center.y - shift.y) / zoom + center.y)
        let swing = (1 - united) * sway
        if abs(swing) > 0.01 {
            let dx = stageNoise(p.x * 0.0052 + time * 0.5, p.y * 0.0052 + seed) - 0.5
            let dy = stageNoise(p.x * 0.0052 + seed, p.y * 0.0052 - time * 0.45) - 0.5
            p.x += dx * swing * 1.9
            p.y += dy * swing * 1.9
        }
        guard !ripples.isEmpty else { return p }
        let waved = rippled(ripples, at, 34)
        return StagePoint(p.x + waved.x - at.x, p.y + waved.y - at.y)
    }

    private var half: (width: Double, height: Double) {
        let grown = 1 + (united >= 0.5 ? (united - 1) * 0.16 : 0)
        return (StageTheatre.window.width / 2 * grown, StageTheatre.window.height / 2 * grown)
    }

    /// 縁までの距離(中が負)
    func distance(_ at: StagePoint) -> Double {
        let p = moved(at), size = half
        let window = roundedDistance(p, StageTheatre.center, size.width, size.height, Self.corner)
        let share = clamped(united)
        guard share < 1 else { return window }
        let width = 24 + 60 * clamped(sway * 0.01)
        var drops = 1e5
        for blob in blobs where blob.radius > 0.1 {
            let near = blob.distance(p)
            let x = max(width - abs(drops - near), 0) / width
            drops = min(drops, near) - x * x * width * 0.25
        }
        return drops + (window - drops) * share
    }

    /// 縁の折れ線．窓の形に落ち着いているときは，四角の縁を波のぶんだけ動かす．かたまりのときは，格子の上で縁を探す
    func outline(_ area: StageRect, cell: Double, _ spread: StageSpread) -> [[StagePoint]] {
        united >= 0.999 ? [windowOutline()] : contours(area, cell: cell, spread)
    }

    private func windowOutline() -> [StagePoint] {
        let center = StageTheatre.center, size = half, corner = Self.corner
        var points: [StagePoint] = []
        func side(_ from: StagePoint, _ to: StagePoint) {
            let steps = ripples.isEmpty ? 1 : max(1, Int((from.distance(to: to) / 9).rounded(.up)))
            for step in 0...steps {
                let t = Double(step) / Double(steps)
                points.append(StagePoint(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t))
            }
        }
        let right = center.x + size.width - corner, left = center.x - size.width + corner
        let bottom = center.y + size.height - corner, top = center.y - size.height + corner
        var last = StagePoint(left, top - corner)
        for (x, y, start) in [(right, top, -90.0), (right, bottom, 0), (left, bottom, 90), (left, top, 180)] {
            func round(_ step: Int) -> StagePoint {
                let angle = (start + 9 * Double(step)) * .pi / 180
                return StagePoint(x + corner * cosine(angle), y + corner * sine(angle))
            }
            side(last, round(0))
            for step in 0..<10 { side(round(step), round(step + 1)) }
            last = round(10)
        }
        // 縁の点が，波とカメラの動きでどこに見えるか(moved の逆．動きは小さいので 1 回の近似で足りる)
        return points.map {
            let p = moved($0)
            return StagePoint($0.x * 2 - p.x, $0.y * 2 - p.y)
        }
    }

    /// 距離が 0 になる線を，格子の上で探してつなぐ
    private func contours(_ area: StageRect, cell: Double, _ spread: StageSpread) -> [[StagePoint]] {
        let columns = Int((area.width / cell).rounded(.up)) + 1, rows = Int((area.height / cell).rounded(.up)) + 1
        @Sendable func place(_ column: Int, _ row: Int) -> StagePoint { StagePoint(area.x + Double(column) * cell, area.y + Double(row) * cell) }
        var values = [Double](repeating: 0, count: columns * rows)
        // 縁から遠い所は，粗い升目の真ん中の距離だけで，中か外かが決まる．揺れと波で距離が縮むぶんを見込んで，広めに調べる
        let block = 6, reach = cell * Double(block) * 0.75 * 2.6
        values.withUnsafeMutableBufferPointer { all in
            // 升目の段ごとに別の場所だけを書く
            nonisolated(unsafe) let all = all
            spread((rows + block - 1) / block) { step in
                let top = step * block
                for left in stride(from: 0, to: columns, by: block) {
                    let middle = distance(StagePoint(area.x + (Double(left) + Double(block - 1) / 2) * cell, area.y + (Double(top) + Double(block - 1) / 2) * cell))
                    let isFar = abs(middle) > reach
                    for row in top..<min(top + block, rows) {
                        for column in left..<min(left + block, columns) {
                            // 端は必ず外にして，線を閉じる
                            let isEdge = column == 0 || row == 0 || column + 1 == columns || row + 1 == rows
                            let value = isFar ? middle : distance(place(column, row))
                            all[row * columns + column] = isEdge ? max(value, 0.01) : value
                        }
                    }
                }
            }
        }
        // 線が横切る辺の番号: 横の辺は 2 × 点の番号，縦の辺は 2 × 点の番号 + 1
        func cross(_ edge: Int) -> StagePoint {
            let index = edge / 2, other = edge % 2 == 0 ? index + 1 : index + columns
            let a = values[index], b = values[other]
            let t = abs(a - b) < 1e-6 ? 0.5 : a / (a - b)
            let from = place(index % columns, index / columns), to = place(other % columns, other / columns)
            return StagePoint(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t)
        }
        var next: [Int: Int] = [:]
        for row in 0..<rows - 1 {
            for column in 0..<columns - 1 {
                let index = row * columns + column
                // 4 つの角がそろっている升目に，線は通らない
                let corner = values[index] < 0
                if (values[index + 1] < 0) == corner, (values[index + columns] < 0) == corner, (values[index + columns + 1] < 0) == corner { continue }
                let isInside = [values[index] < 0, values[index + 1] < 0, values[index + columns + 1] < 0, values[index + columns] < 0]
                // 上・右・下・左の辺
                let edges = [index * 2, (index + 1) * 2 + 1, (index + columns) * 2, index * 2 + 1]
                // 中から外へ替わる辺と，外から中へ替わる辺を，回りながらつなぐ
                for leave in 0..<4 where isInside[leave] && !isInside[(leave + 1) % 4] {
                    if let enter = (1..<4).map({ (leave + $0) % 4 }).first(where: { !isInside[$0] && isInside[($0 + 1) % 4] }) { next[edges[enter]] = edges[leave] }
                }
            }
        }
        var lines: [[StagePoint]] = []
        while let start = next.keys.first {
            var line: [StagePoint] = [], edge = start
            while let following = next.removeValue(forKey: edge) {
                line.append(cross(edge))
                edge = following
            }
            if line.count > 2 { lines.append(line) }
        }
        return lines
    }
}
