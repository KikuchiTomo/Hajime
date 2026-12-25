/// 始まりの場面: 文字の帯が目の前をぼけて通り過ぎ，奥を回って戻り，光を引きながら「はじめる」を書く．
/// カーソルが通ると「始める」になり，字の中に光の面が見えて，その中へ飛び込む(Windows と Linux の show::ribbon と同じ式)
final class StageRibbon {
    private static let song = Array("いろはにほへとちりぬるをわかよたれそつねならむうゐのおくやまけふこえてあさきゆめみしゑひもせす")
    private static let lines = 11
    private static let length = 118
    private static let pitch = 17.0
    /// 帯の通り道に並べる点の間隔
    private static let spacing = 6.0
    /// 書き終えるまでの秒
    private static let writing = 3.5
    /// 大きい字の大きさと，左の端・書き終える右の端・左右と上下の真ん中
    private static let titleSize = 200.0
    private static let titleLeft = 200.0
    private static let titleRight = 1000.0
    private static let titleCenter = 600.0
    private static let titleMiddle = 430.0
    private static let titleSpacing = -0.055
    /// 字を切り分ける短冊の幅と，切り分け始める左の端
    private static let strip = 5.0
    private static let stripsLeft = 100.0
    /// 大きい字の色
    private static let ink = StageTokens.white
    /// 見る所から，ぼけない面までの距離と，その真ん中
    private static let focal = 900.0
    private static let eye = StageTheatre.center
    /// カーソルが字の上を走る秒と，「始める」が落ち着くまでの秒
    private static let sweeping = 0.8
    private static let settling = 1.05
    /// 飛び込むのにかかる秒
    static let diving = 1.05

    /// ぼける字の一覧に入れる字(帯の字と，大きい字・終わりの字)
    static let softCharacters = Array(song) + Array("はじめる始あA")

    private struct Piece {
        var character: Character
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
        var blur = 0.0
        var hue: Double
        var alpha = 0.0
    }

    /// 大きい字の 1 つと左の端
    private typealias Title = [(character: Character, outline: StageOutline, left: Double, width: Double)]

    /// 帯や字から出る光(真ん中・横と縦の広さ・強さ・色の位置)
    struct Glow {
        var x, y, wide, tall, strength, hue: Double
    }

    /// 帯の通り道の点(横・縦・奥行き)
    private typealias Point = (x: Double, y: Double, z: Double)

    /// 飛び込む途中の見え方(倍率と，字の真ん中に見せる所)
    private struct View {
        var scale: Double
        var focus: StagePoint

        func place(_ x: Double, _ y: Double) -> StagePoint {
            StagePoint(titleCenter + (x - focus.x) * scale, titleMiddle + (y - focus.y) * scale)
        }
    }

    private var pieces: [Piece]
    /// 帯の通り道(spacing ごとの点)と，字を書く行に入るまでの長さ
    private let path: [Point]
    private let entrance: Double
    private let run: Double
    private let twist: Double
    private(set) var time = 0.0
    private var head = 0.0
    private var pen = 0.0
    private var sweepTime: Double?
    private var diveTime: Double?
    var showsCaret = false
    private let before: Title
    private let after: Title
    private let middle: Double
    private let sheet: StageSoftSheet
    /// 飛び込む先(「始」の画の中の，いちばん太い所)と，そこの太さ
    private let door: (x: Double, y: Double, width: Double)

    init(_ faces: StageFaces, _ sheet: StageSoftSheet, _ chance: inout StageChance) {
        (path, entrance) = Self.path(&chance)
        pieces = Self.pieces(faces, &chance)
        run = entrance + Double(Self.length) * Self.pitch + 860
        twist = chance.between(0, turnAround)
        func title(_ text: String) -> Title {
            var left = Self.titleLeft
            return text.compactMap { character in
                guard let glyph = faces.heavy.glyph(character) else { return nil }
                let width = glyph.advance * Self.titleSize
                defer { left += width + Self.titleSize * Self.titleSpacing }
                return (character, glyph.outline, left, width)
            }
        }
        before = title("はじめる")
        after = title("始める")
        middle = faces.heavy.middle
        self.sheet = sheet
        let heart = faces.heavy.glyph("始").map { stageHeart($0, faces.heavy) } ?? (x: 0.5, y: -0.4, distance: 0.05)
        let left = after.first?.left ?? Self.titleLeft
        door = (left + heart.x * Self.titleSize, Self.titleMiddle + (faces.heavy.middle + heart.y) * Self.titleSize, heart.distance * Self.titleSize)
    }

