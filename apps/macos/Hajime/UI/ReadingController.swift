import AppKit
import HajimeApplication
import HajimeDomain

/// 入力中の読み(R-31)を，組み立て中の文字の行のすぐ上に出す小さなウィンドウ．
/// ライブ変換で変換して見せている文字の読みを，ひらがなで確かめられるようにする．
/// 候補のウィンドウを出す・消すときには触らず，ClientAction.showReading だけで出し入れする(確定したら InputSession が nil を送る)．
/// 押しても受けず，フォーカスも取らない(FloatingPanel)．打つたびに変わるので，VoiceOver には読み上げさせない
@MainActor
final class ReadingController {
    private let view = ReadingView()
    private let backdrop = GlassBackdrop()
    private let window: NSPanel
    private(set) var isVisible = false
    /// 出す・消すの世代．消している途中に出し直したら，前の消す動きの終わりでウィンドウを隠さない
    private var generation = 0

    init() {
        window = FloatingPanel.make(contentView: view)
    }

    /// 出しているウィンドウの長方形(画面の座標)．出していなければ nil
    var frame: NSRect? { isVisible ? window.frame : nil }

    /// line は組み立て中の文字の行の長方形(左端は組み立て中の文字の頭)，occupied は出しているほかのウィンドウの長方形(画面の座標)．
    /// 行の上の，ほかのウィンドウに重ならない所に置く(上がふさがっていれば下など．規則は core の ReadingPlacement)．置く所が無ければ出さない．
    /// 出し始めだけ濃さを動かし，読みが変わるだけ(打つたび)なら動かさない
    func show(_ reading: String, line: NSRect, occupied: [NSRect], theme: ThemeChoice) {
        view.theme = ResolvedTheme.resolve(theme)
        view.reading = reading
        let size = view.fittingSize
        guard let origin = Self.origin(for: size, line: line, occupied: occupied) else {
            hide(animated: false)
            return
        }
        backdrop.cornerRadius = view.cornerRadius(forHeight: size.height)
        _ = FloatingPanel.attach(view, to: window, backdrop: view.theme.isRounded ? backdrop : nil)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        if view.theme.isRounded { window.invalidateShadow() }
        let appearing = !isVisible
        isVisible = true
        generation &+= 1
        guard appearing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if appearing { window.alphaValue = 1 }
            window.orderFrontRegardless()
            return
        }
        // 消している途中なら，その濃さから濃くする
        if !window.isVisible { window.alphaValue = 0 }
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DesignTokens.Motion.Reading.fade / 1000
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }, completionHandler: nil)
    }

    func hide() {
        hide(animated: true)
    }

    private func hide(animated: Bool) {
        guard isVisible || window.isVisible else { return }
        isVisible = false
        generation &+= 1
        guard animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.orderOut(nil)
            window.alphaValue = 1
            return
        }
        let hiding = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DesignTokens.Motion.Reading.fade / 1000
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // 消している途中に出し直していたら隠さない
                guard let self, self.generation == hiding else { return }
                self.window.orderOut(nil)
                self.window.alphaValue = 1
            }
        })
    }

    /// 読みのウィンドウの左下の座標(規則は core の ReadingPlacement)．アプリが位置を教えなければマウスの位置．置く所が無ければ nil
    static func origin(for size: NSSize, line: NSRect, occupied: [NSRect]) -> NSPoint? {
        let anchor = line == .zero ? NSRect(origin: NSEvent.mouseLocation, size: .zero) : line
        let visible = FloatingPanel.visibleFrame(for: line)
        let rect = { (frame: NSRect) in Rect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height) }
        guard let origin = ReadingPlacement.origin(
            line: rect(anchor),
            size: Rect(x: 0, y: 0, width: size.width, height: size.height),
            screen: rect(visible),
            gap: DesignTokens.Size.Reading.gap,
            occupied: occupied.map(rect)
        ) else { return nil }
        return NSPoint(x: origin.x.rounded(), y: origin.y.rounded())
    }
}

/// 読みのウィンドウの中身．案内と同じ小さな字で 1 行に描く．幅の上限(size.reading.max-width)を超える読みは，
/// 頭を「…」で省いて，打ったばかりの終わりの側を見せる
final class ReadingView: NSView {
    private typealias Glass = DesignTokens.Size.Glass
    private typealias Size = DesignTokens.Size.Candidate
    private typealias Spacing = DesignTokens.Size.Reading

    var reading = "" { didSet { needsDisplay = true } }
    var theme = ResolvedTheme.resolveStatic { didSet { needsDisplay = true } }
    /// glass の面を自分で塗るか．ぼかしの背景(GlassBackdrop)の無いところ(画像への書き出し)で使う
    var fillsSurface = false { didSet { needsDisplay = true } }

    private var font: NSFont { theme.labelFont(size: Glass.labelFontSize) }
    private var attributes: [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: theme.text] }
    /// 枠線(角丸)，外枠とベベル(platinum と desk)の太さ．余白はこの内側から測る
    private var inset: CGFloat { theme.isRounded ? Size.frameWidth : Size.frameWidth + Size.bevelWidth }
    private var margin: CGFloat { Spacing.paddingX + inset }
    /// 幅の上限に収めた読み
    private var shown: String {
        TextFitting.truncatedHead(reading, attributes: attributes, width: Spacing.maxWidth - margin * 2)
    }

    override var fittingSize: NSSize {
        let line = (font.ascender - font.descender).rounded(.up)
        return NSSize(width: (shown.size(withAttributes: attributes).width.rounded(.up) + margin * 2).rounded(.up),
                      height: (line + (Spacing.paddingY + inset) * 2).rounded(.up))
    }

    /// 低いウィンドウなので，角の丸みは高さの半分までにする(角を残して伸ばす背景の形が，ウィンドウの高さに収まるように)
    func cornerRadius(forHeight height: CGFloat) -> CGFloat {
        min(theme.cornerRadius, ((height - 1) / 2).rounded(.down))
    }

    override func draw(_ dirtyRect: NSRect) {
        if theme.isRounded {
            var shape = theme
            shape.cornerRadius = cornerRadius(forHeight: bounds.height)
            GlassDrawing.drawFrame(in: bounds, theme: shape, fillsSurface: fillsSurface)
        } else {
            BevelDrawing.drawPanel(in: bounds, theme: theme)
        }
        TextFitting.draw(shown, attributes: attributes, x: margin, midY: bounds.midY)
    }
}
