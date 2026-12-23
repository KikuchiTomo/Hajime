/// 候補ウィンドウの配色
public struct StageLook: Sendable, Equatable {
    public var surface: StageColor
    public var frame: StageColor
    public var line: StageColor
    public var text: StageColor
    public var detail: StageColor
    public var selection: StageColor
    public var selectionText: StageColor
    /// 角の無い形(プラチナ・夜のデスク)
    public var isSquare: Bool
    /// 明朝の書体(和紙)
    public var isSerif: Bool

    public init(surface: StageColor, frame: StageColor, line: StageColor, text: StageColor, detail: StageColor, selection: StageColor, selectionText: StageColor,
                isSquare: Bool, isSerif: Bool) {
        self.surface = surface
        self.frame = frame
        self.line = line
        self.text = text
        self.detail = detail
        self.selection = selection
        self.selectionText = selectionText
        self.isSquare = isSquare
        self.isSerif = isSerif
    }
}

/// 候補ウィンドウの座標(1 倍)で受け取り，画面の位置に置いて描く
struct StagePen {
    let canvas: any StageCanvas
    let x: Double
    let y: Double
    let scale: Double

    private func place(_ left: Double, _ top: Double, _ width: Double, _ height: Double) -> StageRect {
        StageRect(x + left * scale, y + top * scale, width * scale, height * scale)
    }

    func block(_ left: Double, _ top: Double, _ width: Double, _ height: Double, _ corner: Double, _ color: StageColor) {
        canvas.fillRound(place(left, top, width, height), radius: corner * scale, color)
    }

    func frame(_ left: Double, _ top: Double, _ width: Double, _ height: Double, _ corner: Double, _ color: StageColor) {
        canvas.strokeRound(place(left, top, width, height), radius: corner * scale, width: scale, color)
    }

    func badge(_ left: Double, _ top: Double, _ side: Double, _ corner: Double, _ look: StageLook, isOn: Bool, _ shown: Double) {
        block(left, top, side, side, corner, (isOn ? StageTokens.white.opacity(0.26) : StageTokens.key.opacity(0.22)).opacity(shown))
        if !isOn, corner < 8 { frame(left, top, side, side, corner, look.line.opacity(shown)) }
    }

    func label(_ text: String, _ left: Double, _ middle: Double, _ size: Double, _ color: StageColor, _ shown: Double, weight: Int = 400, isSerif: Bool = false) {
        guard shown > 0.01 else { return }
        canvas.text(text, left: x + left * scale, middle: y + middle * scale, StageFont(size: size * scale, weight: weight, isSerif: isSerif), color.opacity(shown))
    }

    func stop(_ cx: Double, _ cy: Double, _ look: StageLook, isPassed: Bool, isHere: Bool, _ shown: Double) {
        guard shown > 0.02 else { return }
        let radius = (isHere ? 5 : 4.2) * min(shown, 1), corner = look.isSquare ? 0 : radius
        block(cx - radius, cy - radius, radius * 2, radius * 2, corner, isPassed ? look.selection : look.line)
        if !isHere {
            let inner = max(radius - 1.5, 0)
            block(cx - inner, cy - inner, inner * 2, inner * 2, look.isSquare ? 0 : inner, look.surface)
        }
    }

    /// 折れ線を，長さの割合 share まで引く
    func trace(_ points: [(Double, Double)], _ share: Double, _ color: StageColor, _ width: Double) {
        guard share > 0 else { return }
        let points = points.map { StagePoint(x + $0.0 * scale, y + $0.1 * scale) }
        var left = zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } * min(share, 1)
        var line = [points[0]]
        for (from, to) in zip(points, points.dropFirst()) where left > 0 {
            let step = max(from.distance(to: to), 1e-3), t = min(left / step, 1)
            line.append(StagePoint(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t))
            left -= step
        }
        canvas.stroke(line, width: width * scale, color)
    }

    /// ウィンドウの地と枠と，にじむ影
    func window(_ width: Double, _ height: Double, _ look: StageLook) {
        let corner = look.isSquare ? 0.0 : 12
        canvas.softShadow(place(0, 0, width, height), corner: corner * scale, blur: 30, drop: 24, strength: 0.42)
        block(0, 0, width, height, corner, look.surface)
        frame(0, 0, width, height, corner, look.frame)
    }
}