    /// 帯の通り道(spacing ごとの点)と，字を書く行に入るまでの長さ．
    /// 目の前を横切り，右の奥へ回り込んで，左から字を書く行に入る．形は毎回少し変わる
    private static func path(_ chance: inout StageChance) -> (path: [Point], entrance: Double) {
        func near(_ x: Double, _ dx: Double, _ y: Double, _ dy: Double, _ z: Double) -> Point {
            let x = chance.around(x, dx)
            return (x, chance.around(y, dy), z)
        }
        let knots = [
            near(-700, 0, 860, 40, -520), near(120, 0, 620, 30, -610), near(480, 30, 470, 25, -590), near(860, 30, 330, 25, -400),
            near(1230, 40, 190, 25, 60), near(1090, 40, 40, 25, 620), near(480, 60, 60, 25, 760), near(-60, 40, 300, 25, 420),
            near(-40, 20, 480, 15, 90), (120, 440, 0), (330, titleMiddle, 0), (700, titleMiddle, 0), (1300, titleMiddle, 0),
        ]
        var rough: [(point: Point, length: Double)] = [], entrance = 0.0
        for index in 1..<knots.count - 2 {
            for step in 0..<40 {
                let t = Double(step) / 40
                func curve(_ pick: (Point) -> Double) -> Double {
                    let a = pick(knots[index - 1]), b = pick(knots[index]), c = pick(knots[index + 1]), d = pick(knots[index + 2])
                    let first = 2 * b + (c - a) * t
                    let second = (2 * a - 5 * b + 4 * c - d) * t * t
                    return 0.5 * (first + second + (3 * b - a - 3 * c + d) * t * t * t)
                }
                let point = (x: curve { $0.x }, y: curve { $0.y }, z: curve { $0.z })
                let traveled = rough.last.map { $0.length + HajimeDomain.length(HajimeDomain.length(point.x - $0.point.x, point.y - $0.point.y), point.z - $0.point.z) } ?? 0
                // 左の手前から戻ってきて，字を書く行に入った所
                if entrance == 0, index >= 8, point.x > 190 { entrance = traveled }
                rough.append((point, traveled))
            }
        }
        return (evenly(rough), entrance)
    }

    /// 点(始めからの長さ付き)を，spacing ごとに並べ直す
    private static func evenly(_ rough: [(point: Point, length: Double)]) -> [Point] {
        var path: [Point] = [], at = 1, distance = 0.0
        while distance < rough[rough.count - 1].length {
            while rough[at].length < distance { at += 1 }
            let (a, from) = rough[at - 1], (b, to) = rough[at]
            let t = (distance - from) / max(to - from, 1e-3)
            path.append((a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t))
            distance += spacing
        }
        return path
    }

    /// 帯に並べる字(lines 行 × length 字)
    private static func pieces(_ faces: StageFaces, _ chance: inout StageChance) -> [Piece] {
        let song = song.compactMap { character in faces.heavy.glyph(character).map { (character, $0.outline) } }
        var pieces: [Piece] = []
        for line in 0..<lines where !song.isEmpty {
            for index in 0..<length {
                let (character, outline) = song[(index + line * 17) % song.count]
                pieces.append(Piece(character: character, outline: outline, lane: Double(line) / Double(lines - 1) * 2 - 1,
                                    back: Double(index) * pitch + Double(line % 2) * 8, landing: Double(index) / Double(length) * (titleRight - titleLeft),
                                    height: chance.around(0, 62), hue: Double(index) / 46 + Double(line) * 0.05))
            }
        }
        return pieces
    }

    /// 見る所からの遠さで決まる，奥行き depth の所の倍率
    private static func nearness(_ depth: Double) -> Double { focal / max(focal + depth, 160) }

    /// 点の，画面の中の位置と倍率
    private static func see(_ point: Point) -> (x: Double, y: Double, scale: Double) {
        let scale = nearness(point.z)
        return (eye.x + (point.x - eye.x) * scale, eye.y + (point.y - eye.y) * scale, scale)
    }

    /// カーソルを走らせ始める
    func sweep() { sweepTime = 0 }

    /// 字の中の光へ飛び込み始める
    func dive() {
        diveTime = 0
        showsCaret = false
    }

    /// 字の中の光が見えている割合
    var lit: Double { sweepTime.map { eased(($0 - 1) / 0.6) } ?? 0 }

