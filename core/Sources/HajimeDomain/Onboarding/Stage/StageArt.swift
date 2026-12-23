/// 機能の紹介で，製品に部品の無いことを見せる絵(変換モード・手書き・ゲーム・入力した文字の扱い・同期・電卓)．
/// 光の面の上に，大きい字と，透ける白い面だけで描く．座標は窓の左上を (0, 0) とする 900 × 600．
/// 動きは，コマを見せ始めてからの時間(ミリ秒)だけで決まる(Rust の wizard::show::art と同じ式と数)
public enum StageArt: Sendable, Equatable {
    /// 打った文(reading は打ち終えた読み．字の大きさを途中で変えないために測る)と，1 番目の語の候補．step は 0 読み，1 調べているところ，2 選んだところ
    case mode(line: String, reading: String, words: [String], chosen: Int, step: Int)
    /// 「田」を drawn 画目まで書く．最後の画のあとに candidate を出す
    case handwriting(drawn: Int, candidate: String)
    /// 文字キーで動かしているか，チャットに打っているか，送ったところ
    case game(isPressed: Bool, isJapanese: Bool, chat: String, sent: String)
    /// パソコンの中に残るもの
    case privacy(device: String, kept: [String])
    /// 共有フォルダを通して，2 台を同じにする
    case sync(device: String, other: String, folder: String, items: [String], isSynced: Bool)
    case calculator(title: String)

    /// コマの絵．製品の部品で描くものと，ほかの絵なら nil
    public init?(_ frame: OnboardingFrame, guide: OnboardingGuide) {
        guard case .object(let panel)? = frame.panel else { return nil }
        func label(_ name: String) -> String { guide.panel.labels[name] ?? "" }
        func words(_ name: String) -> [String] {
            guard case .array(let list)? = panel[name] else { return [] }
            return list.compactMap { if case .string(let word) = $0 { word } else { nil } }
        }
        func text(_ name: String) -> String { if case .string(let text)? = panel[name] { text } else { "" } }
        func count(_ name: String) -> Int { if case .number(let value)? = panel[name] { Int(value) } else { 0 } }
        switch frame.panelKind {
        case "ai":
            let choices = words("c")
            guard let chosen = words("b").first.flatMap({ choices.firstIndex(of: $0) }) else { return nil }
            self = .mode(line: frame.committed + frame.segments.map(\.text).joined(), reading: words("a").joined(), words: choices, chosen: chosen, step: count("on"))
        case "hand": self = .handwriting(drawn: count("n"), candidate: text("w"))
        case "game": self = .game(isPressed: frame.keys.contains("W"), isJapanese: frame.mode == "あ", chat: text("chat"), sent: text("sent"))
        case "privacy": self = .privacy(device: label("device"), kept: [label("typed"), label("learned")])
        case "sync": self = .sync(device: label("device"), other: label("other"), folder: label("sharedFolder"), items: words("a"), isSynced: count("on") > 0)
        case "calcapp": self = .calculator(title: label("calculator"))
        default: return nil
        }
    }

    /// 入力先のアプリの名前と押したキーを添えるか(パソコンの中に残るものの絵は，入力先のアプリの話ではない)
    public var showsKeys: Bool { if case .privacy = self { false } else { true } }
}

/// 行き過ぎてから戻る
private func springy(_ t: Double) -> Double {
    let t = clamped(t)
    return 1 - exponential(-6 * t) * cosine(t * 9) * (1 - t)
}

/// StageArt を描く
struct StageArtist {
    let faces: StageFaces
    let canvas: any StageCanvas
    let room: StageRect

    private var white: StageColor { StageTokens.white }
    private var ink: StageColor { StageTokens.ink }
    private var paper: StageColor { StageTokens.paper }

    private func heavy(_ size: Double) -> StageType { StageType(face: faces.heavy, size: size, spacing: -0.03) }
    private func bold(_ size: Double) -> StageType { StageType(face: faces.bold, size: size) }