extension StageCanvas {
    /// にじむ影．blur はにじみの幅，drop は下へのずれ
    func softShadow(_ rect: StageRect, corner: Double, blur: Double, drop: Double, strength: Double) {
        let cell = 8.0, reach = blur * 2.4
        let area = StageRect(rect.x - reach, rect.y - reach + drop, rect.width + reach * 2, rect.height + reach * 2)
        let columns = Int((area.width / cell).rounded(.up)) + 1, rows = Int((area.height / cell).rounded(.up)) + 1
        var picture = StagePicture()
        picture.resize(columns, rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let at = StagePoint(area.x + (Double(column) + 0.5) * cell, area.y + (Double(row) + 0.5) * cell)
                let edge = roundedDistance(at, StagePoint(area.midX, area.midY), rect.width / 2, rect.height / 2, corner)
                // ぼかした縁の濃さ(縁で半分)．端では必ず消えるようにする
                let share = 1 / (1 + exponential(edge / (blur * 0.55))) - 0.012
                picture.set(column, row, 0.047, 0.031, 0.196, max(share, 0) * strength)
            }
        }
        fill(picture, in: StageRect(area.x, area.y, Double(columns) * cell, Double(rows) * cell), shape: nil)
    }
}

/// 本物のツリー表示を，枝が伸びていく動きで見せる．
/// 位置と大きさは，製品の候補ウィンドウ(design/tokens の branch-map・candidate)を 1 倍で描いた画像から取った
struct StageTree {
    /// 木の中の，選んでいる所
    enum Spot: Equatable {
        case segment
        case candidate(Int)
        /// 文字種
        case script(Int)
        /// 意味・連想・マクロ
        case station(Int)
    }

    private struct Segment {
        var x, width, stop: Double
        var chosen: Int
        var scripts, candidates: [String]
    }

    private static let segments = [
        Segment(x: 16.4, width: 45, stop: 24, chosen: 0, scripts: ["しゃしんを", "シャシンヲ", "ｼｬｼﾝｦ"], candidates: ["写真を", "しゃしんを", "シャシンを"]),
        Segment(x: 86.3, width: 30, stop: 93, chosen: 1, scripts: ["とる", "トル", "ﾄﾙ"], candidates: ["取る", "撮る", "とる", "採る"]),
    ]
    private static let stations = [("意味", 180.5, 191.0), ("連想", 215.5, 226.5), ("マクロ", 250.5, 267.0)]
    private static let meanings = [("写真や動画を写す", "記念写真を撮った", 200.0), ("映画やテレビ番組などを撮影する", "ドラマを撮る", 244.0)]

    /// 選ぶ所が木をたどる順(どこ・文節・書いた語・意味を開くか・見せる長さ)
    private static let longTour: [(Spot, Int, String, Bool, Double)] = [
        (.segment, 1, "取る", false, 520), (.candidate(0), 1, "取る", false, 620), (.candidate(1), 1, "撮る", true, 2100), (.station(0), 1, "撮る", true, 1100),
        (.candidate(1), 1, "撮る", true, 520), (.segment, 1, "撮る", false, 620), (.script(0), 1, "とる", false, 520), (.script(1), 1, "トル", false, 1000),
        (.script(0), 1, "とる", false, 260), (.segment, 1, "撮る", false, 620), (.segment, 0, "撮る", false, 1900), (.segment, 1, "撮る", false, 900),
    ]
    private static let shortTour: [(Spot, Int, String, Bool, Double)] = [
        (.segment, 1, "取る", false, 700), (.candidate(0), 1, "取る", false, 700), (.candidate(1), 1, "撮る", false, 2600),
        (.candidate(2), 1, "とる", false, 700), (.candidate(1), 1, "撮る", false, 2600), (.segment, 1, "撮る", false, 1200),
    ]

    /// 枝の伸び(0〜1)
    private struct Grown {
        var trunk = 0.0
        var scripts = 0.0
        var candidates = 0.0
        var meaning = 0.0
    }

