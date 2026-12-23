/// 始まりの場面: 文字の列が 1 本の帯になり，ひねりながら画面を 1 周して，「はじめる」を書く．
/// カーソルが通ると，書いた字が「始める」になって起き上がる
final class StageRibbon {
    private static let song = Array("いろはにほへとちりぬるをわかよたれそつねならむうゐのおくやまけふこえてあさきゆめみしゑひもせす")
    private static let lines = 11
    private static let length = 118
    private static let pitch = 17.0
    /// 書き終えるまでの秒
    private static let writing = 3.15
    private static let titleSize = 200.0
    private static let titleMiddle = 430.0
    /// 字を切り分ける短冊の幅
    private static let strip = 5.0

    private struct Piece {
        var outline: StageOutline
        var lane: Double
        var back: Double
        var landing: Double
        var height: Double
        var x = 0.0
        var y = 0.0
        var depth = 0.0
        var turn = 0.0
        var twist = 1.0
        var size = 0.0
        var alpha = 0.0
    }

    private typealias Title = [(outline: StageOutline, left: Double, width: Double)]

    private var pieces: [Piece] = []
    private var path: [(x: Double, y: Double, angle: Double)] = []
    private var entrance = 0.0
    private let run: Double
    private let twist: Double
    private var time = 0.0
    private var head = 0.0
    private var pen = 0.0
    private var sweepTime: Double?
    var showsCaret = false
    private let before: Title
    private let after: Title
    private let middle: Double

    init(_ faces: StageFaces, _ chance: inout StageChance) {
        // 帯の通り道．左の下から入り，大きく 1 周して，字を書く行に入る．形は毎回少し変わる
        let plan: [(Double, Double, Double, Double)] = [
            (-700, 0, 760, 60), (-120, 0, 700, 50), (330, 50, 330, 40), (760, 50, 150, 30), (1090, 30, 330, 40), (860, 50, 610, 25),
            (430, 50, 620, 25), (70, 20, 540, 20), (60, 15, 440, 0), (260, 0, 428, 0), (640, 0, 430, 0), (1300, 0, 430, 0),
        ]
        var knots: [StagePoint] = []
        for (x, dx, y, dy) in plan { knots.append(StagePoint(chance.around(x, dx), chance.around(y, dy))) }
        var rough: [(x: Double, y: Double, length: Double)] = []
        for index in 1..<knots.count - 2 {
            for step in 0..<40 {
                let t = Double(step) / 40
                func curve(_ part: KeyPath<StagePoint, Double>) -> Double {
                    let a = knots[index - 1][keyPath: part], b = knots[index][keyPath: part], c = knots[index + 1][keyPath: part], d = knots[index + 2][keyPath: part]
                    let first = 2 * b + (c - a) * t
                    let second = (2 * a - 5 * b + 4 * c - d) * t * t
                    let third = (3 * b - a - 3 * c + d) * t * t * t
                    return 0.5 * (first + second + third)
                }
                let x = curve(\.x), y = curve(\.y)
                let traveled = rough.last.map { $0.length + HajimeDomain.length(x - $0.x, y - $0.y) } ?? 0
                if entrance == 0, rough.count > 300, x > 190 { entrance = traveled }
                rough.append((x, y, traveled))
            }
        }
        // 同じ間隔に並べ直す(6 ピクセルごと)
        var at = 1, distance = 0.0
        while distance < rough[rough.count - 1].length {
            while rough[at].length < distance { at += 1 }
            let a = rough[at - 1], b = rough[at]
            let t = (distance - a.length) / max(b.length - a.length, 1e-3)
            path.append((a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, arctangent(b.y - a.y, b.x - a.x)))
            distance += 6
        }
        let song = Self.song.compactMap { faces.bold.glyph($0)?.outline }
        for line in 0..<Self.lines where !song.isEmpty {
            for index in 0..<Self.length {
                pieces.append(Piece(outline: song[(index + line * 17) % song.count], lane: Double(line) / Double(Self.lines - 1) * 2 - 1,
                                    back: Double(index) * Self.pitch + Double(line % 2) * 8, landing: Double(index) / Double(Self.length) * 800,
                                    height: chance.around(0, 62)))
            }
        }
        run = entrance + Double(Self.length) * Self.pitch + 860
        twist = chance.between(0, turnAround)
        func title(_ text: String) -> Title {
            var left = 200.0
            return text.compactMap { character in
                guard let glyph = faces.heavy.glyph(character) else { return nil }
                defer { left += (glyph.advance - 0.055) * Self.titleSize }
                return (glyph.outline, left, glyph.advance * Self.titleSize)
            }
        }
        before = title("はじめる")
        after = title("始める")
        middle = faces.heavy.middle
    }

    /// カーソルを走らせ始める
    func sweep() { sweepTime = 0 }

    /// 書き終えて，「始める」だけになった形にする
    func finish() {
        pieces = []
        pen = 1000
        time = max(time, Self.writing)
        sweepTime = 9
        showsCaret = false
    }

    private var caret: Double? {
        sweepTime.map {
            let t = min($0 / 0.8, 1)
            return 190 + 790 * (t < 0.5 ? 8 * power(t, 4) : 1 - power(-2 * t + 2, 4) / 2)
        }
    }