    /// elapsed はコマを見せ始めてからのミリ秒，now はページを開いてからのミリ秒
    func paint(_ art: StageArt, elapsed: Double, now: Double) {
        switch art {
        case .mode(let line, let reading, let words, let chosen, let step): paintMode(line, reading, words, chosen, step, elapsed)
        case .handwriting(let drawn, let candidate): paintHandwriting(drawn, candidate, elapsed)
        case .game(let isPressed, let isJapanese, let chat, let sent): paintGame(isPressed, isJapanese, chat, sent, elapsed)
        case .privacy(let device, let kept): paintPrivacy(device, kept, now)
        case .sync(let device, let other, let folder, let items, let isSynced): paintSync(device, other, folder, items, isSynced ? elapsed : nil)
        case .calculator(let title): paintCalculator(title, elapsed)
        }
    }

    // MARK: - 部品

    /// 折れ線で囲んだ中を 1 色で塗る
    private func fillShape(_ outline: [StagePoint], _ color: StageColor) {
        guard let first = outline.first else { return }
        var picture = StagePicture()
        picture.resize(1, 1)
        picture.set(0, 0, color.red, color.green, color.blue, color.alpha)
        let area = outline.reduce(StageRect(first.x, first.y, 0, 0)) { $0.union(StageRect($1.x, $1.y, 0, 0)) }
        canvas.fill(picture, in: area, shape: outline)
    }

    /// 透ける白い面
    private func glass(_ rect: StageRect, _ corner: Double, _ strength: Double) {
        canvas.fillRound(rect, radius: corner, white.opacity(strength))
        canvas.strokeRound(rect, radius: corner, width: 1.2, white.opacity(strength * 1.6))
    }

    /// 札．on は，選んだ見え方(白い地に濃い字)の割合
    private func pill(_ type: StageType, _ label: String, _ rect: StageRect, on: Double, alpha: Double) {
        let corner = rect.height / 2
        if on > 0 { canvas.softShadow(rect, corner: corner, blur: 16, drop: 6, strength: 0.24 * on * alpha) }
        canvas.fillRound(rect, radius: corner, white.opacity((0.18 + 0.82 * on) * alpha))
        type.center(canvas, label, at: rect.midX, middle: rect.midY, white.mixed(ink, on).opacity(alpha))
    }

    // MARK: - 変換モード

    /// 打った文の下に，同じ読みの語を並べる．光が端から通り，文に合う 1 つが残る
    private func paintMode(_ line: String, _ reading: String, _ words: [String], _ chosen: Int, _ step: Int, _ elapsed: Double) {
        let size = min((room.width - 16) / max(heavy(1).width(reading), 0.1), 60)
        let lift = step == 2 ? (1 - eased(elapsed / 320)) * size * 0.16 : 0
        heavy(size).draw(canvas, line, left: room.x + 8, middle: room.y + 156 + lift, white)
        let width = 112.0, height = 62.0, gap = 12.0
        let whole = width * Double(words.count) + gap * Double(max(words.count - 1, 0)), left = room.x + (room.width - whole) / 2
        for (index, word) in words.enumerated() {
            // 調べているあいだは，明るい所が左から右へくり返し通る
            var sweep = 0.0
            if step == 1 {
                let turn = elapsed / 520, at = (turn - turn.rounded(.down)) * Double(words.count + 1) - 0.5
                sweep = exponential(-power((Double(index) - at) / 0.55, 2)) * 0.6
            }
            let settled = step == 2 ? eased(elapsed / 360) : 0, isChosen = index == chosen
            let on = isChosen ? max(sweep, settled) : sweep, alpha = isChosen ? 1 : 1 - 0.55 * settled
            let grown = isChosen && step == 2 ? 1 + 0.1 * springy(elapsed / 620) : 1
            let middle = StagePoint(left + Double(index) * (width + gap) + width / 2, room.y + 262)
            pill(heavy(30), word, StageRect(around: middle, width * grown, height * grown), on: on, alpha: alpha)
        }
    }

    // MARK: - 手書き

    private typealias Point = (x: Double, y: Double, width: Double)

