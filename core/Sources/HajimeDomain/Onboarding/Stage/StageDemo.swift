/// 機能の紹介の実演のうち，舞台(描画用のスレッド)が描く分．候補のウィンドウは，アプリの側が製品の部品で重ねる
public struct StageDemo: Sendable, Equatable {
    /// 製品に部品の無い絵．あれば，文の代わりに描く
    public var art: StageArt?
    /// 打つ文．絵だけを見せるコマでは nil
    public var line: StageLine?
    public var camera: StageCamera
    /// 絵のコマ・入力中の文字・確定が替わるたびに変わる番号．替わったら，動きを初めから付ける
    public var frame: Int
    public var textChange: Int
    public var commitChange: Int

    public init(art: StageArt? = nil, line: StageLine? = nil, camera: StageCamera, frame: Int, textChange: Int, commitChange: Int) {
        self.art = art
        self.line = line
        self.camera = camera
        self.frame = frame
        self.textChange = textChange
        self.commitChange = commitChange
    }
}

/// 打つ文 1 行．実演の座標で，左の端と上下の真ん中が決まっている
public struct StageLine: Sendable, Equatable {
    public var committed: String
    public var segments: [OnboardingFrame.Segment]
    public var after: String
    public var cursor: Int
    public var selection: Range<Int>?
    /// 修正した字の色(候補のウィンドウのテーマの補正の色)
    public var correction: StageColor

    public init(_ frame: OnboardingFrame, correction: StageColor) {
        committed = frame.committed
        segments = frame.segments
        after = frame.after
        cursor = frame.cursor
        selection = frame.selection
        self.correction = correction
    }

    /// 字の大きさ・左の端・上下の真ん中・字の間(字の大きさに対する割合)・文節の間
    public static let size = 19.0
    static let left = 36.0, middle = 119.0, spacing = -0.03, gap = 2.0
}

/// 打つ文の幅を測る．大きい書体に無い字(絵文字など)の幅は，呼ぶ側の OS の書体で測る
public struct StageLineMeasure {
    private let faces: StageFaces
    private let fallback: (String) -> Double

    public init(faces: StageFaces, fallback: @escaping (String) -> Double) {
        self.faces = faces
        self.fallback = fallback
    }

    /// 字の大きさ StageLine.size での幅
    public func width(_ text: some StringProtocol) -> Double {
        text.reduce(0) { $0 + (faces.heavy.glyph($1).map { ($0.advance + StageLine.spacing) * StageLine.size } ?? fallback(String($1))) }
    }

    /// 確定した文字と，文節ごとの左端と右端
    func edges(_ line: StageLine) -> [(left: Double, right: Double)] {
        let end = StageLine.left + width(line.committed)
        var edges = [(left: StageLine.left, right: end)], x = end
        for segment in line.segments {
            let width = width(segment.text)
            edges.append((x, x + width))
            x += width + StageLine.gap
        }
        return edges
    }
}

/// 実演の動きの時計(StageTheatre が持つ)
struct StageDemoClock {
    var value: StageDemo
    /// コマ・文字・確定・構図が替わった時．文字と確定は，始めは替わっていない
    var started: Double
    var textChanged = -Double.infinity
    var commitChanged = -Double.infinity
    var cameraChanged = -Double.infinity
    var cameraFrom: StageCamera

    init(_ value: StageDemo, _ now: Double) {
        self.value = value
        started = now
        cameraFrom = value.camera
    }

    mutating func update(_ next: StageDemo, _ now: Double, isCalm: Bool) {
        if next.camera != value.camera {
            cameraFrom = camera(now, isCalm: isCalm)
            cameraChanged = now
        }
        if next.frame != value.frame { started = now }
        if next.textChange != value.textChange { textChanged = now }
        if next.commitChange != value.commitChange { commitChanged = now }
        value = next
    }

    private func progress(_ from: Double, _ length: Double, _ now: Double, isCalm: Bool) -> Double {
        isCalm ? 1 : StageEasing(0.22, 1, 0.36, 1)(clamped((now - from) / length))
    }

    func camera(_ now: Double, isCalm: Bool) -> StageCamera { cameraFrom.mixed(value.camera, progress(cameraChanged, StageCamera.length, now, isCalm: isCalm)) }
    func text(_ now: Double, _ length: Double, isCalm: Bool) -> Double { progress(textChanged, length, now, isCalm: isCalm) }
    func commit(_ now: Double, isCalm: Bool) -> Double { progress(commitChanged, 450, now, isCalm: isCalm) }
}

extension StageCamera {
    func mixed(_ to: StageCamera, _ t: Double) -> StageCamera {
        // 倍率は，比で進める(近づく速さが一定に見える)
        StageCamera(scale: scale * power(to.scale / scale, t), x: x + (to.x - x) * t, y: y + (to.y - y) * t)
    }
}

