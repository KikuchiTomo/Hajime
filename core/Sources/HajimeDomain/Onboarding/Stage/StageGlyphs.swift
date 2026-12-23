/// 同梱の書体(LINE Seed JP．使う字だけに絞った TrueType)から，字の輪郭と送り幅を読む．
/// 輪郭のまま塗るので，OS によらず同じ形になり，回す・傾ける・切り分けるといった動きにそのまま使える．
/// 壊れたファイルでも落ちないよう，範囲の外は読まずに空の字にする
public final class StageFace {
    struct Glyph {
        var advance: Double
        var outline: StageOutline
    }

    private let data: [UInt8]
    private let units: Double
    /// 上下の真ん中からベースラインまで(em)
    let middle: Double
    private let hasLongOffsets: Bool
    private let loca, glyf, hmtx, glyphCount, metricCount: Int
    private let characters: [UInt32: Int]
    private var glyphs: [Character: Glyph?] = [:]

    public init?(_ data: [UInt8]) {
        self.data = data
        guard let head = Self.table(data, "head"), let hhea = Self.table(data, "hhea"), let maxp = Self.table(data, "maxp"),
              let loca = Self.table(data, "loca"), let glyf = Self.table(data, "glyf"), let hmtx = Self.table(data, "hmtx"),
              let cmap = Self.table(data, "cmap"), let units = Self.u16(data, head + 18), units > 0, let long = Self.u16(data, head + 50),
              let ascent = Self.i16(data, hhea + 4), let descent = Self.i16(data, hhea + 6), let metrics = Self.u16(data, hhea + 34),
              let count = Self.u16(data, maxp + 4) else { return nil }
        self.units = Double(units)
        middle = (Double(ascent) + Double(descent)) / Double(units) / 2
        hasLongOffsets = long != 0
        (self.loca, self.glyf, self.hmtx) = (loca, glyf, hmtx)
        glyphCount = count
        metricCount = max(metrics, 1)
        characters = Self.characters(data, cmap)
        guard !characters.isEmpty else { return nil }
    }

    private static func u16(_ data: [UInt8], _ at: Int) -> Int? {
        guard at >= 0, at + 2 <= data.count else { return nil }
        return Int(data[at]) << 8 | Int(data[at + 1])
    }

    private static func i16(_ data: [UInt8], _ at: Int) -> Int? { u16(data, at).map { $0 >= 0x8000 ? $0 - 0x10000 : $0 } }

    private static func u32(_ data: [UInt8], _ at: Int) -> Int? {
        guard let high = u16(data, at), let low = u16(data, at + 2) else { return nil }
        return high << 16 | low
    }

    private static func table(_ data: [UInt8], _ name: String) -> Int? {
        guard let count = u16(data, 4) else { return nil }
        let name = Array(name.utf8)
        for index in 0..<count {
            let record = 12 + index * 16
            guard record + 16 <= data.count else { return nil }
            if Array(data[record..<record + 4]) == name { return u32(data, record + 8) }
        }
        return nil
    }

    /// 文字の番号から字の番号を引く表(形式 4 と 12)
    private static func characters(_ data: [UInt8], _ cmap: Int) -> [UInt32: Int] {
        var found: [UInt32: Int] = [:]
        for index in 0..<(u16(data, cmap + 2) ?? 0) {
            guard let offset = u32(data, cmap + 4 + index * 8 + 4), let format = u16(data, cmap + offset) else { continue }
            let at = cmap + offset
            if format == 4 {
                let segments = (u16(data, at + 6) ?? 0) / 2
                let (ends, starts) = (at + 14, at + 16 + segments * 2)
                let (deltas, ranges) = (starts + segments * 2, starts + segments * 4)
                for segment in 0..<segments {
                    guard let end = u16(data, ends + segment * 2), let start = u16(data, starts + segment * 2), start <= end,
                          let delta = u16(data, deltas + segment * 2), let range = u16(data, ranges + segment * 2) else { continue }
                    for code in start...end where code != 0xFFFF {
                        var glyph = 0
                        if range == 0 {
                            glyph = (code + delta) & 0xFFFF
                        } else if let value = u16(data, ranges + segment * 2 + range + (code - start) * 2), value != 0 {
                            glyph = (value + delta) & 0xFFFF
                        }
                        if glyph != 0 { found[UInt32(code)] = glyph }
                    }
                }
            } else if format == 12 {
                for group in 0..<(u32(data, at + 12) ?? 0) {
                    let record = at + 16 + group * 12
                    guard let start = u32(data, record), let end = u32(data, record + 4), let glyph = u32(data, record + 8), start <= end, end - start < 0x10000 else { break }
                    for code in start...end { found[UInt32(code)] = glyph + code - start }
                }
            }
        }
        return found
    }

