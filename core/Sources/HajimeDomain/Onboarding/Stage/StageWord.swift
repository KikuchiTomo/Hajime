/// 光の面に載せる大きい字．字が替わるときは，前の字と次の字の縁までの距離を混ぜ，溶けるように形を変える．
/// 替わり終えたら，輪郭をそのまま塗る(ぼやけない)
struct StageWord {
    /// 字を置く所(題・始める・ライブ変換)
    enum Place {
        case done, hero, live

        /// 字を混ぜる領域
        var area: StageRect {
            switch self {
            case .done: StageRect(150, 60, 900, 250)
            case .hero: StageRect(150, 305, 900, 250)
            case .live: StageRect(150, 250, 900, 250)
            }
        }

        var left: Double {
            switch self {
            case .done: 38
            case .hero: 50
            case .live: 44
            }
        }

        var size: Double {
            switch self {
            case .done: 96
            case .hero: 200
            case .live: 152
            }
        }
    }

    private static let cell = 2.0
    private static let columns = 450
    private static let rows = 125
    /// 縁までの距離を数える上限(格子の数)
    private static let reach: Float = 15
    private static let spacing = -0.055
    private static let ink = StageColor(1, 0.994, 0.984)

    private(set) var text = ""
    private(set) var place = Place.hero
    private var from = [Float](repeating: reach, count: columns * rows)
    private var to = [Float](repeating: reach, count: columns * rows)
    private var share = StageSpring(1, 260, 27)
    private var jitter = 1.0
    private var picture = StagePicture()

    /// 動かさずに見せる
    mutating func set(_ faces: StageFaces, _ text: String, _ place: Place) {
        to = Self.distances(faces, text, place)
        self.text = text
        self.place = place
        share.set(1)
    }

    mutating func say(_ faces: StageFaces, _ text: String, _ place: Place, slowly: Bool) {
        from = self.place == place ? to : [Float](repeating: Self.reach, count: Self.columns * Self.rows)
        to = Self.distances(faces, text, place)
        self.text = text
        self.place = place
        share.set(0)
        share.tune(1, slowly ? 58 : 330, slowly ? 12.5 : 27)
        jitter = slowly ? 1 : 0.55
    }

    mutating func step(_ seconds: Double) {
        share.step(seconds / 2)
        share.step(seconds / 2)
        if !share.isMoving { share.set(1) }
    }

    var isMoving: Bool { share.value != 1 || share.speed != 0 }

    mutating func paint(_ canvas: any StageCanvas, _ faces: StageFaces, time: Double) {
        let area = place.area
        guard isMoving else {
            StageType(face: faces.heavy, size: place.size, spacing: Self.spacing).draw(canvas, text, left: area.x + place.left, middle: area.midY, Self.ink)
            return
        }
        let share = clamped(self.share.value)
        let shake = max(4 * share * (1 - share), 0) * jitter
        picture.resize(Self.columns, Self.rows)
        from.withUnsafeBufferPointer { from in
            to.withUnsafeBufferPointer { to in
                for row in 0..<Self.rows {
                    for column in 0..<Self.columns {
                        var x = Double(column), y = Double(row)
                        if shake > 0.01 {
                            let px = (area.x + x * Self.cell) * 0.008, py = (area.y + y * Self.cell) * 0.008
                            x += (stageNoise(px + time * 1.2, py + time * 1.2) - 0.5) * shake * 0.03 * Double(Self.columns)
                            y += (stageNoise(px - time * 1.1 + 4, py - time * 1.1 + 4) - 0.5) * shake * 0.1 * Double(Self.rows)
                        }
                        let before = Self.sample(from, x, y), after = Self.sample(to, x, y)
                        let distance = (before + (after - before) * share) * Self.cell - shake * 5
                        picture.set(column, row, Self.ink.red, Self.ink.green, Self.ink.blue, smoothstep(1, -1, distance))
                    }
                }
            }
        }
        canvas.fill(picture, in: area, shape: nil)
    }

    private static func sample(_ values: UnsafeBufferPointer<Float>, _ x: Double, _ y: Double) -> Double {
        guard x >= 0, y >= 0, x < Double(columns - 1), y < Double(rows - 1) else { return Double(reach) }
        let column = Int(x), row = Int(y), at = row * columns + column
        let fx = Float(x) - Float(column), fy = Float(y) - Float(row)
        let top = values[at] + (values[at + 1] - values[at]) * fx
        let bottom = values[at + columns] + (values[at + columns + 1] - values[at + columns]) * fx
        return Double(top + (bottom - top) * fy)
    }

