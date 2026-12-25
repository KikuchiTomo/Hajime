/// ぼかした字．字の輪郭を小さい絵にしてぼかし，段ごとに 1 枚の絵に並べておく．
/// ぼけた字は細かい所が見えないので，小さい絵を引き伸ばしても粗く見えない(Windows と Linux の show::soft と同じ式)

/// 何度も描く 1 枚の絵(ぼかした字を並べたもの．濃さだけを使う)．中身は作ったあと変えないので，描く側は参照ごとに，作った絵を覚えておける
public final class StageSpriteSheet: Sendable {
    public let picture: StagePicture

    init(_ picture: StagePicture) {
        self.picture = picture
    }
}

/// sheet の一部(濃さだけを使う)を，place で移した 1 × 1 の四角に，color で塗る
public struct StageSprite: Sendable, Equatable {
    /// 絵の中の左・上・幅・高さ(ピクセル)
    public var from: StageRect
    public var place: StageAffine
    public var color: StageColor
}

/// ぼかした字の一覧
final class StageSoftSheet {
    /// ぼかす段(字の大きさを 1 とした標準偏差)
    private static let levels = [0.03, 0.07, 0.13, 0.22, 0.34]
    /// 1 字を入れるます目の 1 辺(ピクセル)と，それに入る広さ(字の大きさの倍率)
    private static let cell = 64
    private static let reach = 2.4

    let sprites: StageSpriteSheet
    private let characters: [Character]
    /// ます目ごとの，透明でない所(ます目の中の左・上・幅・高さ．まわりに透明な 1 ピクセルを残す)．字の段 × levels + ぼけの段の順
    private let inked: [(x: Int, y: Int, width: Int, height: Int)?]

    init(_ face: StageFace, _ characters: some Sequence<Character>) {
        var known: [Character] = []
        for character in characters where !known.contains(character) { known.append(character) }
        let cell = Self.cell, levels = Self.levels, scale = Self.reach / Double(cell)
        var picture = StagePicture()
        picture.resize(cell * levels.count, cell * max(known.count, 1))
        var inked = [(x: Int, y: Int, width: Int, height: Int)?](repeating: nil, count: levels.count * known.count)
        for (row, character) in known.enumerated() {
            guard let glyph = face.glyph(character) else { continue }
            let lines = flatten(glyph.outline)
            let sharp = coverage(lines, cell) { x, y in
                (x * scale - Self.reach / 2 + glyph.advance / 2, y * scale - Self.reach / 2 - face.middle)
            }
            for (level, deviation) in levels.enumerated() {
                let soft = blurred(sharp, cell, deviation / scale)
                for (index, value) in soft.enumerated() {
                    let x = index % cell, y = index / cell
                    // ます目の縁で切れないよう，端へ向けて消す
                    let edge = min(x, y, cell - 1 - x, cell - 1 - y)
                    picture.set(level * cell + x, row * cell + y, 1, 1, 1, value * min(Double(edge) / 7, 1))
                }
                inked[row * levels.count + level] = Self.inked(picture, level * cell, row * cell)
            }
        }
        sprites = StageSpriteSheet(picture)
        self.characters = known
        self.inked = inked
    }

    /// picture の (left, top) から cell × cell の中で，透明でない所を囲む四角．まわりに 1 ピクセルの透明を残す(引き伸ばしたときの縁を，切り詰める前と同じにする)
    private static func inked(_ picture: StagePicture, _ left: Int, _ top: Int) -> (x: Int, y: Int, width: Int, height: Int)? {
        var low = (x: cell, y: cell), high = (x: 0, y: 0)
        for y in 0..<cell {
            for x in 0..<cell where picture.pixels[((top + y) * picture.width + left + x) * 4 + 3] > 0 {
                low = (min(low.x, x), min(low.y, y))
                high = (max(high.x, x), max(high.y, y))
            }
        }
        guard low.x <= high.x else { return nil }
        let x = max(low.x - 1, 0), y = max(low.y - 1, 0)
        return (x, y, min(high.x + 2, cell) - x, min(high.y + 2, cell) - y)
    }

    /// character を (x, y) を中心に，大きさ (wide, tall)・傾き turn・ぼけ blur で置く．段のあいだは 2 枚を重ねて，なめらかにつなぐ．
    /// 濃さは color の濃さの 2 乗(薄い字ほど，ぼけるとさらに薄く見せる．了承を得た見本の見た目)に，段の割合を掛けたもの
    func put(_ out: inout [StageSprite], _ character: Character, _ x: Double, _ y: Double, wide: Double, tall: Double, turn: Double, blur: Double, _ color: StageColor) {
        guard let row = characters.firstIndex(of: character) else { return }
        let levels = Self.levels, cell = Double(Self.cell)
        let above = levels.firstIndex { $0 > blur } ?? levels.count
        let parts: [(level: Int, share: Double)]
        switch above {
        case 0: parts = [(0, 1)]
        case levels.count: parts = [(above - 1, 1)]
        default:
            let share = (blur - levels[above - 1]) / (levels[above] - levels[above - 1])
            parts = [(above - 1, 1 - share), (above, share)]
        }
        let centered = StageAffine.turned(x, y, wide * Self.reach, tall * Self.reach, turn)
        for (level, share) in parts where share * color.alpha > 0.004 {
            // 透明な所は塗らない(ます目の中の，字の見える所だけを置く)
            guard let inked = inked[row * levels.count + level] else { continue }
            let corner = centered.apply(Double(inked.x) / cell - 0.5, Double(inked.y) / cell - 0.5)
            let across = Double(inked.width) / cell, down = Double(inked.height) / cell
            out.append(StageSprite(from: StageRect(Double(level * Self.cell + inked.x), Double(row * Self.cell + inked.y), Double(inked.width), Double(inked.height)),
                                   place: StageAffine(a: centered.a * across, b: centered.b * across, c: centered.c * down, d: centered.d * down, dx: corner.x, dy: corner.y),
                                   color: color.opacity(color.alpha * share)))
        }
    }
}

