import AppKit
import CoreText
import HajimeDomain
import QuartzCore

/// 初期設定の舞台(StageTheatre)を，描画用のスレッドで進めて画面に出す．
///
/// Hajime IME の入力はこのプロセスのメインスレッドで処理している．舞台の計算と描画をメインスレッドで行うと，
/// 初期設定を開いているあいだに別のアプリで打ったキーを待たせるので，メインスレッドでは何もしない．
/// 奥の光の面は小さい画像を層(CALayer)に渡して GPU に引き伸ばさせ，字と部品だけを CoreGraphics で描く
final class OnboardingStageRenderer: @unchecked Sendable {
    /// 画面の側に知らせること(押すボタンを出してよいか)
    struct Status: Sendable, Equatable {
        var phase = StagePhase.open
        var scene = StageScene.hero
        /// ページを替えている途中か
        var isChanging = false
        /// 届く通知の見本を見せているか
        var isNotifying = false
        /// 終わりの動きが済み，案内だけを出しているか
        var showsHintOnly = false
    }

    let layer = CALayer()
    private let halo = CALayer()
    private let landing = CALayer()
    private let sky = CALayer()
    private let shape = CAShapeLayer()
    private let ink = CALayer()
    private let queue = DispatchQueue(label: "\(AppIdentity.bundleIdentifier).onboarding-stage", qos: .userInteractive)
    private let report: @Sendable (Status) -> Void
    private let opened = ContinuousClock.now
    /// 後ろのデスクトップが透けるか
    private let isSheer: Bool

    // ---- ここから下は queue の中だけで使う
    private let theatre: StageTheatre
    private var area = StageRect(0, 0, 1200, 760)
    /// 舞台の 1 が何ポイントか(狭い画面だけ 1 より小さい)と，1 ポイントが何ピクセルか
    private var unit = 1.0
    private var pixels = 2.0
    private var context: (value: CGContext, region: StageRect, density: Double)?
    private let shapes = StageShapeCache()
    private var status = Status()
    private var timer: DispatchSourceTimer?
    private var isStopped = false

    /// 1 枚の間隔(ミリ秒)と，止まっているページで光の面をゆっくり流す間隔
    private static let frame = 1000.0 / 60
    private static let drift = 40.0

    init?(isCalm: Bool, isSheer: Bool, report: @escaping @Sendable (Status) -> Void) {
        guard let faces = Self.faces() else { return nil }
        theatre = StageTheatre(faces: faces, seed: UInt64.random(in: 1...UInt64.max), isCalm: isCalm)
        self.report = report
        self.isSheer = isSheer
        layer.backgroundColor = Self.color(StageTokens.backdrop.opacity(theatre.backdropOpacity(isSheer: isSheer)))
        for part in [halo, landing, sky, ink] {
            part.contentsGravity = .resize
            part.magnificationFilter = .linear
            layer.addSublayer(part)
        }
        sky.mask = shape
    }

    /// 同梱の書体．読めなければ舞台を使わず，今までの画面で見せる
    static func faces() -> StageFaces? {
        func bytes(_ name: String) -> [UInt8]? {
            Bundle.main.url(forResource: name, withExtension: "ttf").flatMap { try? Data(contentsOf: $0) }.map { [UInt8]($0) }
        }
        guard let heavy = bytes("LINESeedJP-ExtraBold.subset"), let bold = bytes("LINESeedJP-Bold.subset") else { return nil }
        return StageFaces(heavy: heavy, bold: bold)
    }

    private static func color(_ color: StageColor) -> CGColor { CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }

    private var now: Double {
        let passed = (ContinuousClock.now - opened).components
        return Double(passed.seconds) * 1000 + Double(passed.attoseconds) / 1e15
    }

    // MARK: - メインスレッドから

    /// 舞台を動かす(ページを替える・値を替えるなど)．すぐに 1 枚描き，動いているあいだ描き続ける
    func perform(_ action: @escaping @Sendable (StageTheatre, Double) -> Void) {
        queue.async { [self] in
            guard !isStopped else { return }
            theatre.step(now)
            action(theatre, now)
            draw()
        }
    }

    /// 見せる大きさ．area は舞台の座標での，画面に出る範囲
    func resize(_ area: StageRect, unit: Double, pixels: Double) {
        queue.async { [self] in
            guard !isStopped, area != self.area || unit != self.unit || pixels != self.pixels else { return }
            (self.area, self.unit, self.pixels) = (area, unit, pixels)
            draw()
        }
    }

    /// ウィンドウを閉じた
    func stop() {
        queue.async { [self] in
            isStopped = true
            timer?.cancel()
            timer = nil
            context = nil
        }
    }

    // MARK: - 描く