    /// 「田」の筆跡(欄の幅を 1 とした位置と，太さの倍率)と，書く時間(ミリ秒)．残りの時間は，ペンを上げて次へ移る
    private static let strokes: [(points: [Point], time: Double)] = [
        ([(0.262, 0.262, 0.75), (0.256, 0.36, 1.05), (0.268, 0.50, 1), (0.279, 0.64, 0.95), (0.292, 0.762, 1.12)], 300),
        ([(0.258, 0.272, 0.8), (0.38, 0.252, 0.92), (0.53, 0.236, 0.9), (0.668, 0.226, 1), (0.727, 0.232, 1.22), (0.738, 0.262, 1.15),
          (0.732, 0.38, 1), (0.722, 0.53, 0.95), (0.712, 0.66, 0.95), (0.702, 0.772, 1.1)], 520),
        ([(0.492, 0.248, 0.8), (0.497, 0.36, 1), (0.494, 0.52, 0.95), (0.497, 0.64, 0.9), (0.495, 0.735, 0.72)], 280),
        ([(0.284, 0.508, 0.8), (0.40, 0.494, 0.95), (0.54, 0.486, 0.92), (0.64, 0.484, 0.85), (0.700, 0.488, 0.7)], 260),
        ([(0.290, 0.742, 0.85), (0.41, 0.735, 1), (0.55, 0.728, 0.95), (0.65, 0.727, 1), (0.716, 0.733, 1.12)], 300),
    ]
    /// 太さの基準(欄の幅に対する割合)と，書き終えてから候補を出すまで(ミリ秒)
    private static let strokeWidth = 0.034, recognized = 560.0

    /// 筆跡を，なめらかな曲線の上の細かい点にする
    private static func trace(_ stroke: [Point]) -> [Point] {
        let parts = 14
        func point(_ index: Int) -> Point { stroke[min(max(index, 0), stroke.count - 1)] }
        var points: [Point] = []
        for index in 0..<(stroke.count - 1) {
            let (a, b, c, d) = (point(index - 1), point(index), point(index + 1), point(index + 2))
            for step in 0..<parts {
                let t = Double(step) / Double(parts)
                func curve(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    let second = 2 * a - 5 * b + 4 * c - d, third = 3 * b - a - 3 * c + d
                    return 0.5 * (2 * b + (c - a) * t + second * t * t + third * t * t * t)
                }
                points.append((curve(a.x, b.x, c.x, d.x), curve(a.y, b.y, c.y, d.y), b.width + (c.width - b.width) * t))
            }
        }
        return points + [point(stroke.count - 1)]
    }

    /// 手書きの欄に，人の筆の運びで「田」を書く．書き終えて一拍おいてから候補が出る
    private func paintHandwriting(_ drawn: Int, _ candidate: String, _ elapsed: Double) {
        let side = min(room.height, 340), isDone = drawn >= Self.strokes.count
        let shown = isDone ? springy((elapsed - Self.recognized) / 520) : 0
        // 候補が出ると，欄が左へ寄って場所を空ける
        let moved = isDone ? eased((elapsed - Self.recognized + 80) / 420) : 0
        let field = StageRect(around: StagePoint(room.midX - 110 * moved, room.midY), side, side)
        glass(field, 30, 0.13)
        for step in 0..<14 {
            let at = 22 + Double(step) * (side - 44) / 14, length = (side - 44) / 28
            canvas.fillRound(StageRect(field.x + at, field.midY - 0.6, length, 1.2), radius: 0, white.opacity(0.2))
            canvas.fillRound(StageRect(field.midX - 0.6, field.y + at, 1.2, length), radius: 0, white.opacity(0.2))
        }
        for (index, stroke) in Self.strokes.prefix(drawn).enumerated() {
            let points = Self.trace(stroke.points)
            // 出だしと終わりをゆっくりにする
            let t = clamped(elapsed / stroke.time), share = index + 1 == drawn ? 0.75 * eased(t) + 0.25 * t : 1
            for point in points.prefix(Int((Double(points.count - 1) * share).rounded()) + 1) {
                let radius = side * Self.strokeWidth * point.width / 2
                let middle = StagePoint(field.x + side * point.x, field.y + side * point.y)
                canvas.fillRound(StageRect(around: middle, radius * 2, radius * 2), radius: radius, white)
            }
        }
        if shown > 0 {
            let place = StageRect(around: StagePoint(room.midX + 190, room.midY), 132 * shown, 132 * shown)
            canvas.softShadow(place, corner: 30 * shown, blur: 24, drop: 10, strength: 0.26)
            canvas.fillRound(place, radius: 30 * shown, paper)
            heavy(84 * shown).center(canvas, candidate, at: place.midX, middle: place.midY, ink)
        }
    }