    func glyph(_ character: Character) -> Glyph? {
        if let known = glyphs[character] { return known }
        let made = read(character)
        glyphs[character] = made
        return made
    }

    private func read(_ character: Character) -> Glyph? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first, let index = characters[scalar.value],
              let advance = Self.u16(data, hmtx + min(index, metricCount - 1) * 4) else { return nil }
        var segments: [StageSegment] = []
        contours(index, StageAffine(a: 1, b: 0, c: 0, d: 1, dx: 0, dy: 0), depth: 0, into: &segments)
        return Glyph(advance: Double(advance) / units, outline: StageOutline(segments))
    }

    private func range(_ index: Int) -> Range<Int>? {
        guard index < glyphCount else { return nil }
        func offset(_ at: Int) -> Int? { hasLongOffsets ? Self.u32(data, loca + at * 4) : Self.u16(data, loca + at * 2).map { $0 * 2 } }
        guard let start = offset(index), let end = offset(index + 1), start < end, glyf + end <= data.count else { return nil }
        return glyf + start..<glyf + end
    }

    /// index の字の輪郭を，matrix で移して加える．部品を組み合わせた字は，部品ごとに読む
    private func contours(_ index: Int, _ matrix: StageAffine, depth: Int, into out: inout [StageSegment]) {
        guard let range = range(index), let count = Self.i16(data, range.lowerBound) else { return }
        guard count < 0 else { return simple(range, count, matrix, into: &out) }
        guard depth < 6 else { return }
        var at = range.lowerBound + 10
        while true {
            guard let flags = Self.u16(data, at), let part = Self.u16(data, at + 2), at + 6 <= range.upperBound else { return }
            at += 4
            var (x, y) = (0.0, 0.0)
            if flags & 0x0001 != 0 {
                (x, y) = (Double(Self.i16(data, at) ?? 0), Double(Self.i16(data, at + 2) ?? 0))
                at += 4
            } else {
                (x, y) = (Double(Int8(bitPattern: data[at])), Double(Int8(bitPattern: data[at + 1])))
                at += 2
            }
            // 位置を点の番号で決める部品は，ずらさずに置く
            if flags & 0x0002 == 0 { (x, y) = (0, 0) }
            func fixed(_ at: Int) -> Double { Double(Self.i16(data, at) ?? 0) / 16384 }
            var (pa, pb, pc, pd) = (1.0, 0.0, 0.0, 1.0)
            if flags & 0x0008 != 0 {
                (pa, pd) = (fixed(at), fixed(at))
                at += 2
            } else if flags & 0x0040 != 0 {
                (pa, pd) = (fixed(at), fixed(at + 2))
                at += 4
            } else if flags & 0x0080 != 0 {
                (pa, pb, pc, pd) = (fixed(at), fixed(at + 2), fixed(at + 4), fixed(at + 6))
                at += 8
            }
            let m = matrix
            let joined = StageAffine(a: m.a * pa + m.c * pb, b: m.b * pa + m.d * pb, c: m.a * pc + m.c * pd, d: m.b * pc + m.d * pd,
                                     dx: m.a * x + m.c * y + m.dx, dy: m.b * x + m.d * y + m.dy)
            contours(part, joined, depth: depth + 1, into: &out)
            if flags & 0x0020 == 0 { return }
        }
    }

    private func simple(_ range: Range<Int>, _ count: Int, _ matrix: StageAffine, into out: inout [StageSegment]) {
        let base = range.lowerBound
        let ends = (0..<count).compactMap { Self.u16(data, base + 10 + $0 * 2) }
        guard ends.count == count, let last = ends.last, let skipped = Self.u16(data, base + 10 + count * 2) else { return }
        let total = last + 1
        var at = base + 12 + count * 2 + skipped
        var flags: [UInt8] = []
        while flags.count < total {
            guard at < range.upperBound else { return }
            let flag = data[at]
            at += 1
            flags.append(flag)
            if flag & 0x08 != 0 {
                guard at < range.upperBound else { return }
                for _ in 0..<data[at] { flags.append(flag) }
                at += 1
            }
        }
        func axis(_ short: UInt8, _ same: UInt8) -> [Double]? {
            var value = 0
            var values: [Double] = []
            for flag in flags.prefix(total) {
                if flag & short != 0 {
                    guard at < range.upperBound else { return nil }
                    value += flag & same != 0 ? Int(data[at]) : -Int(data[at])
                    at += 1
                } else if flag & same == 0 {
                    guard let delta = Self.i16(data, at) else { return nil }
                    value += delta
                    at += 2
                }
                values.append(Double(value))
            }
            return values
        }
        guard let xs = axis(0x02, 0x10), let ys = axis(0x04, 0x20) else { return }
        // 画面は下が正なので，上下を返す
        func place(_ index: Int) -> StagePoint {
            let point = matrix.apply(xs[index], ys[index])
            return StagePoint(point.x / units, -point.y / units)
        }
        func between(_ a: StagePoint, _ b: StagePoint) -> StagePoint { StagePoint((a.x + b.x) / 2, (a.y + b.y) / 2) }
        var start = 0
        for end in ends {
            guard end >= start, end < total else { return }
            let count = end - start + 1
            func point(_ step: Int) -> StagePoint { place(start + step % count) }
            func isOn(_ step: Int) -> Bool { flags[start + step % count] & 1 != 0 }
            // 曲線の上の点から始める．1 つも無ければ，最初の 2 つの制御点の真ん中から始める
            let first = (0..<count).first(where: isOn)
            let from = first ?? 0
            let origin = first.map(point) ?? between(point(0), point(count - 1))
            out.append(.move(origin))
            var control: StagePoint?
            for step in first == nil ? 0..<count : 1..<count + 1 {
                let next = point(from + step)
                switch (control, isOn(from + step)) {
                case (nil, true): out.append(.line(next))
                case (nil, false): control = next
                case (let held?, true):
                    out.append(.curve(held, next))
                    control = nil
                case (let held?, false):
                    out.append(.curve(held, between(held, next)))
                    control = next
                }
            }
            if let held = control { out.append(.curve(held, origin)) }
            out.append(.close)
            start = end + 1
        }
    }
}