    private var segment = 1
    private var candidate = 1
    private var spot = Spot.segment
    private(set) var word = "取る"
    private var grown = Grown()
    private var wanted = Grown(trunk: 1)
    private var cursor = Self.place(.segment, 1).map { StageSpring($0, 420, 33) }
    private var shown = 0.0
    private var path = 162.0
    private var goal = (Spot.segment, 1)
    var width = StageSpring(150, 260, 30)
    var height = StageSpring(116, 260, 30)
    /// 別の文節へ移る途中(古い枝が縮み切る時)
    private var replant: (at: Double, segment: Int)?
    var textShown = 0.0

    init() {}

    /// 動かさずに見せる形
    init(still meaning: Bool) {
        grown = Grown(trunk: 1, scripts: 1, candidates: 1, meaning: meaning ? 1 : 0)
        wanted = grown
        word = "撮る"
        spot = .candidate(1)
        goal = (spot, 1)
        cursor = Self.place(spot, 1).map { StageSpring($0, 420, 33) }
        shown = 1
        path = Self.rowY(1)
        textShown = 1
        let size = wantedSize
        width.set(size.0)
        height.set(size.1)
    }

    private static func rowY(_ index: Int) -> Double { 134.3 + Double(index) * 28 }

    private static func place(_ spot: Spot, _ segment: Int) -> [Double] {
        let part = segments[segment]
        switch spot {
        case .segment: return [part.stop - 11.6, 66, part.width + 9, 24]
        case .candidate(let index): return [part.stop + 9.6, 122.3 + Double(index) * 28, 158, 24]
        case .script(let index): return [part.stop + 10 + Double(index) * 43, 9, 34, 21]
        case .station(let index): return [part.stop + 176 + Double(index) * 35.5, 136, 32, 19]
        }
    }

    mutating func growCandidates() { wanted.candidates = 1 }
    mutating func growScripts() { wanted.scripts = 1 }

    /// 順の index 番目へ移り，見せておく長さ(ミリ秒)を返す
    mutating func tour(_ index: Int, isLong: Bool, now: Double) -> Double {
        let steps = isLong ? Self.longTour : Self.shortTour
        let (place, segment, word, showsMeaning, length) = steps[index % steps.count]
        if segment != self.segment {
            wanted.candidates = 0
            wanted.scripts = 0
            grown.candidates = min(grown.candidates, 0.6)
            grown.scripts = min(grown.scripts, 0.6)
            replant = (now + 190, segment)
        }
        spot = place
        if case .candidate(let index) = place { candidate = index }
        self.word = word
        wanted.meaning = showsMeaning ? 1 : 0
        goal = (place, segment)
        return length
    }

    private var wantedSize: (Double, Double) {
        let part = Self.segments[segment]
        if wanted.meaning > 0, grown.meaning > 0.01 { return (500, 283) }
        if grown.candidates > 0.01 || wanted.candidates > 0 { return (part.stop + 183, 262 - Double(4 - part.candidates.count) * 28) }
        return (150, 116)
    }

    /// 選んでいるのが後ろの文節か(文の下線に使う)
    var isOnSecond: Bool { segment == 1 }

    mutating func step(_ seconds: Double, now: Double) {
        if let next = replant, now >= next.at {
            replant = nil
            segment = next.segment
            candidate = Self.segments[segment].chosen
            grown.candidates = 0
            grown.scripts = 0
            wanted.candidates = 1
            wanted.scripts = 1
        }
        func grow(_ value: inout Double, _ goal: Double, _ rate: Double) {
            let pace = goal > value ? 0.35 + 1.3 * sine(.pi * clamped(value, 0.06, 0.97)) : 2.6
            let change = seconds * rate * pace
            value = abs(goal - value) <= change ? goal : value + (goal > value ? change : -change)
        }
        grow(&grown.trunk, wanted.trunk, 3.4)
        grow(&grown.candidates, wanted.candidates, 2.5)
        grow(&grown.scripts, wanted.scripts, 2.6)
        grow(&grown.meaning, wanted.meaning, 1.9)
        shown += ((grown.trunk > 0.9 ? 1 : 0) - shown) * min(seconds * 12, 1)
        path += (Self.rowY(candidate) - path) * min(seconds * 16, 1)
        textShown = min(textShown + seconds * 4, 1)
        for (index, value) in Self.place(goal.0, goal.1).enumerated() { cursor[index].goal = value }
        (width.goal, height.goal) = wantedSize
        for _ in 0..<2 {
            for index in cursor.indices { cursor[index].step(seconds / 2) }
            width.step(seconds / 2)
            height.step(seconds / 2)
        }
    }

