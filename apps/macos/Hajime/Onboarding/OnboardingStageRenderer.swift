import AppKit
import HajimeDomain
import Metal
import QuartzCore

/// 初期設定の舞台(StageTheatre)を，描画用のスレッドで進めて画面に出す．
///
/// Hajime IME の入力はこのプロセスのメインスレッドで処理している．舞台の計算と描画をメインスレッドで行うと，
/// 初期設定を開いているあいだに別のアプリで打ったキーを待たせるので，メインスレッドでは何もしない．
/// 画面の書き換え(CAMetalDisplayLink)に合わせて 1 コマずつ，GPU で描く(OnboardingStageMetal)
final class OnboardingStageRenderer: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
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
        /// GPU の準備ができず，舞台を出せないか
        var isBroken = false
    }

    let layer = CAMetalLayer()
    private let report: @Sendable (Status) -> Void
    /// 舞台は，後ろのデスクトップが透けるウィンドウに置く．OS の「透明度を下げる」がオンでも透かす(暗い所の濃さは舞台が決める)
    private let isSheer = true
    private let loop: StageLoop

    // ---- ここから下は loop のスレッドの中だけで使う
    private var metal: OnboardingStageMetal?
    private let theatre: StageTheatre
    private var link: CAMetalDisplayLink?
    private var area = StageRect(0, 0, 1200, 760)
    /// 舞台の 1 が何ポイントか(狭い画面だけ 1 より小さい)と，1 ポイントが何ピクセルか
    private var unit = 1.0
    private var pixels = 2.0
    private var status = Status()
    /// 最初のコマが画面に出る時刻．準備にかかった時間の分だけ，始まりの動きが飛ばないように，ここから数える
    private var opened: CFTimeInterval?
    /// 舞台の今の時刻(ミリ秒)．画面に出る時刻で進めるので，戻らないようにする
    private var clock = 0.0
    private var drawn = 0.0
    private var watch: Timer?

    /// 画面に出ていないと判断するまでの秒
    private static let hidden = 0.5

    init?(isCalm: Bool, report: @escaping @Sendable (Status) -> Void) {
        guard let faces = Self.faces(), let device = MTLCreateSystemDefaultDevice() else { return nil }
        theatre = StageTheatre(faces: faces, seed: UInt64.random(in: 1...UInt64.max), isCalm: isCalm)
        self.report = report
        loop = StageLoop(name: "\(AppIdentity.bundleIdentifier).onboarding-stage")
        super.init()
        theatre.spread = { rows, row in DispatchQueue.concurrentPerform(iterations: rows, execute: row) }
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        loop.start()
        loop.perform { [self] in
            // シェーダーの準備には時間がかかるので，入力を処理するメインスレッドでは行わない
            guard let metal = OnboardingStageMetal(device) else {
                status.isBroken = true
                return report(status)
            }
            self.metal = metal
            // ぼかした字の一覧も，最初のコマを描く前に作っておく(始まりの場面の途中で止まらないように)
            theatre.prepare()
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self
            // 動きに合わせて，画面が出せるだけの速さで描く
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            // 大きさが決まるまでは描く先を作れないので，決まってから描き始める(resize)
            link.isPaused = true
            link.add(to: .current, forMode: .default)
            self.link = link
            // 別の操作スペースにいて画面に出ないあいだも，終わりの場面を進めて閉じる
            let watch = Timer(timeInterval: Self.hidden, repeats: true) { [weak self] _ in self?.advanceHidden() }
            RunLoop.current.add(watch, forMode: .default)
            self.watch = watch
        }
    }

    /// 同梱の書体．読めなければ舞台を使わず，今までの画面で見せる
    static func faces() -> StageFaces? {
        func bytes(_ name: String) -> [UInt8]? {
            Bundle.main.url(forResource: name, withExtension: "ttf").flatMap { try? Data(contentsOf: $0) }.map { [UInt8]($0) }
        }
        guard let heavy = bytes("LINESeedJP-ExtraBold.subset"), let bold = bytes("LINESeedJP-Bold.subset") else { return nil }
        return StageFaces(heavy: heavy, bold: bold)
    }

    // MARK: - メインスレッドから

    /// 舞台を動かす(ページを替える・値を替えるなど)
    func perform(_ action: @escaping @Sendable (StageTheatre, Double) -> Void) {
        loop.perform { [self] in
            guard link != nil else { return }
            step(to: elapsed(CACurrentMediaTime()))
            action(theatre, clock)
            link?.isPaused = layer.drawableSize.width < 1
        }
    }

    /// 見せる大きさ．area は舞台の座標での，画面に出る範囲
    func resize(_ area: StageRect, unit: Double, pixels: Double) {
        loop.perform { [self] in
            guard link != nil, area != self.area || unit != self.unit || pixels != self.pixels || layer.frame.isEmpty else { return }
            (self.area, self.unit, self.pixels) = (area, unit, pixels)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contentsScale = pixels
            layer.frame = CGRect(x: 0, y: 0, width: area.width * unit, height: area.height * unit)
            layer.drawableSize = CGSize(width: (area.width * unit * pixels).rounded(), height: (area.height * unit * pixels).rounded())
            CATransaction.commit()
            // 自分の輪(RunLoop)のスレッドなので，ここで画面に渡す
            CATransaction.flush()
            link?.isPaused = false
        }
    }

    /// ウィンドウを閉じた
    func stop() {
        loop.perform { [self] in
            link?.invalidate()
            link = nil
            watch?.invalidate()
            watch = nil
            loop.end()
        }
    }

    // MARK: - 描く

    private func elapsed(_ time: CFTimeInterval) -> Double { opened.map { (time - $0) * 1000 } ?? 0 }

    private func step(to now: Double) {
        clock = max(now, clock)
        theatre.step(clock)
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        drawn = CACurrentMediaTime()
        // 画面に出る時刻の絵を描く．描くのにかかる時間が揺れても，動きの速さは揺れない
        guard let metal else { return }
        if opened == nil { opened = update.targetPresentationTimestamp }
        step(to: elapsed(update.targetPresentationTimestamp))
        let backdrop = theatre.backdrop(area, isSheer: isSheer)
        metal.draw(into: update.drawable.texture, area: area, density: unit * pixels, backdrop: StageTokens.backdrop.opacity(theatre.backdropOpacity(isSheer: isSheer))) { canvas in
            Self.paint(backdrop, on: canvas)
            theatre.paint(canvas, area)
        } finish: { commands in
            commands.present(update.drawable)
        }
        notify()
        // 動かさない設定では，変わったときだけ描く
        if theatre.isCalm || theatre.phase == .closed { link.isPaused = true }
    }

    /// 奥の光の面
    static func paint(_ backdrop: StageTheatre.Backdrop, on canvas: StageMetalCanvas) {
        for part in [backdrop.halo, backdrop.landing] {
            if let part { canvas.fill(part.picture, in: part.area, shape: nil) }
        }
        guard let sky = backdrop.sky else { return }
        canvas.opacity = backdrop.opacity
        if let shape = sky.shape { canvas.fill(sky.picture, in: sky.area, shapes: shape) } else { canvas.fill(sky.picture, in: sky.area, shape: nil) }
        canvas.opacity = 1
    }

    private func notify() {
        let next = Status(phase: theatre.phase, scene: theatre.scene, isChanging: theatre.left != nil, isNotifying: theatre.isNotifying, showsHintOnly: theatre.showsHintOnly)
        guard next != status else { return }
        status = next
        report(next)
    }

    /// 画面に出ていないので描かないあいだも，終わりの場面だけは進める
    private func advanceHidden() {
        guard theatre.phase == .ending, link?.isPaused == false, CACurrentMediaTime() - drawn >= Self.hidden else { return }
        step(to: elapsed(CACurrentMediaTime()))
        notify()
    }
}

/// 描画用のスレッドと，その中の輪(RunLoop)
private final class StageLoop: Thread, @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var loop: CFRunLoop?
    private var isEnded = false

    init(name: String) {
        super.init()
        self.name = name
        qualityOfService = .userInteractive
    }

    override func start() {
        super.start()
        ready.wait()
    }

    override func main() {
        loop = CFRunLoopGetCurrent()
        ready.signal()
        // 待つものが 1 つも無い輪はすぐに終わるので，終わるまで回し直す
        let keep = Port()
        RunLoop.current.add(keep, forMode: .default)
        while !isEnded { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
    }

    /// このスレッドの中で，順に動かす
    func perform(_ action: @escaping @Sendable () -> Void) {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue, action)
        CFRunLoopWakeUp(loop)
    }

    /// 動かしている中から呼び，スレッドを終える
    func end() {
        isEnded = true
        CFRunLoopStop(CFRunLoopGetCurrent())
    }
}
