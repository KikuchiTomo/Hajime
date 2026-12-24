import AppKit
import CoreText
import HajimeDomain
import Metal

/// 舞台の小さい字と候補ウィンドウの字を作っておき，GPU から使う一覧．いっぱいになったら，次のコマの前に作り直す
final class StageLetterSheet {
    /// 輪郭の字 1 つ．box は字の大きさを 1 とした範囲，uv は一覧の中の範囲(0〜1)
    struct Cell {
        var box: StageRect
        var uv: SIMD4<Float>
    }

    /// 1 行の字．大きさは舞台の長さ．left は書き始めからのずれ，middle は上の端から上下の真ん中まで
    struct Line {
        var uv: SIMD4<Float>
        var width, height, left, middle: Double
        /// 絵文字などの，字が色を持つ行
        var hasColor: Bool
    }

    private struct LineKey: Hashable {
        var text: String
        var font: StageFont
        var density: Double
    }

    /// 棚に並べて置き場所を決める
    private struct Shelf {
        let width, height: Int
        private var x = 0, y = 0, tall = 0

        init(_ width: Int, _ height: Int) { (self.width, self.height) = (width, height) }

        mutating func place(_ width: Int, _ height: Int) -> (x: Int, y: Int)? {
            if x + width > self.width { (x, y, tall) = (0, y + tall, 0) }
            guard width <= self.width, y + height <= self.height else { return nil }
            defer { x += width; tall = max(tall, height) }
            return (x, y)
        }
    }

    private static let sheet = (width: 4096, height: 2048), paint = (width: 1024, height: 1024)
    /// 縮めて描いたときに隣の字がにじまない余白(ピクセル)
    private static let margin = 8

    let size: Double
    private let device: MTLDevice
    /// 濃さだけの一覧と，色を持つ字の一覧
    private(set) var texture: MTLTexture
    private(set) var colorTexture: MTLTexture
    private var shelf = Shelf(sheet.width, sheet.height), colorShelf = Shelf(paint.width, paint.height)
    private var cells: [ObjectIdentifier: (outline: StageOutline, cell: Cell?)] = [:]
    private var lines: [LineKey: Line] = [:]
    private var fonts: [StageFont: CTFont] = [:]
    private var needsSmaller = false, isFull = false

    init?(device: MTLDevice, size: Double) {
        guard let texture = Self.make(device, .r8Unorm, Self.sheet, mipmapped: true), let color = Self.make(device, .rgba8Unorm, Self.paint, mipmapped: false) else { return nil }
        self.device = device
        self.size = size
        self.texture = texture
        colorTexture = color
    }