    /// 字の縁までの距離(中が負．格子の数)
    private static func distances(_ faces: StageFaces, _ text: String, _ place: Place) -> [Float] {
        guard !text.isEmpty else { return [Float](repeating: reach, count: columns * rows) }
        var x = place.left / cell
        let scale = place.size / cell, middle = Double(rows) / 2 + faces.heavy.middle * scale
        // 輪郭を短い線に分け，行ごとに横切る所を集める(巻いた数が 0 でない所が字の中)
        var crossings = [[(x: Double, winding: Int)]](repeating: [], count: rows)
        func edge(_ from: StagePoint, _ to: StagePoint) {
            let (top, bottom, winding) = from.y < to.y ? (from, to, 1) : (to, from, -1)
            var row = Int(max((top.y - 0.5).rounded(.up), 0))
            while row < rows, Double(row) + 0.5 < bottom.y {
                let t = (Double(row) + 0.5 - top.y) / (bottom.y - top.y)
                crossings[row].append((top.x + (bottom.x - top.x) * t, winding))
                row += 1
            }
        }
        for character in text {
            guard let glyph = faces.heavy.glyph(character) else { continue }
            func at(_ point: StagePoint) -> StagePoint { StagePoint(x + point.x * scale, middle + point.y * scale) }
            var start = StagePoint(0, 0), last = StagePoint(0, 0)
            for segment in glyph.outline.segments {
                switch segment {
                case .move(let point):
                    start = at(point)
                    last = start
                case .line(let point):
                    edge(last, at(point))
                    last = at(point)
                case .curve(let control, let end):
                    let control = at(control), next = at(end), from = last
                    for step in 1...6 {
                        let t = Double(step) / 6, u = 1 - t
                        let point = StagePoint(u * u * from.x + 2 * u * t * control.x + t * t * next.x, u * u * from.y + 2 * u * t * control.y + t * t * next.y)
                        edge(last, point)
                        last = point
                    }
                case .close:
                    edge(last, start)
                    last = start
                }
            }
            x += (glyph.advance + spacing) * scale
        }
        var inside = [Bool](repeating: false, count: columns * rows)
        for row in 0..<rows {
            let found = crossings[row].sorted { $0.x < $1.x }
            var winding = 0
            for index in found.indices.dropLast() {
                winding += found[index].winding
                guard winding != 0 else { continue }
                let from = Int(max((found[index].x - 0.5).rounded(.up), 0)), to = min(Int(max((found[index + 1].x - 0.5).rounded(.up), 0)), columns)
                for column in from..<max(from, to) { inside[row * columns + column] = true }
            }
        }
        let outer = spread(inside, to: true), inner = spread(inside, to: false)
        return outer.indices.map { index in
            let far = min(outer[index].squareRoot(), reach) - min(inner[index].squareRoot(), reach)
            return far + (outer[index] > 0 ? -0.5 : 0.5)
        }
    }

    /// いちばん近い，値が target の格子までの距離の 2 乗(縦と横に 1 回ずつ，放物線の下側をたどる)
    private static func spread(_ inside: [Bool], to target: Bool) -> [Float] {
        var values = inside.map { $0 == target ? Float(0) : 1e6 }
        func pass(_ count: Int, _ length: Int, _ index: (Int, Int) -> Int) {
            var line = [Float](repeating: 0, count: length), roots = [Int](repeating: 0, count: length), bounds = [Float](repeating: 0, count: length + 1)
            for item in 0..<count {
                for step in 0..<length { line[step] = values[index(item, step)] }
                var last = 0
                roots[0] = 0
                bounds[0] = -.greatestFiniteMagnitude
                bounds[1] = .greatestFiniteMagnitude
                for at in 1..<length {
                    while true {
                        let root = roots[last]
                        let meet = ((line[at] + Float(at * at)) - (line[root] + Float(root * root))) / Float(2 * (at - root))
                        if meet <= bounds[last], last > 0 {
                            last -= 1
                            continue
                        }
                        last += 1
                        roots[last] = at
                        bounds[last] = meet
                        bounds[last + 1] = .greatestFiniteMagnitude
                        break
                    }
                }
                var root = 0
                for step in 0..<length {
                    while bounds[root + 1] < Float(step) { root += 1 }
                    let away = Float(step - roots[root])
                    values[index(item, step)] = away * away + line[roots[root]]
                }
            }
        }
        pass(columns, rows) { $1 * columns + $0 }
        pass(rows, columns) { $0 * columns + $1 }
        return values
    }
}