    // MARK: - ゲーム

    /// 押すキーと入力モードを主役にする．W で動かし，チャットは日本語で打ち，送ると英数に戻る
    private func paintGame(_ isPressed: Bool, _ isJapanese: Bool, _ chat: String, _ sent: String, _ elapsed: Double) {
        // 入力モード．切り替わったコマでは，縦の軸で半回転する
        let turn = chat.isEmpty && sent.isEmpty ? 1 : clamped(elapsed / 300)
        let wide = max(abs(1 - 2 * turn), 0.06), showsJapanese = isJapanese != (turn < 0.5), lit = showsJapanese ? 1.0 : 0
        let badge = StageRect(around: StagePoint(room.x + 66, room.y + 116), 116 * wide, 116)
        canvas.softShadow(badge, corner: 28 * wide, blur: 22, drop: 8, strength: 0.2)
        canvas.fillRound(badge, radius: min(28, badge.width / 2), white.opacity(0.2 + 0.8 * lit))
        if wide > 0.3 { heavy(64 * wide).center(canvas, showsJapanese ? "あ" : "A", at: badge.midX, middle: badge.midY, white.mixed(ink, lit)) }
        // 移動のキー．日本語を打っているあいだは控えめにする
        let isPlaying = chat.isEmpty, cell = 68.0, gap = 8.0, left = room.maxX - cell * 3 - gap * 2 - 20, top = room.y + 46
        for (key, column, row) in [("W", 1.0, 0.0), ("A", 0, 1), ("S", 1, 1), ("D", 2, 1)] {
            let down = key == "W" && isPressed ? 1 - eased((elapsed - 180) / 220) : 0
            let place = StageRect(left + column * (cell + gap), top + row * (cell + gap) + 4 * down, cell, cell), alpha = isPlaying ? 0.2 : 0.08
            canvas.fillRound(place, radius: 18, white.opacity(alpha + (1 - alpha) * down))
            heavy(30).center(canvas, key, at: place.midX, middle: place.midY, white.mixed(ink, down).opacity(isPlaying ? 1 : 0.45))
        }
        // 走っている速さを，下を流れる線で見せる
        let speed = isPressed ? 1 - eased((elapsed - 200) / 500) : 0
        for index in 0..<7 where speed > 0 {
            let step = Double(index), period = room.width + 80, moved = step * 137 - elapsed * (0.5 + step * 0.04)
            let x = moved - (moved / period).rounded(.down) * period - 80, start = max(x, 0)
            let length = min(max(64 + step * 6 + min(x, 0), 0), max(room.width - start, 0))
            guard length > 1 else { continue }
            let drop = (step * 5).truncatingRemainder(dividingBy: 21) * 1.6
            canvas.fillRound(StageRect(room.x + start, room.y + 246 + drop, length, 3), radius: 1.5, white.opacity(0.5 * speed))
        }
        let line = heavy(46), middle = room.y + 330
        if !chat.isEmpty {
            // 1 字ずつ打つ
            let part = String(chat.prefix(Int(max((elapsed - 300) / 130, 0)))), end = room.x + (part.isEmpty ? 8 : 12 + line.width(part))
            line.draw(canvas, part, left: room.x + 8, middle: middle, white)
            canvas.fillRound(StageRect(end, middle - 25, 4, 50), radius: 2, StageTokens.caret)
        }
        if !sent.isEmpty {
            // 吹き出しになって，浮かび上がる
            let t = springy(elapsed / 640), rise = 26 * (1 - t), shown = clamped(t)
            let place = StageRect(room.x, middle - 41 + rise, line.width(sent) + 52, 82)
            canvas.softShadow(place, corner: 30, blur: 20, drop: 8, strength: 0.24 * shown)
            canvas.fillRound(place, radius: 30, paper.opacity(shown))
            canvas.fillRound(StageRect(around: StagePoint(place.x + 26, place.maxY + 1), 20, 20), radius: 10, paper.opacity(shown))
            line.draw(canvas, sent, left: place.x + 26, middle: middle + rise, ink)
        }
    }