    private var caret: Double? {
        sweepTime.map {
            let t = min($0 / Self.sweeping, 1)
            return 190 + 790 * (t < 0.5 ? 8 * power(t, 4) : 1 - power(-2 * t + 2, 4) / 2)
        }
    }

    /// 飛び込む途中の，見る所の倍率と，画面の中の行き先．少し引いてから，一気に近づく
    private func camera(_ area: StageRect) -> View {
        guard let time = diveTime else {
            // 字に光が入ってから，ゆっくり近づき始める
            return View(scale: 1 + 0.035 * lit, focus: StagePoint(Self.titleCenter, Self.titleMiddle))
        }
        let t = min(time / Self.diving, 1)
        let pull = -0.09 * sine(.pi * min(t / 0.34, 1))
        let rush = power(max((t - 0.2) / 0.8, 0), 2.1)
        // 画面のいちばん遠い角まで，飛び込む先の画で覆う
        let reach = [StagePoint(area.x, area.y), StagePoint(area.maxX, area.y), StagePoint(area.x, area.maxY), StagePoint(area.maxX, area.maxY)]
            .map { HajimeDomain.length($0.x - Self.titleCenter, $0.y - Self.titleMiddle) }.max() ?? 0
        let full = max(reach / max(door.width, 1) * 1.25, 2)
        let moved = eased((t - 0.12) / 0.75)
        return View(scale: (1.035 + pull) * power(full, rush),
                    focus: StagePoint(Self.titleCenter + (door.x - Self.titleCenter) * moved, Self.titleMiddle + (door.y - Self.titleMiddle) * moved))
    }

    func step(_ seconds: Double) {
        time += seconds
        if let running = sweepTime { sweepTime = running + seconds }
        if let running = diveTime { diveTime = running + seconds }
        let t = min(time / Self.writing, 1)
        head = run * (t - 0.07 * sine(2 * .pi * t))
        pen = Self.titleLeft + (Self.titleRight - Self.titleLeft) * clamped((head - entrance) / (run - entrance - 60))
        guard t < 1 else {
            pieces = []
            return
        }
        let last = path.count - 2
        for index in pieces.indices {
            var piece = pieces[index]
            let distance = head - piece.back, at = distance / Self.spacing
            guard distance >= 0, at < Double(last) else {
                pieces[index].alpha = 0
                continue
            }
            let here = path[Int(at)], next = path[Int(at) + 1]
            let twist = distance * 0.0017 + time * 0.5 + self.twist
            let near = clamped((distance - entrance + 420) / 420)
            let (sin, cos) = (sine(twist), cosine(twist))
            let across = piece.lane * 122 * (1 - 0.45 * near)
            let past = distance - entrance - piece.landing
            let landed = eased((past + 260) / 260)
            let from = Self.see(here), to = Self.see(next)
            let angle = arctangent(to.y - from.y, to.x - from.x)
            let depth = here.z + across * sin * (1 - landed)
            let scale = Self.nearness(depth)
            let side = across * cos * scale
            piece.depth = -depth
            piece.twist = cos
            piece.turn = angle * (1 - landed)
            piece.x = from.x - sine(angle) * side
            piece.y = (from.y + cosine(angle) * side) * (1 - landed) + (Self.titleMiddle + piece.height) * landed
            piece.size = 23 * scale * (1 - 0.4 * landed)
            // 手前は大きくぼけ，奥は少しだけぼける
            let far = scale > 1.35 ? (scale - 1.35) * 0.075 : max(0.8 - scale, 0) * 0.12
            piece.blur = min(far * (1 - landed), 0.14)
            piece.alpha = (0.62 + 0.3 * (piece.lane * -sin)) * min(distance / 160, 1) * (past > 0 ? max(1 - past / 60, 0) : 1)
            pieces[index] = piece
        }
        pieces.sort { $0.depth < $1.depth }
    }