    func paint(_ pen: StagePen, _ look: StageLook) {
        let part = Self.segments[segment], stop = part.stop, count = part.candidates.count, last = Self.rowY(count - 1)
        let cursor = cursor.map(\.value)
        // 選ぶ所の四角が重なっているか(字の色を替える)
        func isOver(_ place: [Double]) -> Bool { 1 - (abs(cursor[0] - place[0]) + abs(cursor[1] - place[1])) / 16 > 0.5 }
        func block(_ place: [Double], _ color: StageColor) { pen.block(place[0], place[1], place[2], place[3], look.isSquare ? 0 : 7, color) }
        func ink(_ isOn: Bool) -> StageColor { isOn ? look.selectionText : look.text }
        let soft = look.isSquare ? 0.85 : 0.26
        pen.trace([(Self.segments[0].stop, 100), (Self.segments[1].stop, 100)], grown.trunk, look.line, 1.5)
        pen.trace([(stop, 66), (stop, 44), (stop + 1, 40), (stop + 4, 37), (stop + 8, 36), (stop + 115, 36)], grown.scripts, look.line, 1.5)
        pen.trace([(stop, 100), (stop, last)], grown.candidates, look.line, 1.5)
        let reach = max(min(path - 100, (last - 100) * grown.candidates), 0.01)
        pen.trace([(stop, 100), (stop, 100 + reach)], 1, look.selection, 2)
        let row = Self.rowY(candidate), meaning = segment == 1 ? grown.meaning : 0
        if meaning > 0.01 {
            pen.trace([(stop + 167, row), (stop + 267, row)], meaning * 2, look.line, 1.5)
            pen.trace([(stop + 191, row), (stop + 191, 244)], meaning * 2 - 1, look.line, 1.5)
        }
        let here = Self.place(.segment, segment)
        if spot != .segment { block(here, look.selection.opacity(soft * grown.trunk)) }
        var isOnCandidate = false
        if case .candidate = spot { isOnCandidate = true }
        if !isOnCandidate, grown.candidates > 0.9 {
            block(Self.place(.candidate(candidate), segment), look.selection.opacity(soft * (grown.candidates - 0.9) * 10))
        }
        block(cursor, look.selection.opacity(shown))
        for (index, other) in Self.segments.enumerated() {
            let isOn = index == segment, share = clamped(grown.trunk * 2 - Double(index))
            pen.label(index == 1 ? word : other.candidates[other.chosen], other.x, 78.7, 15, ink(isOn && (isOver(here) || look.isSquare)), share, weight: 500, isSerif: look.isSerif)
            pen.stop(other.stop, 100, look, isPassed: isOn, isHere: isOn, share)
        }
        for (index, text) in part.scripts.enumerated() {
            let share = clamped(grown.scripts * 4 - 1 - Double(index)), x = stop + Double(index) * 43
            var at = -1
            if case .script(let chosen) = spot { at = chosen }
            pen.label(text, x + 14.5, 20, segment == 1 ? 11 : 9, ink(isOver(Self.place(.script(index), segment))), share, isSerif: look.isSerif)
            pen.stop(x + 17.5, 36, look, isPassed: at >= index, isHere: at == index, share)
        }
        for (index, text) in part.candidates.enumerated() {
            let share = clamped(grown.candidates * Double(count + 1) - Double(index) - 0.6)
            let isOn = isOver(Self.place(.candidate(index), segment)) || look.isSquare && index == candidate
            let y = Self.rowY(index), slide = (1 - share) * -10
            if !look.isSquare { pen.badge(stop + 13.5 + slide, y - 7.8, 15.6, 4.5, look, isOn: isOn, share) }
            pen.label(String(index + 1), stop + 18.3 + slide, y, 10.5, isOn ? look.selectionText : look.detail, share, weight: 600)
            pen.label(text, stop + 37.8 + slide, y, 15, ink(isOn), share, weight: 500, isSerif: look.isSerif)
            pen.stop(stop, y, look, isPassed: index <= candidate, isHere: index == candidate, share)
        }
        if grown.candidates > 0.95 {
            let up = Double(4 - count) * 28
            pen.block(stop - 2, 238.4 - up, 4, 4, look.isSquare ? 0 : 2, look.selection)
            pen.block(stop - 2, 246 - up, 4, 4, look.isSquare ? 0 : 2, look.line)
        }
        guard meaning > 0.01 else { return }
        func share(_ order: Double) -> Double { clamped(meaning * 6 - order) }
        for (index, station) in Self.stations.enumerated() {
            let isHere = spot == .station(index), order = Double(index) * 0.6
            pen.label(station.0, stop + station.1, 146, 11, ink(isOver(Self.place(.station(index), 1))), share(order), isSerif: look.isSerif)
            pen.stop(stop + station.2, row, look, isPassed: isHere, isHere: isHere, share(order))
        }
        pen.frame(stop + 199.5, 171, 28, 15.5, look.isSquare ? 0 : 4, look.line.opacity(share(3)))
        pen.label("動詞", stop + 203.5, 178.7, 10, look.text, share(3), isSerif: look.isSerif)
        for (index, sense) in Self.meanings.enumerated() {
            let order = Double(index)
            pen.stop(stop + 191, sense.2, look, isPassed: false, isHere: false, share(3.6 + order))
            pen.label(sense.0, stop + 199.5, sense.2, 12.8, look.text, share(3.6 + order), isSerif: look.isSerif)
            pen.label(sense.1, stop + 199.5, sense.2 + 18, 10.9, look.text, share(4 + order), isSerif: look.isSerif)
        }
    }
}

