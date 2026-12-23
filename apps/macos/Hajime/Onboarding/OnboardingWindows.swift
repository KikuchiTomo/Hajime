import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

/// 舞台の中の候補のウィンドウとモード表示．製品の部品で描き，本物と同じ見た目にする．入らないときは縮める
struct OnboardingWindows: NSViewRepresentable {
    let panel: OnboardingPanel?
    let mode: String?
    let theme: ResolvedTheme
    let fontSize: CGFloat?
    let cellSize: CGFloat?
    let paletteScale: CGFloat?
    let layout: OnboardingStageLayout

    func makeNSView(context: Context) -> OnboardingWindowsView { OnboardingWindowsView() }

    func updateNSView(_ view: OnboardingWindowsView, context: Context) { view.show(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OnboardingWindowsView, context: Context) -> CGSize? {
        CGSize(width: DesignTokens.Size.Onboarding.stageWidth, height: DesignTokens.Size.Onboarding.height)
    }
}

@MainActor
final class OnboardingWindowsView: NSView {
    private typealias Size = DesignTokens.Size.Onboarding
    private typealias Space = DesignTokens.Size.Space

    private let branch = BranchView()
    private let list = CandidateView()
    private let note = NoteView()
    private let prediction = PredictionView()
    private let reading = ReadingView()
    private let palette = PaletteView()
    private let mode = ModeIndicatorView()
    private let host = ScaledHost()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        branch.fillsSurface = true
        branch.showsHints = false
        list.fillsSurface = true
        prediction.fillsSurface = true
        reading.fillsSurface = true
        palette.fillsSurface = true
        mode.fillsSurface = true
        addSubview(host)
        addSubview(mode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 見本なので，押しても何も起こさない
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ content: OnboardingWindows) {
        let layout = content.layout
        let right = Size.stageWidth - Size.stagePadding
        let below = layout.area(below: Size.demoGap)
        let (view, natural) = configure(content)
        host.set(view, natural: natural)
        let size = host.fittingSize(in: below.size)
        let anchor = layout.anchorX - Size.cardPadding
        var origin = CGPoint(x: anchor, y: below.minY)
        switch content.panel {
        case .palette:
            origin = CGPoint(x: (Size.stageWidth - size.width) / 2, y: layout.hidesPaper ? below.midY - size.height / 2 : below.minY)
        case .prediction:
            // 予測は入力位置の右に，読みは行の上に添える(本物と同じ)
            origin = CGPoint(x: layout.caretX + Space.group, y: layout.paper.midY - size.height / 2)
        case .reading:
            origin.y = layout.paper.minY - Space.stack - size.height
        default: break
        }
        host.frame = NSRect(x: max(min(origin.x, right - size.width), Size.stagePadding).rounded(), y: origin.y.rounded(), width: size.width, height: size.height)
        mode.isHidden = content.mode == nil
        if let label = content.mode {
            mode.theme = content.theme
            mode.label = label
            let size = mode.fittingSize
            mode.frame = NSRect(x: min(layout.caretX + Space.group, right - size.width).rounded(), y: (layout.paper.maxY + Size.demoGap).rounded(),
                                width: size.width, height: size.height)
        }
    }

    /// 出す部品と，縮める前の大きさ
    private func configure(_ content: OnboardingWindows) -> (NSView?, NSSize) {
        let fontSize = content.fontSize ?? DesignTokens.Size.Candidate.fontSize
        switch content.panel {
        case .tree(let panel)?:
            branch.theme = content.theme
            branch.fontSize = fontSize
            branch.panel = panel
            return (branch, branch.fittingSize(for: panel))
        case .list(let panel)?:
            list.theme = content.theme
            list.fontSize = fontSize
            list.maximumWidth = panel.columnLength == nil ? DesignTokens.Size.Candidate.maxWidth : DesignTokens.Size.Candidate.gridMaxWidth
            list.panel = panel
            return (list, list.fittingSize(for: panel))
        case .note(let value)?:
            note.theme = content.theme
            note.note = value
            return (note, note.fittingSize)
        case .prediction(let value)?:
            prediction.theme = content.theme
            prediction.fontSize = fontSize
            prediction.prediction = value
            return (prediction, prediction.fittingSize)
        case .reading(let text)?:
            reading.theme = content.theme
            reading.reading = text
            return (reading, reading.fittingSize)
        case .palette(let panel)?:
            palette.theme = content.theme
            palette.cellSize = content.cellSize ?? CGFloat(DefaultSettings.paletteCellSize)
            palette.scale = content.paletteScale ?? CGFloat(DefaultSettings.paletteScale)
            palette.panel = panel
            return (palette, palette.fittingSize(for: panel))
        case .drawing?, nil:
            return (nil, .zero)
        }
    }
}

/// 中の部品を描いた大きさ(natural)のまま持ち，枠が狭ければ座標の比(bounds)で縮めて描く
@MainActor
final class ScaledHost: NSView {
    private var content: NSView?
    private var natural = NSSize.zero

    override var isFlipped: Bool { true }

    func set(_ view: NSView?, natural: NSSize) {
        if content !== view {
            content?.removeFromSuperview()
            if let view { addSubview(view) }
            content = view
        }
        self.natural = natural
        view?.frame = NSRect(origin: .zero, size: natural)
        isHidden = view == nil
        needsLayout = true
    }

    func fittingSize(in available: NSSize) -> NSSize {
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let scale = min(1, available.width / natural.width, available.height / natural.height)
        return NSSize(width: (natural.width * scale).rounded(), height: (natural.height * scale).rounded())
    }

    /// 見本なので，押しても何も起こさない
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 見えているものをそのまま画像にし，中の部品を外す．本物の部品のままだと，Tab で見えない所へ移ってしまう
    func freeze() {
        let pixels = convertToBacking(NSRect(origin: .zero, size: natural)).size
        guard window != nil, let content, let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(pixels.width.rounded()), pixelsHigh: Int(pixels.height.rounded()), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        image.size = natural
        content.cacheDisplay(in: content.bounds, to: image)
        let picture = NSImage(size: natural)
        picture.addRepresentation(image)
        let view = NSImageView(image: picture)
        view.imageScaling = .scaleNone
        set(view, natural: natural)
    }

    override func layout() {
        super.layout()
        bounds = NSRect(origin: .zero, size: natural)
        Self.refuseFocus(in: self)
    }

    /// 見本の中の部品は，キーボードの選択を受けない(Tab で，ウィザードのボタンの前に見本の中へ移らないように)
    private static func refuseFocus(in view: NSView) {
        for child in view.subviews {
            (child as? NSControl)?.refusesFirstResponder = true
            refuseFocus(in: child)
        }
    }
}

extension ResolvedTheme {
    /// 選択の色と角の丸みだけを変えたもの(カスタムテーマの見本)
    func customized(selection tint: NSColor?, cornerRadius radius: CGFloat?) -> ResolvedTheme {
        var theme = self
        if let tint {
            theme.selection = tint
            theme.selectionText = DesignTokens.OnboardingParts.Part.keycap.color
            theme.selectionDetail = theme.selectionText
            theme.focusTint = tint.withAlphaComponent(DesignTokens.Opacity.Rounded.focusTint)
        }
        if let radius { theme.cornerRadius = radius }
        return theme
    }
}