    private func draw() {
        timer?.cancel()
        timer = nil
        guard !isStopped else { return }
        theatre.step(now)
        let backdrop = theatre.backdrop(area)
        let region = inkRegion
        let picture = paint(region)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(x: 0, y: 0, width: area.width * unit, height: area.height * unit)
        layer.backgroundColor = Self.color(StageTokens.backdrop.opacity(theatre.backdropOpacity(isSheer: isSheer)))
        sky.opacity = Float(backdrop.opacity)
        set(halo, backdrop.halo?.picture, backdrop.halo?.area)
        set(landing, backdrop.landing?.picture, backdrop.landing?.area)
        set(sky, backdrop.sky?.picture, backdrop.sky?.area)
        if let sky = backdrop.sky {
            let frame = sky.area
            let path = CGMutablePath()
            if let lines = sky.shape {
                for line in lines where line.count > 2 {
                    path.addLines(between: line.map { CGPoint(x: ($0.x - frame.x) * unit, y: (frame.maxY - $0.y) * unit) })
                    path.closeSubpath()
                }
            } else {
                path.addRect(CGRect(x: 0, y: 0, width: frame.width * unit, height: frame.height * unit))
            }
            shape.frame = CGRect(x: 0, y: 0, width: frame.width * unit, height: frame.height * unit)
            shape.path = path
        }
        ink.contents = picture
        ink.frame = place(region)
        CATransaction.commit()
        // 自分の輪(RunLoop)の無いスレッドなので，ここで画面に渡す
        CATransaction.flush()
        let next = Status(phase: theatre.phase, scene: theatre.scene, isChanging: theatre.left != nil, isNotifying: theatre.isNotifying, showsHintOnly: theatre.showsHintOnly)
        if next != status {
            status = next
            report(next)
        }
        schedule()
    }

    private func schedule() {
        guard !theatre.isCalm, theatre.phase != .closed else { return }
        let wait = theatre.isLively ? Self.frame : min(theatre.rest ?? Self.drift, Self.drift)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .microseconds(Int(max(wait - 4, 1) * 1000)), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.draw() }
        self.timer = timer
        timer.resume()
    }

    /// 舞台の座標の範囲を，左下が原点の層の座標にする
    private func place(_ rect: StageRect) -> CGRect {
        CGRect(x: (rect.x - area.x) * unit, y: (area.maxY - rect.maxY) * unit, width: rect.width * unit, height: rect.height * unit)
    }

    private func set(_ layer: CALayer, _ picture: StagePicture?, _ rect: StageRect?) {
        layer.isHidden = picture == nil
        guard let picture, let rect else { return }
        layer.contents = StageInk.image(picture)
        layer.frame = place(rect)
    }

    /// 字と部品を描く範囲．落ち着いているあいだは窓のまわりだけにする
    private var inkRegion: StageRect {
        guard theatre.phase == .open, theatre.scene != .updates else { return area }
        let left = max(area.x, 60), top = max(area.y, 30)
        return StageRect(left, top, min(area.maxX, 1140) - left, min(area.maxY, 760) - top)
    }

    private func paint(_ region: StageRect) -> CGImage? {
        let density = unit * pixels
        if context?.region != region || context?.density != density {
            let width = Int((region.width * density).rounded(.up)), height = Int((region.height * density).rounded(.up))
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let made = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            context = (made, region, density)
        }
        guard let context = context?.value else { return nil }
        context.saveGState()
        defer { context.restoreGState() }
        context.clear(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        // 左上を原点にし，下を正にする
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: density, y: -density)
        context.translateBy(x: -region.x, y: -region.y)
        theatre.paint(StageInk(context, shapes), area)
        return context.makeImage()
    }
}

/// 作った字の形(StageOutline ごと)と書体
private final class StageShapeCache {
    private var paths: [ObjectIdentifier: (outline: StageOutline, path: CGPath)] = [:]
    private var fonts: [StageFont: CTFont] = [:]

    func path(_ outline: StageOutline) -> CGPath {
        if let known = paths[ObjectIdentifier(outline)] { return known.path }
        let path = CGMutablePath()
        for segment in outline.segments {
            switch segment {
            case .move(let point): path.move(to: CGPoint(x: point.x, y: point.y))
            case .line(let point): path.addLine(to: CGPoint(x: point.x, y: point.y))
            case .curve(let control, let point): path.addQuadCurve(to: CGPoint(x: point.x, y: point.y), control: CGPoint(x: control.x, y: control.y))
            case .close: path.closeSubpath()
            }
        }
        paths[ObjectIdentifier(outline)] = (outline, path)
        return path
    }