/// 一覧(文節の一覧と，文全体の一覧)
struct StageList {
    static let size = (width: 272.0, height: 247.0)
    static let rows = [["撮る", "取る", "とる", "採る", "捕る"], ["写真を撮る", "写真を取る", "写真をとる", "写真を採る", "しゃしんをとる"]]

    private var grown = 0.0
    var row = 0
    private var bar = StageSpring(70, 420, 33)

    init(isStill: Bool = false) { grown = isStill ? 1 : 0 }

    mutating func step(_ seconds: Double) {
        grown = min(grown + seconds * 1.7, 1)
        bar.goal = 70 + Double(row) * 28
        bar.step(seconds / 2)
        bar.step(seconds / 2)
    }

    func paint(_ pen: StagePen, _ look: StageLook, _ rows: [String], variants: [String], keys: [(String, String)]) {
        let line = min(grown * 2, 1) * (Self.size.width - 26)
        var left = 17.0
        for text in variants.prefix(5) {
            pen.label(text, left, 23, 12, look.text, min(grown * 6, 1), isSerif: look.isSerif)
            left += text.unicodeScalars.contains { (0xFF66...0xFF9F).contains($0.value) } ? 32 : 54
        }
        pen.block(13, 45, line, 1, 0, look.line)
        pen.block(13, 206, line, 1, 0, look.line)
        pen.block(13, bar.value - 12, Self.size.width - 26, 24, look.isSquare ? 0 : 7, look.selection.opacity(min(grown * 3, 1)))
        for (index, text) in rows.enumerated() {
            let share = clamped(grown * 7 - Double(index) - 0.5), rest = 70 + Double(index) * 28
            let isOn = abs(bar.value - rest) < 13, y = rest + (1 - share) * 8
            pen.badge(17, y - 8, 16, 8, look, isOn: isOn, share)
            pen.label(String(index + 1), 21.8, y, 10.5, isOn ? look.selectionText : look.text, share, weight: 600)
            pen.label(text, 41, y, 15, isOn ? look.selectionText : look.text, share, weight: 500, isSerif: look.isSerif)
        }
        let share = clamped(grown * 7 - 5)
        for (index, key) in keys.prefix(2).enumerated() {
            let left = index == 0 ? 17.0 : 113, width = 34.0
            pen.frame(left, 219, width, 16, 4, look.line.opacity(share))
            pen.label(key.0, left + 6, 227, 9.5, look.text, share)
            pen.label(key.1, left + width + 5, 227, 11.5, look.text, share, isSerif: look.isSerif)
        }
        pen.label("\(row + 1) / 12", 222, 227, 11.5, look.text, share)
    }
}