/// 輪郭を直線だけにする
private func flatten(_ outline: StageOutline) -> [[StagePoint]] {
    var lines: [[StagePoint]] = []
    for segment in outline.segments {
        switch segment {
        case .move(let point): lines.append([point])
        case .line(let point): if !lines.isEmpty { lines[lines.count - 1].append(point) }
        case .curve(let control, let point):
            guard let from = lines.last?.last else { continue }
            for step in 1...6 {
                let t = Double(step) / 6, v = 1 - t
                lines[lines.count - 1].append(StagePoint(v * v * from.x + 2 * v * t * control.x + t * t * point.x, v * v * from.y + 2 * v * t * control.y + t * t * point.y))
            }
        case .close: break
        }
    }
    return lines
}

/// (x, y) が輪郭の内側か
private func inside(_ lines: [[StagePoint]], _ x: Double, _ y: Double) -> Bool {
    var winding = 0
    for line in lines {
        for index in line.indices {
            let a = line[index], b = line[(index + 1) % line.count]
            if (a.y <= y) != (b.y <= y), a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) > x { winding += b.y > a.y ? 1 : -1 }
        }
    }
    return winding != 0
}

/// 1 字の形を cell × cell のます目に塗った濃さ(1 ます 4 × 4 の点で数える)．横の 1 列ずつ，輪郭を横切る所から求める
private func coverage(_ lines: [[StagePoint]], _ cell: Int, _ toGlyph: (Double, Double) -> (Double, Double)) -> [Double] {
    let parts = 4
    var sharp = [Double](repeating: 0, count: cell * cell)
    for row in 0..<cell * parts {
        let y = (Double(row) + 0.5) / Double(parts), glyphY = toGlyph(0, y).1
        var found: [(x: Double, turn: Int)] = []
        for line in lines {
            for index in line.indices {
                let a = line[index], b = line[(index + 1) % line.count]
                if (a.y <= glyphY) != (b.y <= glyphY) { found.append((a.x + (glyphY - a.y) / (b.y - a.y) * (b.x - a.x), b.y > a.y ? 1 : -1)) }
            }
        }
        found.sort { $0.x < $1.x }
        // 左から順に，横切った向きを足していく．閉じた輪郭なので，左の和が 0 でなければ内側
        var next = 0, winding = 0
        for column in 0..<cell * parts {
            let glyphX = toGlyph((Double(column) + 0.5) / Double(parts), y).0
            while next < found.count, found[next].x <= glyphX {
                winding += found[next].turn
                next += 1
            }
            if winding != 0 { sharp[row / parts * cell + column / parts] += 1 / Double(parts * parts) }
        }
    }
    return sharp
}

/// 縦と横に分けてぼかす(デバッグ版でも遅くならないよう，添え字の確かめを省いた書き方にする)
private func blurred(_ source: [Double], _ cell: Int, _ deviation: Double) -> [Double] {
    let reach = Int((deviation * 3).rounded(.up))
    let weights = (-reach...reach).map { exponential(-power(Double($0) / deviation, 2) / 2) }
    let total = weights.reduce(0, +)
    func pass(_ source: [Double], across: Bool) -> [Double] {
        var out = [Double](repeating: 0, count: cell * cell)
        source.withUnsafeBufferPointer { from in
            weights.withUnsafeBufferPointer { weight in
                out.withUnsafeMutableBufferPointer { to in
                    var index = 0
                    while index < cell * cell {
                        let x = index % cell, y = index / cell, at = across ? x : y
                        var sum = 0.0, offset = max(-reach, -at)
                        let last = min(reach, cell - 1 - at), step = across ? 1 : cell
                        while offset <= last {
                            sum += from[index + offset * step] * weight[offset + reach]
                            offset += 1
                        }
                        to[index] = sum / total
                        index += 1
                    }
                }
            }
        }
        return out
    }
    return pass(pass(source, across: true), across: false)
}

/// 字の画の中で，縁からいちばん遠い所(字の大きさを 1 とした位置と，縁までの距離)
func stageHeart(_ glyph: StageFace.Glyph, _ face: StageFace) -> (x: Double, y: Double, distance: Double) {
    let grid = 90, lines = flatten(glyph.outline)
    var best = (x: glyph.advance / 2, y: -face.middle, distance: 0.0)
    for row in 0..<grid {
        for column in 0..<grid {
            let x = glyph.advance * (Double(column) + 0.5) / Double(grid), y = -face.middle - 0.6 + 1.2 * (Double(row) + 0.5) / Double(grid)
            guard inside(lines, x, y) else { continue }
            var near = Double.greatestFiniteMagnitude
            for line in lines {
                for index in line.indices {
                    let a = line[index], b = line[(index + 1) % line.count], dx = b.x - a.x, dy = b.y - a.y
                    let t = clamped(((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9))
                    near = min(near, length(a.x + dx * t - x, a.y + dy * t - y))
                }
            }
            if near > best.distance { best = (x, y, near) }
        }
    }
    return best
}