    private static func make(_ device: MTLDevice, _ format: MTLPixelFormat, _ size: (width: Int, height: Int), mipmapped: Bool) -> MTLTexture? {
        let made = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.width, height: size.height, mipmapped: mipmapped)
        if mipmapped { made.mipmapLevelCount = 4 }
        made.usage = [.shaderRead, .renderTarget]
        return device.makeTexture(descriptor: made)
    }

    /// コマの前に呼ぶ．前のコマで入り切らなかったら，空にして作り直す(前のコマが読んでいるので，画像ごと替える)
    func renew() {
        guard isFull, let texture = Self.make(device, .r8Unorm, Self.sheet, mipmapped: true), let color = Self.make(device, .rgba8Unorm, Self.paint, mipmapped: false) else { return }
        (self.texture, colorTexture) = (texture, color)
        (shelf, colorShelf) = (Shelf(Self.sheet.width, Self.sheet.height), Shelf(Self.paint.width, Self.paint.height))
        cells = [:]
        lines = [:]
        isFull = false
    }

    /// 増えた字の，縮めたときに使う小さい画像を作る
    func prepare(_ commands: MTLCommandBuffer) {
        guard needsSmaller, let encoder = commands.makeBlitCommandEncoder() else { return }
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
        needsSmaller = false
    }

    // MARK: - 輪郭の字

    func cell(_ outline: StageOutline) -> Cell? {
        if let known = cells[ObjectIdentifier(outline)] { return known.cell }
        let made = draw(outline)
        if made == nil, isFull { return nil }
        cells[ObjectIdentifier(outline)] = (outline, made)
        return made
    }

    private func draw(_ outline: StageOutline) -> Cell? {
        let path = CGMutablePath()
        for segment in outline.segments {
            switch segment {
            case .move(let point): path.move(to: CGPoint(x: point.x, y: point.y))
            case .line(let point): path.addLine(to: CGPoint(x: point.x, y: point.y))
            case .curve(let control, let point): path.addQuadCurve(to: CGPoint(x: point.x, y: point.y), control: CGPoint(x: control.x, y: control.y))
            case .close: path.closeSubpath()
            }
        }
        let bounds = path.boundingBoxOfPath
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return nil }
        let margin = Double(Self.margin), width = Int((bounds.width * size).rounded(.up)) + Self.margin * 2, height = Int((bounds.height * size).rounded(.up)) + Self.margin * 2
        guard let place = place(width, height), let context = Self.gray(width, height) else { return nil }
        context.scaleBy(x: size, y: size)
        context.translateBy(x: margin / size - bounds.minX, y: margin / size - bounds.minY)
        context.addPath(path)
        context.setFillColor(gray: 1, alpha: 1)
        context.fillPath(using: .winding)
        // 輪郭は下が正なので，画像の 1 行目(いちばん上)が輪郭の下の端になる．上下を返して置く
        write(context, at: place, to: texture, bytes: 1)
        needsSmaller = true
        let box = StageRect(bounds.minX - margin / size, bounds.minY - margin / size, Double(width) / size, Double(height) / size)
        let sheet = (width: Float(Self.sheet.width), height: Float(Self.sheet.height))
        return Cell(box: box, uv: SIMD4(Float(place.x) / sheet.width, Float(place.y + height) / sheet.height, Float(width) / sheet.width, -Float(height) / sheet.height))
    }

    private func place(_ width: Int, _ height: Int) -> (x: Int, y: Int)? {
        let place = shelf.place(width, height)
        if place == nil { isFull = true }
        return place
    }

    private static func gray(_ width: Int, _ height: Int) -> CGContext? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func write(_ context: CGContext, at place: (x: Int, y: Int), to texture: MTLTexture, bytes: Int) {
        guard let data = context.data else { return }
        texture.replace(region: MTLRegionMake2D(place.x, place.y, context.width, context.height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
    }

    // MARK: - OS の書体の字

    /// 候補ウィンドウの字の書体(製品の候補ウィンドウと同じ，システムの書体と明朝)
    private func font(_ font: StageFont) -> CTFont {
        if let known = fonts[font] { return known }
        let weight: NSFont.Weight = font.weight >= 600 ? .semibold : font.weight >= 500 ? .medium : .regular
        let mincho = font.isSerif ? NSFont(name: "HiraMinProN-W3", size: font.size) : nil
        let made = (mincho ?? NSFont.systemFont(ofSize: font.size, weight: weight)) as CTFont
        fonts[font] = made
        return made
    }

    private func layout(_ text: String, _ font: StageFont) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): self.font(font), .init(kCTForegroundColorFromContextAttributeName as String): true]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    func width(_ text: String, _ font: StageFont) -> Double { CTLineGetTypographicBounds(layout(text, font), nil, nil, nil) }

    func line(_ text: String, _ font: StageFont, density: Double) -> Line? {
        let key = LineKey(text: text, font: font, density: density)
        if let known = lines[key] { return known }
        let layout = layout(text, font), face = self.font(font), pad = 3.0
        let ascent = Double(CTFontGetAscent(face)), descent = Double(CTFontGetDescent(face)), breadth = CTLineGetTypographicBounds(layout, nil, nil, nil)
        // 代わりの書体の字は，元の書体より背が高いことがある
        let tall = ascent + descent + pad * 2 + font.size * 0.4
        let width = Int(((breadth + pad * 2) * density).rounded(.up)), height = Int((tall * density).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        let runs = CTLineGetGlyphRuns(layout) as? [CTRun] ?? []
        let hasColor = runs.contains { run in
            guard let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
            // swiftlint:disable:next force_cast
            return CTFontGetSymbolicTraits(used as! CTFont).contains(.traitColorGlyphs)
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)
        let context = hasColor
            ? space.flatMap { CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) }
            : Self.gray(width, height)
        guard let context, let place = hasColor ? colorShelf.place(width, height) : shelf.place(width, height) else {
            isFull = true
            return nil
        }
        let below = (tall - ascent - descent) / 2 + descent
        context.scaleBy(x: density, y: density)
        context.setFillColor(gray: 1, alpha: 1)
        context.textPosition = CGPoint(x: pad, y: below)
        CTLineDraw(layout, context)
        write(context, at: place, to: hasColor ? colorTexture : texture, bytes: hasColor ? 4 : 1)
        let sheet = hasColor ? Self.paint : Self.sheet
        let made = Line(uv: SIMD4(Float(place.x) / Float(sheet.width), Float(place.y) / Float(sheet.height), Float(width) / Float(sheet.width), Float(height) / Float(sheet.height)),
                        width: Double(width) / density, height: Double(height) / density, left: -pad, middle: Double(height) / density - below - (ascent - descent) / 2, hasColor: hasColor)
        lines[key] = made
        return made
    }
}

/// 輪郭を，描く大きさに合わせて折れ線にする
enum StageOutlineShape {
    static func lines(_ outline: StageOutline, _ place: StageAffine, density: Double) -> [[StagePoint]] {
        var lines: [[StagePoint]] = [], from = StagePoint(0, 0)
        for segment in outline.segments {
            switch segment {
            case .move(let point):
                from = place.apply(point.x, point.y)
                lines.append([from])
            case .line(let point):
                from = place.apply(point.x, point.y)
                if !lines.isEmpty { lines[lines.count - 1].append(from) }
            case .curve(let control, let point):
                guard !lines.isEmpty else { continue }
                let middle = place.apply(control.x, control.y), to = place.apply(point.x, point.y)
                // 曲がりの深さから，折れ線との差が 0.1 ピクセルほどになる数に分ける
                let bendX = from.x - 2 * middle.x + to.x, bendY = from.y - 2 * middle.y + to.y
                let depth = (bendX * bendX + bendY * bendY).squareRoot() * density / 4
                let parts = min(max(Int((depth / 0.1).squareRoot().rounded(.up)), 1), 64)
                for part in 1...parts {
                    let t = Double(part) / Double(parts), v = 1 - t
                    lines[lines.count - 1].append(StagePoint(v * v * from.x + 2 * v * t * middle.x + t * t * to.x, v * v * from.y + 2 * v * t * middle.y + t * t * to.y))
                }
                from = to
            case .close: break
            }
        }
        return lines
    }
}