    // MARK: - 入力した文字の扱い

    /// 端に触れた所がふくらむ，丸い角の輪郭
    private func bulged(_ rect: StageRect, _ corner: Double, _ touches: [(at: StagePoint, strength: Double)]) -> [StagePoint] {
        var points: [StagePoint] = []
        func side(_ from: StagePoint, _ to: StagePoint, _ count: Int) {
            for step in 0..<count {
                let t = Double(step) / Double(count)
                points.append(StagePoint(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t))
            }
        }
        side(StagePoint(rect.x + corner, rect.y), StagePoint(rect.maxX - corner, rect.y), 40)
        side(StagePoint(rect.maxX, rect.y + corner), StagePoint(rect.maxX, rect.maxY - corner), 26)
        side(StagePoint(rect.maxX - corner, rect.maxY), StagePoint(rect.x + corner, rect.maxY), 40)
        side(StagePoint(rect.x, rect.maxY - corner), StagePoint(rect.x, rect.y + corner), 26)
        // 角は，隣り合う辺の端をなめらかにつなぐ
        var smooth: [StagePoint] = []
        for (index, point) in points.enumerated() {
            smooth.append(point)
            let next = points[(index + 1) % points.count]
            guard abs(next.x - point.x) > 1, abs(next.y - point.y) > 1 else { continue }
            let isVertical = abs(point.x - rect.x) < 0.5 || abs(point.x - rect.maxX) < 0.5
            let bend = isVertical ? StagePoint(point.x, next.y) : StagePoint(next.x, point.y)
            for step in 1..<9 {
                let t = Double(step) / 9, u = 1 - t
                smooth.append(StagePoint(u * u * point.x + 2 * u * t * bend.x + t * t * next.x, u * u * point.y + 2 * u * t * bend.y + t * t * next.y))
            }
        }
        return smooth.map { point in
            let dx = point.x - rect.midX, dy = point.y - rect.midY, far = max(length(dx, dy), 1)
            let push = touches.reduce(0.0) { $0 + $1.strength * exponential(-power(point.distance(to: $1.at) / 74, 2)) }
            return StagePoint(point.x + dx / far * push * 18, point.y + dy / far * push * 18)
        }
    }

    /// パソコンの輪の中で，入力した文字が動き回る．端に触れると押し返され，外へは出ない
    private func paintPrivacy(_ device: String, _ kept: [String], _ now: Double) {
        let ring = StageRect(around: StagePoint(room.midX, room.midY + 6), 600, 300), label = heavy(30), height = 62.0
        var touches: [(at: StagePoint, strength: Double)] = [], places: [(StageRect, String)] = []
        for (index, word) in kept.enumerated() {
            // 端まで進み，ゆっくり止まって，押し返される
            let width = label.width(word) + 48, step = Double(index), turn = (now + step * 2100) / (5200 + step * 900)
            let swing = cosine((turn - turn.rounded(.down)) * 2 * .pi), lane = (ring.height - height) / 2 - 30
            let y = ring.midY + (index.isMultiple(of: 2) ? -1 : 1) * lane * 0.62 + sine(now / 1300 + step * 2) * 7
            let x = ring.midX + swing * ((ring.width - width) / 2 - 8)
            touches.append((StagePoint(swing > 0 ? ring.maxX : ring.x, y), clamped((abs(swing) - 0.93) / 0.07)))
            places.append((StageRect(around: StagePoint(x, y), width, height), word))
        }
        let outline = bulged(ring, 64, touches), closed = outline + outline.prefix(1)
        fillShape(outline, white.opacity(0.12))
        canvas.stroke(closed, width: 9, white.opacity(0.16))
        canvas.stroke(closed, width: 3, white.opacity(0.92))
        for (place, word) in places { pill(label, word, place, on: 1, alpha: 1) }
        bold(17).center(canvas, device, at: ring.midX, middle: ring.y - 24, white)
    }