    /// 候補ウィンドウの字の書体(製品の候補ウィンドウと同じ，システムの書体と明朝)
    func font(_ font: StageFont) -> CTFont {
        if let known = fonts[font] { return known }
        let weight: NSFont.Weight = font.weight >= 600 ? .semibold : font.weight >= 500 ? .medium : .regular
        let mincho = font.isSerif ? NSFont(name: "HiraMinProN-W3", size: font.size) : nil
        let made = (mincho ?? NSFont.systemFont(ofSize: font.size, weight: weight)) as CTFont
        fonts[font] = made
        return made
    }
}

/// StageCanvas を CoreGraphics で描く
private final class StageInk: StageCanvas {
    private let context: CGContext
    private let shapes: StageShapeCache
    var opacity = 1.0
    private var dx = 0.0
    private var dy = 0.0

    init(_ context: CGContext, _ shapes: StageShapeCache) {
        self.context = context
        self.shapes = shapes
    }

    /// 小さい画像(アルファを掛けた RGBA)
    static func image(_ picture: StagePicture) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(picture.pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func setFill(_ color: StageColor) { context.setFillColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha * opacity) }
    private func setStroke(_ color: StageColor) { context.setStrokeColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha * opacity) }
    private func rect(_ rect: StageRect) -> CGRect { CGRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height) }

    private func round(_ rect: CGRect, _ radius: Double) -> CGPath {
        let limit = min(max(radius, 0), rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: limit, cornerHeight: limit, transform: nil)
    }

    func fill(_ outline: StageOutline, _ place: StageAffine, _ color: StageColor) {
        guard color.alpha * opacity > 0 else { return }
        context.saveGState()
        context.concatenate(CGAffineTransform(a: place.a, b: place.b, c: place.c, d: place.d, tx: place.dx + dx, ty: place.dy + dy))
        context.addPath(shapes.path(outline))
        setFill(color)
        context.fillPath(using: .winding)
        context.restoreGState()
    }

    func stroke(_ points: [StagePoint], width: Double, _ color: StageColor) {
        guard points.count > 1, color.alpha * opacity > 0 else { return }
        context.addLines(between: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
        context.setLineWidth(width)
        context.setLineCap(.butt)
        setStroke(color)
        context.strokePath()
    }

    func fill(_ picture: StagePicture, in area: StageRect, shape: [StagePoint]?) {
        guard let image = Self.image(picture) else { return }
        context.saveGState()
        if let shape, shape.count > 2 {
            context.addLines(between: shape.map { CGPoint(x: $0.x + dx, y: $0.y + dy) })
            context.closePath()
            context.clip()
        }
        context.setAlpha(opacity)
        context.interpolationQuality = .medium
        // 画像は上下が逆に描かれるので，返してから置く
        context.translateBy(x: area.x + dx, y: area.maxY + dy)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: area.width, height: area.height))
        context.restoreGState()
    }

    func fillRound(_ rect: StageRect, radius: Double, _ color: StageColor) {
        guard rect.width > 0, rect.height > 0, color.alpha * opacity > 0 else { return }
        setFill(color)
        if radius <= 0 {
            context.fill(self.rect(rect))
        } else {
            context.addPath(round(self.rect(rect), radius))
            context.fillPath()
        }
    }

    func strokeRound(_ rect: StageRect, radius: Double, width: Double, _ color: StageColor) {
        let inner = self.rect(rect).insetBy(dx: width / 2, dy: width / 2)
        guard inner.width > 0, inner.height > 0, color.alpha * opacity > 0 else { return }
        context.addPath(round(inner, radius - width / 2))
        context.setLineWidth(width)
        setStroke(color)
        context.strokePath()
    }

    private func line(_ text: String, _ font: StageFont, _ color: CGColor?) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): shapes.font(font)]
        if let color { attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    func text(_ text: String, left: Double, middle: Double, _ font: StageFont, _ color: StageColor) {
        guard color.alpha * opacity > 0 else { return }
        let face = shapes.font(font)
        let ascent = Double(CTFontGetAscent(face)), descent = Double(CTFontGetDescent(face))
        context.saveGState()
        // 下が正の座標なので，字だけ上下を返す
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: left + dx, y: middle + dy + (ascent - descent) / 2)
        CTLineDraw(line(text, font, CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha * opacity)), context)
        context.restoreGState()
    }

    func textWidth(_ text: String, _ font: StageFont) -> Double { CTLineGetTypographicBounds(line(text, font, nil), nil, nil, nil) }

    func pushClip(_ rect: StageRect) {
        context.saveGState()
        context.clip(to: self.rect(StageRect(rect.x, rect.y, max(rect.width, 0), max(rect.height, 0))))
    }

    func popClip() { context.restoreGState() }

    func translate(_ dx: Double, _ dy: Double) {
        self.dx += dx
        self.dy += dy
    }
}
