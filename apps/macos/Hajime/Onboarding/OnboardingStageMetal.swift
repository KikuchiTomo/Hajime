import AppKit
import CoreText
import HajimeDomain
import Metal
import simd

/// 初期設定の舞台を GPU で描く．
///
/// 四角・角の丸い四角・字・小さい画像は，どれも「絵の種類を添えた四角」にして 1 度にまとめて渡す．
/// 大きい字と液体の窓は，三角形を重ねて内側かどうかを数え(ステンシル)，内側だけを塗る．どんなに拡大しても縁がなめらかになる．
/// 1 つのスレッドだけで使う
final class OnboardingStageMetal {
    /// 四角 1 つ．シェーダーの Quad と同じ並び
    private struct Quad {
        var axes: SIMD4<Float>
        var uv: SIMD4<Float>
        var color: SIMD4<Float>
        var clip: SIMD4<Float>
        /// 角の丸い四角の，幅・高さ・角の半径・線の太さ(0 なら塗る)
        var shape: SIMD4<Float>
        var origin: SIMD2<Float>
        var kind: UInt32
        var padding: UInt32 = 0
    }

    private enum Kind: UInt32 {
        case solid, round, mask, picture
    }

    /// 続けて描くもの
    private enum Step {
        /// 四角の列(先頭と数，使う画像，ステンシルの内側だけに塗るか)
        case quads(first: Int, count: Int, texture: Int, isInside: Bool)
        /// 内側を数える三角形(先頭と数)
        case fan(first: Int, count: Int)
    }

    private static let samples = 4
    /// 小さい字を作っておく大きさ(字の大きさ 1 あたりのピクセル)と，これより大きく描く字は形のまま塗る
    private static let glyphSize = 64.0
    /// 使う画像の番号: 字の一覧と，色を持つ字の一覧(0 から先は，コマごとの小さい画像)
    private static let letterSheet = -1, colorSheet = -2
    private static let frames = 3

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let quadState: MTLRenderPipelineState
    private let fanState: MTLRenderPipelineState
    private let free: MTLDepthStencilState
    private let count: MTLDepthStencilState
    private let inside: MTLDepthStencilState
    private let flight = DispatchSemaphore(value: frames)

    private var quads: [Quad] = []
    private var points: [SIMD2<Float>] = []
    private var steps: [Step] = []
    private var textures: [MTLTexture] = []
    private var buffers: [(quads: MTLBuffer?, points: MTLBuffer?)] = Array(repeating: (nil, nil), count: frames)
    private var turn = 0
    private var canvas: (color: MTLTexture, stencil: MTLTexture)?
    /// 小さい画像を写す先(コマの番号ごと・大きさごとに使い回す)と，このコマで使った数
    private var pictures: [[SIMD2<Int32>: (all: [MTLTexture], used: Int)]] = Array(repeating: [:], count: frames)
    /// 何度も描く絵(ぼかした字の一覧)を写した画像．絵ごとに 1 度だけ作る(多くても sheetLimit 枚)
    private var sheets: [(sheet: StageSpriteSheet, texture: MTLTexture)] = []
    private static let sheetLimit = 4
    /// このコマで使った，何度も描く絵の番号(textures の中の位置)
    private var usedSheets: [ObjectIdentifier: Int] = [:]
    fileprivate let letters: StageLetterSheet
    fileprivate var density = 2.0