    /// 帯の先・書いている所・カーソルから出る光
    var glows: [Glow] {
        var glows: [Glow] = []
        if time < Self.writing {
            for step in 0..<13 {
                let distance = head - Double(step) * 150, at = distance / Self.spacing
                guard distance >= 0, at < Double(path.count), distance <= entrance else { continue }
                let (x, y, scale) = Self.see(path[Int(at)])
                glows.append(Glow(x: x, y: y, wide: 210 * scale, tall: 150 * scale,
                                  strength: 0.34 * power(1 - Double(step) / 13, 0.7) / max(scale, 0.8), hue: distance / 900))
            }
        }
        let writing = time - Self.writing * 0.62
        if writing > 0, !isWritten {
            glows.append(Glow(x: pen, y: Self.titleMiddle, wide: 150, tall: 170, strength: 0.5 * min(writing / 0.3, 1), hue: 2))
        }
        // 書いた字のうしろに残る光
        let warm = clamped((pen - Self.titleLeft) / (Self.titleRight - Self.titleLeft))
        if warm > 0.02 {
            let fade = 1 - (diveTime.map { eased($0 / 0.5) } ?? 0)
            glows.append(Glow(x: Self.titleLeft + (Self.titleCenter - Self.titleLeft) * warm, y: Self.titleMiddle + 20, wide: 90 + 420 * warm, tall: 190,
                              strength: (0.2 + 0.3 * lit) * fade, hue: 0.6 + time * 0.16))
        }
        if let caret, let time = sweepTime {
            let light = min(time / 0.12, 1) * (1 - eased((time - 0.7) / 0.6))
            glows.append(Glow(x: caret - 40, y: Self.titleMiddle, wide: 130, tall: 320, strength: 0.75 * light, hue: 2))
        }
        return glows
    }

    /// 「はじめる」を書き終えたか
    private var isWritten: Bool { pen >= Self.titleRight }

    /// light は，字の中に見える光の面(絵と，画面の中の範囲)．area は描く所の全体
    func paint(_ canvas: any StageCanvas, _ colors: StagePalette, light: (picture: StagePicture, area: StageRect)?, in area: StageRect) {
        paintPieces(canvas, colors)
        let caret = caret, isSettled = (sweepTime ?? 0) > Self.settling
        if !isSettled { paintBefore(canvas, caret) }
        if let caret {
            let lit = lit, view = camera(area)
            if lit > 0 { paintBloom(canvas, colors, view, lit) }
            let isOpened = isSettled || diveTime != nil || lit >= 1
            if !isOpened { paintAfter(canvas, caret) }
            if isOpened || lit > 0 { window(canvas, light, view, lit) }
        }
        if showsCaret { paintCaret(canvas, caret) }
    }

    /// 「はじめる」．書いた所から順に起き上がり，カーソルが通った所から消える
    private func paintBefore(_ canvas: any StageCanvas, _ caret: Double?) {
        let isWritten = isWritten
        if isWritten, caret == nil { return title(canvas, before, nil, 0, Self.ink) }
        strips(canvas, before, from: caret ?? 0, to: 1100, age: { isWritten ? 1 : (self.pen - $0) / 150 }, rise: { 26 * power(1 - min($0, 1), 2) })
    }

    /// 「始める」．カーソルが通った所から，順に起き上がる
    private func paintAfter(_ canvas: any StageCanvas, _ caret: Double) {
        // カーソルが右の端で止まったあとも，字の起き上がりは進める
        let passed = max((sweepTime ?? 0) - Self.sweeping, 0) * 1300
        strips(canvas, after, from: Self.stripsLeft, to: caret, age: { (caret + passed - $0) / 34 },
               rise: { $0 > 9 ? 0 : -44 * exponential(-$0 * 0.55) * cosine($0 * 0.95) })
    }

    /// 「始める」のまわりにもれる光
    private func paintBloom(_ canvas: any StageCanvas, _ colors: StagePalette, _ view: View, _ lit: Double) {
        var bloom: [StageSprite] = []
        let size = Self.titleSize * view.scale, fade = 1 - eased((view.scale - 1.6) / 3)
        for glyph in after {
            let center = view.place(glyph.left + glyph.width / 2, Self.titleMiddle), tone = stageTint(colors, 1.6 + glyph.left * 0.0014, 0.25)
            for (blur, strength) in [(0.07, 0.5), (0.2, 0.55)] {
                sheet.put(&bloom, glyph.character, center.x, center.y, wide: size, tall: size, turn: 0, blur: blur, tone.opacity(strength * lit * fade))
            }
        }
        canvas.draw(sheet.sprites, bloom)
    }

    /// カーソル．走っているあいだは点滅させず，走り終えたら消える
    private func paintCaret(_ canvas: any StageCanvas, _ caret: Double?) {
        let isRunning = sweepTime.map { $0 < Self.sweeping } ?? false
        let shown = sweepTime.map { 1 - eased(($0 - Self.sweeping) / 0.4) } ?? 1
        if isRunning || (time * 1.9).truncatingRemainder(dividingBy: 1) < 0.55 {
            canvas.fillRound(StageRect(caret ?? 986, 334, 6, 192), radius: 3, StageTokens.ribbonCaret.opacity(shown))
        }
    }