/// 舞台で使う 2 つの太さ
public struct StageFaces {
    public let heavy: StageFace
    public let bold: StageFace

    public init?(heavy: [UInt8], bold: [UInt8]) {
        guard let heavy = StageFace(heavy), let bold = StageFace(bold) else { return nil }
        self.heavy = heavy
        self.bold = bold
    }
}

/// 同梱の書体で組む 1 行
struct StageType {
    let face: StageFace
    let size: Double
    var spacing = 0.0

    func width(_ text: String) -> Double {
        let advances = text.compactMap { face.glyph($0)?.advance }
        return advances.reduce(0, +) * size + spacing * size * Double(max(advances.count - 1, 0))
    }

    @discardableResult
    func draw(_ canvas: any StageCanvas, _ text: String, left: Double, middle: Double, _ color: StageColor) -> Double {
        var x = left
        for character in text {
            guard let glyph = face.glyph(character) else { continue }
            canvas.fill(glyph.outline, .placed(x, middle + face.middle * size, size), color)
            x += (glyph.advance + spacing) * size
        }
        return x
    }

    func center(_ canvas: any StageCanvas, _ text: String, at x: Double, middle: Double, _ color: StageColor) {
        draw(canvas, text, left: x - width(text) / 2, middle: middle, color)
    }

    /// 1 字ずつ，ばらばらの所から集まって出る．elapsed は見せ始めてからのミリ秒
    func gather(_ canvas: any StageCanvas, _ text: String, left: Double, middle: Double, _ color: StageColor, elapsed: Double) {
        var x = left
        for (index, character) in text.enumerated() {
            guard let glyph = face.glyph(character) else { continue }
            let delay = 110 + Double(index) * 32 + scatter(index, 1) * 80
            let t = clamped((elapsed - delay) / (800 + scatter(index, 2) * 400))
            let rest = 1 - StageEasing(0.16, 1.18, 0.3, 1)(t)
            let angle = (scatter(index, 7) * 16 - 8) * .pi / 180 * rest
            let dx = (scatter(index, 3) * 26 - 6) * rest, dy = (18 + scatter(index, 4) * 26) * rest
            canvas.fill(glyph.outline, .turned(x + dx, middle + face.middle * size + dy, size, size, angle), color.opacity(min(t / 0.45, 1)))
            x += (glyph.advance + spacing) * size
        }
    }
}

/// 置いた乱れ(字や部品ごとの遅れ．同じ番号なら同じ値)
func scatter(_ index: Int, _ kind: Int) -> Double {
    let value = sine(Double(index) * 12.99 + Double(kind) * 78.2 + 97) * 43758.547
    return value - value.rounded(.down)
}