    init?(_ device: MTLDevice) {
        guard let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil), let letters = StageLetterSheet(device: device, size: Self.glyphSize) else { return nil }
        func state(_ vertex: String, _ fragment: String, writes: Bool) -> MTLRenderPipelineState? {
            let made = MTLRenderPipelineDescriptor()
            made.vertexFunction = library.makeFunction(name: vertex)
            made.fragmentFunction = library.makeFunction(name: fragment)
            made.rasterSampleCount = Self.samples
            made.stencilAttachmentPixelFormat = .stencil8
            let color: MTLRenderPipelineColorAttachmentDescriptor = made.colorAttachments[0]
            color.pixelFormat = .bgra8Unorm
            if writes {
                color.isBlendingEnabled = true
                color.sourceRGBBlendFactor = .one
                color.sourceAlphaBlendFactor = .one
                color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                color.writeMask = []
            }
            return try? device.makeRenderPipelineState(descriptor: made)
        }
        func stencil(_ front: MTLStencilDescriptor?, _ back: MTLStencilDescriptor?) -> MTLDepthStencilState? {
            let made = MTLDepthStencilDescriptor()
            made.frontFaceStencil = front
            made.backFaceStencil = back
            return device.makeDepthStencilState(descriptor: made)
        }
        func rule(_ compare: MTLCompareFunction, _ pass: MTLStencilOperation) -> MTLStencilDescriptor {
            let made = MTLStencilDescriptor()
            made.stencilCompareFunction = compare
            made.depthStencilPassOperation = pass
            return made
        }
        let covered = rule(.notEqual, .zero)
        guard let quadState = state("quadVertex", "quadFragment", writes: true), let fanState = state("fanVertex", "fanFragment", writes: false),
              let free = stencil(nil, nil), let count = stencil(rule(.always, .incrementWrap), rule(.always, .decrementWrap)), let inside = stencil(covered, covered) else { return nil }
        self.device = device
        self.queue = queue
        self.letters = letters
        self.quadState = quadState
        self.fanState = fanState
        self.free = free
        self.count = count
        self.inside = inside
    }

    // MARK: - 1 コマ

    /// 描くものを paint で集め，target に描いて，画面に出す(finish に命令の束を渡す)
    func draw(into target: MTLTexture, area: StageRect, density: Double, backdrop: StageColor, paint: (StageMetalCanvas) -> Void, finish: (MTLCommandBuffer) -> Void) {
        quads.removeAll(keepingCapacity: true)
        points.removeAll(keepingCapacity: true)
        steps.removeAll(keepingCapacity: true)
        textures.removeAll(keepingCapacity: true)
        usedSheets.removeAll(keepingCapacity: true)
        self.density = density
        letters.renew()
        // 3 コマ前を GPU が描き終えるまで待ち，そのコマの置き場所を使う
        flight.wait()
        turn = (turn + 1) % Self.frames
        // このあいだ使わなかった大きさの画像は手放し，残りを使い回す
        pictures[turn] = pictures[turn].filter { $0.value.used > 0 }.mapValues { ($0.all, 0) }
        paint(StageMetalCanvas(self))
        guard let commands = queue.makeCommandBuffer(), let canvas = canvas(for: target) else {
            flight.signal()
            return
        }
        let flight = flight
        commands.addCompletedHandler { _ in flight.signal() }
        letters.prepare(commands)
        let pass = MTLRenderPassDescriptor(), color: MTLRenderPassColorAttachmentDescriptor = pass.colorAttachments[0]
        color.texture = canvas.color
        color.resolveTexture = target
        color.loadAction = .clear
        color.storeAction = .multisampleResolve
        color.clearColor = MTLClearColor(red: backdrop.red * backdrop.alpha, green: backdrop.green * backdrop.alpha, blue: backdrop.blue * backdrop.alpha, alpha: backdrop.alpha)
        pass.stencilAttachment.texture = canvas.stencil
        pass.stencilAttachment.loadAction = .clear
        pass.stencilAttachment.storeAction = .dontCare
        if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
            var view = SIMD4<Float>(Float(area.x), Float(area.y), Float(2 * density / Double(target.width)), Float(2 * density / Double(target.height)))
            encoder.setVertexBytes(&view, length: MemoryLayout.size(ofValue: view), index: 1)
            var pixel = Float(density)
            encoder.setFragmentBytes(&pixel, length: MemoryLayout.size(ofValue: pixel), index: 0)
            encoder.setCullMode(.none)
            if let quadBuffer = fill(\.quads, quads), let pointBuffer = points.isEmpty ? quadBuffer : fill(\.points, points) {
                for step in steps { encode(step, encoder, quadBuffer, pointBuffer) }
            }
            encoder.endEncoding()
        }
        finish(commands)
        commands.commit()
    }

    private func encode(_ step: Step, _ encoder: MTLRenderCommandEncoder, _ quadBuffer: MTLBuffer, _ pointBuffer: MTLBuffer) {
        switch step {
        case .fan(let first, let count):
            encoder.setRenderPipelineState(fanState)
            encoder.setDepthStencilState(self.count)
            encoder.setVertexBuffer(pointBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: first, vertexCount: count)
        case .quads(let first, let count, let texture, let isInside):
            encoder.setRenderPipelineState(quadState)
            encoder.setDepthStencilState(isInside ? inside : free)
            encoder.setStencilReferenceValue(0)
            encoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            encoder.setFragmentTexture(texture == Self.letterSheet ? letters.texture : texture == Self.colorSheet ? letters.colorTexture : textures[texture], index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count, baseInstance: first)
        }
    }

    private func fill<Value>(_ part: WritableKeyPath<(quads: MTLBuffer?, points: MTLBuffer?), MTLBuffer?>, _ values: [Value]) -> MTLBuffer? {
        let length = max(values.count, 1) * MemoryLayout<Value>.stride
        if (buffers[turn][keyPath: part]?.length ?? 0) < length { buffers[turn][keyPath: part] = device.makeBuffer(length: length * 3 / 2, options: .storageModeShared) }
        guard let buffer = buffers[turn][keyPath: part] else { return nil }
        values.withUnsafeBytes { bytes in
            if let start = bytes.baseAddress { buffer.contents().copyMemory(from: start, byteCount: bytes.count) }
        }
        return buffer
    }

    /// なめらかにするための，標本を 4 つずつ持つ描き先．Apple の GPU では，メモリーを使わずに済ませる
    private func canvas(for target: MTLTexture) -> (color: MTLTexture, stencil: MTLTexture)? {
        if let canvas, canvas.color.width == target.width, canvas.color.height == target.height { return canvas }
        func make(_ format: MTLPixelFormat) -> MTLTexture? {
            let made = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: false)
            made.textureType = .type2DMultisample
            made.sampleCount = Self.samples
            made.usage = .renderTarget
            made.storageMode = device.supportsFamily(.apple2) ? .memoryless : .private
            return device.makeTexture(descriptor: made)
        }
        canvas = nil
        guard let color = make(.bgra8Unorm), let stencil = make(.stencil8) else { return nil }
        canvas = (color, stencil)
        return canvas
    }

    // MARK: - 集める

    private static func vector(_ color: StageColor, _ opacity: Double) -> SIMD4<Float> {
        let alpha = color.alpha * opacity
        return SIMD4(Float(color.red * alpha), Float(color.green * alpha), Float(color.blue * alpha), Float(alpha))
    }

    private func add(_ quad: Quad, texture: Int = letterSheet, isInside: Bool = false) {
        if case .quads(let first, let count, let last, false) = steps.last, !isInside, last == texture || quad.kind == Kind.solid.rawValue || quad.kind == Kind.round.rawValue {
            steps[steps.count - 1] = .quads(first: first, count: count + 1, texture: last, isInside: false)
        } else {
            steps.append(.quads(first: quads.count, count: 1, texture: texture, isInside: isInside))
        }
        quads.append(quad)
    }

    fileprivate func addRound(_ rect: StageRect, radius: Double, line: Double, _ color: StageColor, _ opacity: Double, _ clip: SIMD4<Float>) {
        // 縁をぼかす分だけ，外へ広げて描く
        let edge = 1 / density
        add(Quad(axes: SIMD4(Float(rect.width + edge * 2), 0, 0, Float(rect.height + edge * 2)), uv: SIMD4(Float(-rect.width / 2 - edge), Float(-rect.height / 2 - edge), Float(rect.width + edge * 2), Float(rect.height + edge * 2)),
                 color: Self.vector(color, opacity), clip: clip,
                 shape: SIMD4(Float(rect.width / 2), Float(rect.height / 2), Float(min(max(radius, 0), rect.width / 2, rect.height / 2)), Float(line)),
                 origin: SIMD2(Float(rect.x - edge), Float(rect.y - edge)), kind: Kind.round.rawValue))
    }

    fileprivate func addLine(_ from: StagePoint, _ to: StagePoint, width: Double, _ color: StageColor, _ opacity: Double, _ clip: SIMD4<Float>) {
        let dx = to.x - from.x, dy = to.y - from.y, length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }
        let sideX = -dy / length * width, sideY = dx / length * width
        add(Quad(axes: SIMD4(Float(dx), Float(dy), Float(sideX), Float(sideY)), uv: .zero, color: Self.vector(color, opacity), clip: clip, shape: .zero,
                 origin: SIMD2(Float(from.x - sideX / 2), Float(from.y - sideY / 2)), kind: Kind.solid.rawValue))
    }

    /// 字の一覧の一部(uv．0〜1)を，place で移した 1 × 1 の四角に塗る
    fileprivate func addMask(_ place: StageAffine, uv: SIMD4<Float>, _ color: StageColor, _ opacity: Double, _ clip: SIMD4<Float>, keepsColor: Bool = false) {
        add(Quad(axes: SIMD4(Float(place.a), Float(place.b), Float(place.c), Float(place.d)), uv: uv,
                 color: keepsColor ? SIMD4(repeating: Float(color.alpha * opacity)) : Self.vector(color, opacity), clip: clip, shape: .zero,
                 origin: SIMD2(Float(place.dx), Float(place.dy)), kind: (keepsColor ? Kind.picture : Kind.mask).rawValue), texture: keepsColor ? Self.colorSheet : Self.letterSheet)
    }

    fileprivate func addPicture(_ picture: StagePicture, _ area: StageRect, _ opacity: Double, _ clip: SIMD4<Float>, isInside: Bool = false) {
        guard let texture = upload(picture) else { return }
        add(Quad(axes: SIMD4(Float(area.width), 0, 0, Float(area.height)), uv: SIMD4(0, 0, 1, 1), color: SIMD4(repeating: Float(opacity)), clip: clip, shape: .zero,
                 origin: SIMD2(Float(area.x), Float(area.y)), kind: Kind.picture.rawValue), texture: texture, isInside: isInside)
    }

    /// 閉じた折れ線の内側を数える．続けて addPicture か addInside で，数えた所だけを塗る．戻り値は，囲む範囲
    fileprivate func addFans(_ lines: [[StagePoint]]) -> StageRect? {
        var low = StagePoint(.infinity, .infinity), high = StagePoint(-.infinity, -.infinity)
        let first = points.count
        for line in lines where line.count > 2 {
            let start = SIMD2(Float(line[0].x), Float(line[0].y))
            for point in line {
                low = StagePoint(min(low.x, point.x), min(low.y, point.y))
                high = StagePoint(max(high.x, point.x), max(high.y, point.y))
            }
            for index in 1..<line.count - 1 {
                points.append(start)
                points.append(SIMD2(Float(line[index].x), Float(line[index].y)))
                points.append(SIMD2(Float(line[index + 1].x), Float(line[index + 1].y)))
            }
        }
        guard points.count > first else { return nil }
        steps.append(.fan(first: first, count: points.count - first))
        return StageRect(low.x - 1, low.y - 1, high.x - low.x + 2, high.y - low.y + 2)
    }

    fileprivate func addInside(_ area: StageRect, _ color: StageColor, _ opacity: Double, _ clip: SIMD4<Float>) {
        add(Quad(axes: SIMD4(Float(area.width), 0, 0, Float(area.height)), uv: .zero, color: Self.vector(color, opacity), clip: clip, shape: .zero,
                 origin: SIMD2(Float(area.x), Float(area.y)), kind: Kind.solid.rawValue), isInside: true)
    }

    /// sheet の一部(from．絵のピクセル)を，place で移した 1 × 1 の四角に，濃さとして塗る
    fileprivate func addSprite(_ sheet: StageSpriteSheet, _ place: StageAffine, from: StageRect, _ color: StageColor, _ opacity: Double, _ clip: SIMD4<Float>) {
        guard let texture = sheetTexture(sheet) else { return }
        let width = Double(sheet.picture.width), height = Double(sheet.picture.height)
        add(Quad(axes: SIMD4(Float(place.a), Float(place.b), Float(place.c), Float(place.d)),
                 uv: SIMD4(Float(from.x / width), Float(from.y / height), Float(from.width / width), Float(from.height / height)),
                 color: Self.vector(color, opacity), clip: clip, shape: .zero, origin: SIMD2(Float(place.dx), Float(place.dy)), kind: Kind.mask.rawValue), texture: texture)
    }

    /// sheet を写した画像の番号．初めての絵なら，濃さだけの画像にして縮めた段も作る(縮めて描いても滑らかにする)
    private func sheetTexture(_ sheet: StageSpriteSheet) -> Int? {
        if let index = usedSheets[ObjectIdentifier(sheet)] { return index }
        let texture: MTLTexture
        if let known = sheets.first(where: { $0.sheet === sheet }) {
            texture = known.texture
        } else {
            let picture = sheet.picture
            guard picture.width > 0, picture.height > 0 else { return nil }
            let made = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: picture.width, height: picture.height, mipmapped: true)
            guard let created = device.makeTexture(descriptor: made), let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return nil }
            let alpha = stride(from: 3, to: picture.pixels.count, by: 4).map { picture.pixels[$0] }
            alpha.withUnsafeBytes { bytes in
                if let start = bytes.baseAddress { created.replace(region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0, withBytes: start, bytesPerRow: picture.width) }
            }
            // 同じ命令の列なので，このあとのコマより先に済む
            blit.generateMipmaps(for: created)
            blit.endEncoding()
            commands.commit()
            if sheets.count >= Self.sheetLimit { sheets.removeFirst() }
            sheets.append((sheet, created))
            texture = created
        }
        textures.append(texture)
        usedSheets[ObjectIdentifier(sheet)] = textures.count - 1
        return textures.count - 1
    }

    private func upload(_ picture: StagePicture) -> Int? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        let key = SIMD2(Int32(picture.width), Int32(picture.height))
        var known = pictures[turn][key] ?? ([], 0)
        if known.used == known.all.count {
            let made = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: picture.width, height: picture.height, mipmapped: false)
            guard let texture = device.makeTexture(descriptor: made) else { return nil }
            known.all.append(texture)
        }
        let texture = known.all[known.used]
        known.used += 1
        picture.pixels.withUnsafeBytes { bytes in
            if let start = bytes.baseAddress { texture.replace(region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0, withBytes: start, bytesPerRow: picture.width * 4) }
        }
        pictures[turn][key] = known
        textures.append(texture)
        return textures.count - 1
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Quad { float4 axes, uv, color, clip, shape; float2 origin; uint kind; uint padding; };
    struct Point { float4 position [[position]]; float2 uv, at; float4 color [[flat]]; float4 clip [[flat]]; float4 shape [[flat]]; uint kind [[flat]]; };
    static float4 placed(float2 at, float4 view) { return float4((at.x - view.x) * view.z - 1, 1 - (at.y - view.y) * view.w, 0, 1); }
    vertex Point quadVertex(uint corner [[vertex_id]], uint index [[instance_id]], const device Quad *quads [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
        const device Quad &quad = quads[index];
        float2 unit = float2(corner & 1, corner >> 1);
        float2 at = quad.origin + quad.axes.xy * unit.x + quad.axes.zw * unit.y;
        return { placed(at, view), quad.uv.xy + quad.uv.zw * unit, at, quad.color, quad.clip, quad.shape, quad.kind };
    }
    fragment float4 quadFragment(Point in [[stage_in]], texture2d<float> image [[texture(0)]], constant float &pixel [[buffer(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float4 color = in.color;
        float2 inside = min(in.at - in.clip.xy, in.clip.zw - in.at) * pixel + 0.5;
        float shown = saturate(inside.x) * saturate(inside.y);
        if (in.kind == 1) {
            float2 q = abs(in.uv) - in.shape.xy + in.shape.z;
            float far = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - in.shape.z;
            shown *= saturate(0.5 - far * pixel);
            if (in.shape.w > 0) { shown *= saturate(0.5 + (far + in.shape.w) * pixel); }
        } else if (in.kind == 2) {
            shown *= image.sample(smooth, in.uv).r;
        } else if (in.kind == 3) {
            color *= image.sample(smooth, in.uv);
        }
        return color * shown;
    }
    vertex float4 fanVertex(uint index [[vertex_id]], const device float2 *points [[buffer(0)]], constant float4 &view [[buffer(1)]]) { return placed(points[index], view); }
    fragment void fanFragment() {}
    """
}

/// StageCanvas を，GPU に渡す四角と三角形にする
final class StageMetalCanvas: StageCanvas {
    private static let everywhere = SIMD4<Float>(-1e6, -1e6, 1e6, 1e6)

    private let metal: OnboardingStageMetal
    var opacity = 1.0
    private var dx = 0.0
    private var dy = 0.0
    private var clips = [everywhere]
    private var clip: SIMD4<Float> { clips.last ?? Self.everywhere }

    fileprivate init(_ metal: OnboardingStageMetal) { self.metal = metal }

    private func moved(_ rect: StageRect) -> StageRect { StageRect(rect.x + dx, rect.y + dy, rect.width, rect.height) }

    func fill(_ outline: StageOutline, _ place: StageAffine, _ color: StageColor) {
        guard color.alpha * opacity > 0 else { return }
        var place = place
        place.dx += dx
        place.dy += dy
        let size = max((place.a * place.a + place.b * place.b).squareRoot(), (place.c * place.c + place.d * place.d).squareRoot()) * metal.density
        if size <= metal.letters.size, let cell = metal.letters.cell(outline) {
            let box = cell.box, corner = place.apply(box.x, box.y)
            metal.addMask(StageAffine(a: place.a * box.width, b: place.b * box.width, c: place.c * box.height, d: place.d * box.height, dx: corner.x, dy: corner.y), uv: cell.uv, color, opacity, clip)
            return
        }
        guard let area = metal.addFans(StageOutlineShape.lines(outline, place, density: metal.density)) else { return }
        metal.addInside(area, color, opacity, clip)
    }

    func draw(_ sheet: StageSpriteSheet, _ sprites: [StageSprite]) {
        guard opacity > 0 else { return }
        for sprite in sprites where sprite.color.alpha > 0 {
            var place = sprite.place
            place.dx += dx
            place.dy += dy
            metal.addSprite(sheet, place, from: sprite.from, sprite.color, opacity, clip)
        }
    }

    func fill(_ outline: StageOutline, _ place: StageAffine, picture: StagePicture, in area: StageRect) {
        guard opacity > 0 else { return }
        var place = place
        place.dx += dx
        place.dy += dy
        guard metal.addFans(StageOutlineShape.lines(outline, place, density: metal.density)) != nil else { return }
        metal.addPicture(picture, moved(area), opacity, clip, isInside: true)
    }

    func stroke(_ points: [StagePoint], width: Double, _ color: StageColor) {
        guard points.count > 1, color.alpha * opacity > 0 else { return }
        for index in 1..<points.count {
            metal.addLine(StagePoint(points[index - 1].x + dx, points[index - 1].y + dy), StagePoint(points[index].x + dx, points[index].y + dy), width: width, color, opacity, clip)
        }
    }

    func fill(_ picture: StagePicture, in area: StageRect, shape: [StagePoint]?) {
        guard let shape else { return metal.addPicture(picture, moved(area), opacity, clip) }
        fill(picture, in: area, shapes: [shape])
    }

    /// 折れ線がいくつあっても，画像を 1 度だけ塗る
    func fill(_ picture: StagePicture, in area: StageRect, shapes: [[StagePoint]]) {
        guard metal.addFans(shapes.map { $0.map { StagePoint($0.x + dx, $0.y + dy) } }) != nil else { return }
        metal.addPicture(picture, moved(area), opacity, clip, isInside: true)
    }

    func fillRound(_ rect: StageRect, radius: Double, _ color: StageColor) {
        guard rect.width > 0, rect.height > 0, color.alpha * opacity > 0 else { return }
        metal.addRound(moved(rect), radius: radius, line: 0, color, opacity, clip)
    }

    func strokeRound(_ rect: StageRect, radius: Double, width: Double, _ color: StageColor) {
        guard rect.width > 0, rect.height > 0, color.alpha * opacity > 0 else { return }
        metal.addRound(moved(rect), radius: radius, line: width, color, opacity, clip)
    }

    func text(_ text: String, left: Double, middle: Double, _ font: StageFont, _ color: StageColor) {
        guard color.alpha * opacity > 0, let line = metal.letters.line(text, font, density: metal.density) else { return }
        metal.addMask(.init(a: line.width, b: 0, c: 0, d: line.height, dx: left + dx + line.left, dy: middle + dy - line.middle), uv: line.uv, color, opacity, clip, keepsColor: line.hasColor)
    }

    func textWidth(_ text: String, _ font: StageFont) -> Double { metal.letters.width(text, font) }

    func pushClip(_ rect: StageRect) {
        let rect = moved(rect), old = clip
        clips.append(SIMD4(max(old.x, Float(rect.x)), max(old.y, Float(rect.y)), min(old.z, Float(rect.maxX)), min(old.w, Float(rect.maxY))))
    }

    func popClip() { if clips.count > 1 { clips.removeLast() } }

    func translate(_ dx: Double, _ dy: Double) {
        self.dx += dx
        self.dy += dy
    }
}