    func step(_ seconds: Double) {
        time += seconds
        if let running = sweepTime { sweepTime = running + seconds }
        let t = min(time / Self.writing, 1)
        head = run * (t - 0.092 * sine(3 * .pi * t))
        pen = 200 + 800 * clamped((head - entrance) / (run - entrance - 60))
        guard t < 1 else {
            pieces = []
            return
        }
        for index in pieces.indices {
            var piece = pieces[index]
            let distance = head - piece.back, at = distance / 6
            guard distance >= 0, at < Double(path.count - 1) else {
                pieces[index].alpha = 0
                continue
            }
            let place = path[Int(at)]
            let angle = distance * 0.0019 + time * 0.55 + twist
            let near = clamped((distance - entrance + 420) / 420)
            let across = piece.lane * 118 * (1 - 0.45 * near) * cosine(angle)
            let past = distance - entrance - piece.landing
            let landing = clamped((past + 260) / 260)
            let landed = landing * landing * (3 - 2 * landing)
            piece.depth = piece.lane * sine(angle)
            piece.twist = cosine(angle)
            piece.turn = place.angle * (1 - landed)
            piece.x = place.x - sine(place.angle) * across
            piece.y = (place.y + cosine(place.angle) * across) * (1 - landed) + (Self.titleMiddle + piece.height) * landed
            piece.size = 21 * (1 + 0.5 * piece.depth) * (1 - 0.35 * landed)
            piece.alpha = (0.3 + 0.35 * (piece.depth + 1)) * min(distance / 200, 1) * (past > 0 ? max(1 - past / 60, 0) : 1)
            pieces[index] = piece
        }
        pieces.sort { $0.depth < $1.depth }
    }

    func paint(_ canvas: any StageCanvas) {
        let front = StageColor(0.957, 0.945, 1), back = StageColor(1, 0.612, 0.576), ink = StageColor(1, 0.992, 0.98)
        for piece in pieces where piece.alpha >= 0.01 {
            let tall = piece.size * (0.18 + 0.82 * abs(piece.twist))
            // 字の真ん中を中心に回す
            var place = StageAffine.turned(piece.x, piece.y, piece.size, tall, piece.turn)
            let corner = place.apply(-0.5, middle)
            (place.dx, place.dy) = (corner.x, corner.y)
            canvas.fill(piece.outline, place, (piece.twist < 0 ? back : front).opacity(piece.alpha))
        }
        let caret = caret, isSettled = (sweepTime ?? 0) > 1.6, isWritten = pen >= 1000
        // 字は，縦の細い短冊に分けて描く．書いた所・カーソルが通った所から，順に起き上がる
        if !isSettled {
            if isWritten, caret == nil {
                title(canvas, before, nil, 0, ink)
            } else {
                strips(canvas, before, from: caret ?? 0, to: 1100, ink, age: { isWritten ? 1 : (self.pen - $0) / 150 }, rise: { 26 * power(1 - min($0, 1), 2) })
            }
        }
        if let caret {
            if isSettled {
                title(canvas, after, nil, 0, ink)
            } else {
                strips(canvas, after, from: 100, to: caret, ink, age: { (caret - $0) / 34 }, rise: { $0 > 9 ? 0 : -44 * exponential(-$0 * 0.55) * cosine($0 * 0.95) })
            }
        }
        if showsCaret {
            let blink = (time * 1.9).truncatingRemainder(dividingBy: 1) < 0.55
            if blink || (sweepTime ?? 9) < 0.8 {
                canvas.fillRound(StageRect(caret ?? 986, 334, 6, 192), radius: 3, StageColor(1, 0.498, 0.529))
            }
        }
    }

    private func title(_ canvas: any StageCanvas, _ title: Title, _ clip: (from: Double, to: Double)?, _ rise: Double, _ color: StageColor) {
        for glyph in title where clip.map({ glyph.left < $0.to && glyph.left + glyph.width > $0.from }) ?? true {
            canvas.fill(glyph.outline, .placed(glyph.left, Self.titleMiddle + middle * Self.titleSize + rise, Self.titleSize), color)
        }
    }

    private func strips(_ canvas: any StageCanvas, _ title: Title, from: Double, to: Double, _ color: StageColor, age: (Double) -> Double, rise: (Double) -> Double) {
        func strip(_ from: Double, _ to: Double, _ rise: Double, _ color: StageColor) {
            canvas.pushClip(StageRect(from, 200, to - from, 460))
            self.title(canvas, title, (from, to), rise, color)
            canvas.popClip()
        }
        // 落ち着いた所は，まとめて 1 枚で描く
        var steady: Double?
        var x = max(from, 100)
        while x < to {
            let old = age(x), lift = rise(old)
            if old >= 1, abs(lift) < 0.3 {
                steady = steady ?? x
            } else {
                if let start = steady { strip(start, x, 0, color) }
                steady = nil
                if old > 0 { strip(x, min(x + Self.strip, to), lift, color.opacity(old)) }
            }
            x += Self.strip
        }
        if let start = steady { strip(start, to, 0, color) }
    }
}