    // MARK: - 同期

    /// 左のパソコンの設定が，真ん中の共有フォルダを通って，右のパソコンへ同じ順に届く
    private func paintSync(_ device: String, _ other: String, _ folder: String, _ items: [String], _ elapsed: Double?) {
        let width = 256.0, height = 270.0, top = room.y + (room.height - height) / 2 + 16
        let left = StageRect(room.x + 6, top, width, height), right = StageRect(room.maxX - width - 6, top, width, height)
        for (panel, title) in [(left, device), (right, other)] {
            glass(panel, 28, 0.13)
            bold(17).center(canvas, title, at: panel.midX, middle: panel.y - 22, white)
        }
        func row(_ panel: StageRect, _ index: Int) -> StageRect { StageRect(panel.x + 22, panel.y + 27 + Double(index) * 76, panel.width - 44, 60) }
        func travel(_ index: Int) -> Double { elapsed.map { clamped(($0 - 160 - Double(index) * 230) / 820) } ?? 0 }
        // 通るたびに，フォルダが光る
        let hub = StageRect(around: StagePoint(room.midX, left.midY), 132, 88)
        let pulse = elapsed == nil ? 0 : items.indices.map { exponential(-power((travel($0) - 0.5) / 0.16, 2)) }.max() ?? 0
        canvas.fillRound(StageRect(hub.x + 10, hub.y - 12, 54, 26), radius: 9, white.opacity(0.2 + 0.5 * pulse))
        canvas.fillRound(hub, radius: 18, white.opacity(0.26 + 0.64 * pulse))
        bold(17).center(canvas, folder, at: hub.midX, middle: hub.midY, white.mixed(ink, pulse))
        for (index, item) in items.enumerated() {
            pill(heavy(22), item, row(left, index), on: 1, alpha: 1)
            let goal = row(right, index), t = travel(index)
            canvas.strokeRound(goal, radius: 30, width: 1.4, white.opacity(0.34 * (1 - eased(t * 1.4))))
            guard t > 0 else { continue }
            // 左から真ん中へ縮みながら入り，右へ出て元の大きさに戻る
            let along = eased(t), u = 1 - along, from = row(left, index).middle, to = goal.middle
            let bend = StagePoint(hub.midX, 2 * hub.midY - (from.y + to.y) / 2)
            let at = StagePoint(u * u * from.x + 2 * u * along * bend.x + along * along * to.x, u * u * from.y + 2 * u * along * bend.y + along * along * to.y)
            let size = 1 - 0.46 * sine(along * .pi)
            pill(heavy(22 * size), item, StageRect(around: at, goal.width * size, goal.height * size), on: 1, alpha: 1)
        }
    }

    // MARK: - 電卓

    /// コマンドで開いた電卓
    private func paintCalculator(_ title: String, _ elapsed: Double) {
        let shown = springy(elapsed / 560), size = 0.9 + 0.1 * shown
        let window = StageRect(around: StagePoint(room.midX, room.midY + 30 * (1 - shown)), 292 * size, 392 * size)
        canvas.softShadow(window, corner: 28, blur: 30, drop: 16, strength: 0.34)
        canvas.fillRound(window, radius: 28, paper)
        bold(13).center(canvas, title, at: window.midX, middle: window.y + 24, StageTokens.quietInk)
        heavy(58).draw(canvas, "0", left: window.maxX - 26 - heavy(58).width("0"), middle: window.y + 82, ink)
        let cell = 56.0, gap = 10.0, left = window.x + (window.width - cell * 4 - gap * 3) / 2
        for (index, label) in "789÷456×123-0.=+".enumerated() {
            let place = StageRect(left + Double(index % 4) * (cell + gap), window.y + 124 + Double(index / 4) * (cell + gap), cell, cell), isOperator = index % 4 == 3
            canvas.fillRound(place, radius: cell / 2, isOperator ? ink : ink.opacity(0.07))
            heavy(22).center(canvas, String(label), at: place.midX, middle: place.midY, isOperator ? white : ink)
        }
    }
}
