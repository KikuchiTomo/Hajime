import AppKit
import HajimeApplication
import HajimeDomain

/// 入力モードを切り替えたとき，入力位置の近くに小さな表示を出す(docs/dev/DESIGN-SYSTEM.md の「モードの表示」)．
/// macOS が入力位置の行のすぐ下に出す入力ソースの表示と重ならないよう，行の上に置く(FloatingPanel.indicatorOrigin)
@MainActor
final class ModeIndicatorController {
    private let view = ModeIndicatorView()
    private let backdrop = GlassBackdrop()
    private let window: NSPanel
    private var hideTask: Task<Void, Never>?
    /// 出すたびに変える番号．消している途中に出し直したら，前の消す処理で隠さない
    private var generation = 0

    init() {
        window = FloatingPanel.make(contentView: view)
    }

    /// 出している表示の長方形(画面の座標)．出していなければ nil．読みのウィンドウを重ねずに置くのに使う
    var frame: NSRect? { window.isVisible ? window.frame : nil }

    /// - Parameter duration: 出しておく時間(秒．設定の modeIndicatorDuration)
    /// - Parameter learningPaused: 学習を一時停止しているとき，止めていることが分かるよう「学習停止中」を添える
    func show(_ mode: InputMode, learningPaused: Bool = false, caret: NSRect, theme: ThemeChoice, duration: Double) {
        show(label: IndicatorLabels.label(for: mode, learningPaused: learningPaused), caret: caret, theme: theme, duration: duration)
    }

    func show(_ style: InputStyle, caret: NSRect, theme: ThemeChoice, duration: Double) {
        show(label: UIStrings.ModeIndicator.label(for: style), caret: caret, theme: theme, duration: duration)
    }

    /// 短い案内(学習の一時停止を切り替えた直後など)を，モード表示と同じ形で出す
    func show(note: String, caret: NSRect, theme: ThemeChoice, duration: Double) {
        show(label: note, caret: caret, theme: theme, duration: duration)
    }

    private func show(label: String, caret: NSRect, theme: ThemeChoice, duration: Double) {
        view.theme = ResolvedTheme.resolve(theme)
        view.label = label
        let size = view.fittingSize
        backdrop.cornerRadius = view.theme.cornerRadius
        _ = FloatingPanel.attach(view, to: window, backdrop: view.theme.isRounded ? backdrop : nil)
        window.setFrame(NSRect(origin: FloatingPanel.indicatorOrigin(for: size, caret: caret), size: size), display: true)
        if view.theme.isRounded { window.invalidateShadow() }
        generation &+= 1
        // 消している途中なら，その動きを止めて(長さ 0 の動きで置き換えて)から出す
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            window.animator().alphaValue = 1
        }
        window.alphaValue = 1
        window.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    private func fadeOut() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.orderOut(nil)
            return
        }
        let hiding = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DesignTokens.Motion.ModeIndicator.fade / 1000
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == hiding else { return }
                self.window.orderOut(nil)
            }
        })
    }
}

final class ModeIndicatorView: NSView {
    private typealias Size = DesignTokens.Size.ModeIndicator
    private typealias Glass = DesignTokens.Size.Glass

    var label = "" { didSet { needsDisplay = true } }
    var theme = ResolvedTheme.resolveStatic { didSet { needsDisplay = true } }
    /// glass の面を自分で塗るか．ぼかしの背景の無いところ(画像への書き出し)で使う
    var fillsSurface = false { didSet { needsDisplay = true } }

    private var attributes: [NSAttributedString.Key: Any] {
        let font = theme.isRounded ? NSFont.systemFont(ofSize: Glass.modeIndicatorFontSize, weight: .semibold) : theme.labelFont(size: Size.fontSize)
        return [.font: font, .foregroundColor: theme.text]
    }

    /// glass は角丸の正方形(文字が長いときは横に伸ばす)，platinum と desk は文字に合わせた四角
    override var fittingSize: NSSize {
        let text = label.size(withAttributes: attributes)
        if theme.isRounded {
            let width = max(Glass.modeIndicatorSize, text.width + Size.paddingX * 2)
            return NSSize(width: width.rounded(.up), height: Glass.modeIndicatorSize)
        }
        let inset = DesignTokens.Size.Candidate.frameWidth + DesignTokens.Size.Candidate.bevelWidth
        let font = attributes[.font] as? NSFont
        let line = font.map { ($0.ascender - $0.descender).rounded(.up) } ?? text.height
        return NSSize(width: (text.width + Size.paddingX * 2 + inset * 2).rounded(.up), height: (line + Size.paddingY * 2 + inset * 2).rounded(.up))
    }

    override func draw(_ dirtyRect: NSRect) {
        if theme.isRounded {
            GlassDrawing.drawFrame(in: bounds, theme: theme, fillsSurface: fillsSurface)
        } else {
            BevelDrawing.drawPanel(in: bounds, theme: theme)
        }
        // 文字の行の箱をタグの真ん中に置く
        let width = label.size(withAttributes: attributes).width
        TextFitting.draw(label, attributes: attributes, x: (bounds.width - width) / 2, midY: bounds.midY)
    }
}