    /// 帯の字．ぼけたものは，ぼかした絵で置く
    private func paintPieces(_ canvas: any StageCanvas, _ colors: StagePalette) {
        var soft: [StageSprite] = []
        for piece in pieces where piece.alpha >= 0.01 {
            let (white, dim) = piece.twist < 0 ? (0.12, 0.75) : (0.62, 1.0)
            let tone = stageTint(colors, piece.hue + time * 0.5, white)
            let tall = piece.size * (0.18 + 0.82 * abs(piece.twist))
            if piece.blur > 0.02 {
                let spread = 1 / (1 + piece.blur * 1.5)
                sheet.put(&soft, piece.character, piece.x, piece.y, wide: piece.size, tall: tall, turn: piece.turn, blur: piece.blur, tone.opacity(piece.alpha * dim * spread))
                continue
            }
            // 手前の字の順を守るため，ここまでのぼけた字を先に描く
            if !soft.isEmpty {
                canvas.draw(sheet.sprites, soft)
                soft.removeAll(keepingCapacity: true)
            }
            // 字の真ん中を中心に回す
            var place = StageAffine.turned(piece.x, piece.y, piece.size, tall, piece.turn)
            let corner = place.apply(-0.5, middle)
            (place.dx, place.dy) = (corner.x, corner.y)
            canvas.fill(piece.outline, place, tone.opacity(piece.alpha * dim))
        }
        if !soft.isEmpty { canvas.draw(sheet.sprites, soft) }
    }

    /// 「始める」を，光の面の見える窓として描く．lit までは白い字を重ねる
    private func window(_ canvas: any StageCanvas, _ light: (picture: StagePicture, area: StageRect)?, _ view: View, _ lit: Double) {
        for glyph in after {
            let corner = view.place(glyph.left, Self.titleMiddle + middle * Self.titleSize), place = StageAffine.placed(corner.x, corner.y, Self.titleSize * view.scale)
            if let light { canvas.fill(glyph.outline, place, picture: light.picture, in: light.area) }
            if lit < 1 { canvas.fill(glyph.outline, place, Self.ink.opacity(1 - lit)) }
        }
    }

    private func title(_ canvas: any StageCanvas, _ title: Title, _ clip: (from: Double, to: Double)?, _ rise: Double, _ color: StageColor) {
        for glyph in title where clip.map({ glyph.left < $0.to && glyph.left + glyph.width > $0.from }) ?? true {
            canvas.fill(glyph.outline, .placed(glyph.left, Self.titleMiddle + middle * Self.titleSize + rise, Self.titleSize), color)
        }
    }

    /// 大きい字の from から to までを，縦の細い短冊に分けて描く．age は左の端が x の短冊が起き上がり始めてからの進み，rise はそのときの上下のずれ
    private func strips(_ canvas: any StageCanvas, _ title: Title, from: Double, to: Double, age: (Double) -> Double, rise: (Double) -> Double) {
        func strip(_ from: Double, _ to: Double, _ rise: Double, _ color: StageColor) {
            canvas.pushClip(StageRect(from, 200, to - from, 460))
            self.title(canvas, title, (from, to), rise, color)
            canvas.popClip()
        }
        // 落ち着いた所は，まとめて 1 枚で描く
        var steady: Double?
        var x = max(from, Self.stripsLeft)
        while x < to {
            let width = min(Self.strip, to - x), old = age(x), alpha = clamped(old), lift = rise(old)
            if old > 0, alpha >= 1, abs(lift) < 0.3 {
                steady = steady ?? x
            } else {
                if let start = steady { strip(start, x, 0, Self.ink) }
                steady = nil
                if old > 0 { strip(x, x + width, lift, Self.ink.opacity(alpha)) }
            }
            x += Self.strip
        }
        if let start = steady { strip(start, to, 0, Self.ink) }
    }
}

/// 帯の色．淡い光の色を順に通る
func stageTint(_ colors: StagePalette, _ hue: Double, _ white: Double) -> StageColor {
    let at = hue - (hue / 3).rounded(.down) * 3, from = Int(at), share = eased(at - Double(from))
    let order = [1, 2, 3], a = colors[order[from % 3]], b = colors[order[(from + 1) % 3]]
    func part(_ a: Double, _ b: Double) -> Double {
        let color = a + (b - a) * share
        return color + (1 - color) * white
    }
    return StageColor(part(a.red, b.red), part(a.green, b.green), part(a.blue, b.blue))
}