extension StageTheatre {
    /// ページごとに違う向きから入ってくる，実演のずれ
    private static let entrances = [(0.0, 46.0), (60, 0), (0, 0), (0, -40), (-60, 10), (0, 30)]

    /// 機能の紹介の実演を描く
    func paintDemo(_ canvas: any StageCanvas, _ demo: StageDemoClock, layout: StageLayout, page: Int, elapsed: Double) {
        let t = isCalm ? 1 : clamped((elapsed - 60) / 900), rest = 1 - StageEasing(0.16, 1.18, 0.3, 1)(t), from = Self.entrances[page % Self.entrances.count]
        let shown = content.alpha
        canvas.opacity = shown * min(t / 0.4, 1)
        canvas.translate(from.0 * rest, from.1 * rest)
        if let art = demo.value.art {
            let artist = StageArtist(faces: faces, canvas: canvas, room: StageCamera.room(layout))
            artist.paint(art, elapsed: isCalm ? 1e6 : now - demo.started, now: isCalm ? 42_550 : now)
        } else if let line = demo.value.line {
            paintLine(canvas, line, demo)
        }
        canvas.translate(-from.0 * rest, -from.1 * rest)
        canvas.opacity = shown
    }

    /// 打つ文．確定した直後は下線を薄くしていき，変換された字は浮かび上がらせる
    private func paintLine(_ canvas: any StageCanvas, _ line: StageLine, _ demo: StageDemoClock) {
        let camera = demo.camera(now, isCalm: isCalm), scale = camera.scale, size = StageLine.size
        let system = StageFont(size: size * scale, weight: 400, isSerif: false)
        let measure = StageLineMeasure(faces: faces) { canvas.textWidth($0, system) / scale }
        let edges = measure.edges(line), middle = StageLine.middle, rule = middle + size * 0.62, white = StageTokens.white
        func place(_ rect: StageRect) -> StageRect { StageRect(rect.x * scale + camera.x, rect.y * scale + camera.y, rect.width * scale, rect.height * scale) }
        func bar(_ rect: StageRect, _ color: StageColor) { canvas.fillRound(place(rect), radius: min(rect.width, rect.height) / 2 * scale, color) }
        func draw(_ text: String, _ left: Double, _ middle: Double, _ color: StageColor) {
            var x = left
            for character in text {
                let at = StagePoint(x * scale + camera.x, middle * scale + camera.y)
                if let glyph = faces.heavy.glyph(character) {
                    canvas.fill(glyph.outline, .placed(at.x, at.y + faces.heavy.middle * size * scale, size * scale), color)
                    x += (glyph.advance + StageLine.spacing) * size
                } else {
                    canvas.text(String(character), left: at.x, middle: at.y, system, color)
                    x += canvas.textWidth(String(character), system) / scale
                }
            }
        }
        let start = edges[0].left, end = edges[0].right
        if let selection = line.selection {
            let left = start + measure.width(line.committed.prefix(selection.lowerBound)), right = start + measure.width(line.committed.prefix(selection.upperBound))
            canvas.fillRound(place(StageRect(left - 1, middle - size * 0.62, right - left + 2, size * 1.24)), radius: 3 * scale, white.opacity(0.3))
        }
        let commit = 1 - demo.commit(now, isCalm: isCalm)
        if commit > 0, end > start { bar(StageRect(start, rule, end - start, 1.6), white.opacity(commit)) }
        draw(line.committed, start, middle, white)
        var right = end
        for (segment, edge) in zip(line.segments, edges.dropFirst()) {
            right = edge.right
            var shown = 1.0, color = white
            switch segment.style {
            case .reading: break
            case .corrected: color = line.correction.mixed(white, demo.text(now, 500, isCalm: isCalm))
            default: shown = demo.text(now, 320, isCalm: isCalm)
            }
            draw(segment.text, edge.left, middle + (1 - shown) * size * 0.16, color.opacity(shown))
            let isStrong = segment.style == .focused || segment.style == .uncertain
            bar(StageRect(edge.left + 0.4, rule, max(edge.right - edge.left - StageLine.gap, 1), isStrong ? 1.7 : 0.7), segment.style == .uncertain ? StageTokens.caret : white)
        }
        draw(line.after, right, middle, white)
        if !line.segments.contains(where: { $0.style == .focused }) {
            let behind = line.cursor > 0 ? measure.width((line.segments.last?.text ?? "").suffix(line.cursor)) : 0
            bar(StageRect(right - behind + 0.3, middle - size * 0.55, 1.3, size * 1.1), StageTokens.caret)
        }
    }
}
