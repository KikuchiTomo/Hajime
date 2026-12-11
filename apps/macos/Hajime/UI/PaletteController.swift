import AppKit
import CoreText
import HajimeApplication
import HajimeDomain
import HajimePersistence

/// 絵文字と記号のパレットのウィンドウを出し入れする(R-26)．ウィンドウはアプリ全体で 1 つだけ使い回す．
///
/// ウィンドウは候補のウィンドウと同じくキーボードの入力を受けず，入力先のアプリを前面のまま残す．キーは入力メソッドが受けて InputSession に渡す．
/// ウィンドウは開いたときの入力位置の近くに置き，開いているあいだは動かさない(マス目の位置を覚えて選べるように)
@MainActor
final class PaletteController {
    private let window: NSPanel
    private let view = PaletteView()
    private let backdrop = GlassBackdrop()
    private var lastAnnounced: String?

    /// ウィンドウをマウスで操作したときに知らせる先
    var onTarget: ((PaletteTarget) -> Void)? {
        didSet { view.onTarget = onTarget }
    }

    init() {
        window = FloatingPanel.make(contentView: view)
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
    }

    var isVisible: Bool { window.isVisible }

    func show(_ panel: PalettePanel, caret: NSRect, theme: ThemeChoice, cellSize: Double, scale: Double) {
        let resolved = ResolvedTheme.resolve(theme)
        view.theme = resolved
        view.cellSize = CGFloat(cellSize)
        view.scale = CGFloat(scale)
        view.panel = panel
        backdrop.cornerRadius = resolved.cornerRadius * CGFloat(scale)
        let wasVisible = window.isVisible
        _ = FloatingPanel.attach(view, to: window, backdrop: resolved.isRounded ? backdrop : nil)
        let size = view.fittingSize(for: panel)
        if wasVisible {
            // 出ているあいだは上の辺と左の辺を保つ(大きさは設定を変えたときと種類を替えたときに変わり，下の辺が動く)
            let current = window.frame
            if current.size != size {
                window.setFrame(NSRect(x: current.minX, y: current.maxY - size.height, width: size.width, height: size.height), display: true)
                window.invalidateShadow()
            }
        } else {
            let placed = FloatingPanel.place(size, caret: caret, keeping: nil, holding: nil).frame
            let frame = NSRect(x: placed.x, y: placed.y, width: placed.width, height: placed.height)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                window.alphaValue = 1
                window.setFrame(frame, display: true)
                window.invalidateShadow()
                window.orderFrontRegardless()
            } else {
                // 少し下から浮かび上がりながら濃くなる．動かすのはウィンドウの位置と濃さだけで，中身は描き直さない
                window.alphaValue = 0
                window.setFrame(frame.offsetBy(dx: 0, dy: -DesignTokens.Size.Palette.openRise), display: true)
                window.invalidateShadow()
                window.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = DesignTokens.Motion.Palette.open / 1000
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().alphaValue = 1
                    window.animator().setFrameOrigin(frame.origin)
                }
            }
        }
        announce(panel)
    }

    func hide() {
        lastAnnounced = nil
        view.panel = nil
        window.orderOut(nil)
        // 開く動きの途中で閉じたときも，次に開くときは濃さを初めからにする
        window.alphaValue = 1
    }

    /// VoiceOver が動いているときだけ，選んでいる文字の名前と探した結果の数を読み上げる．
    /// 説明の欄に Unicode の名前を出していれば，欄では省いた部分も含めて全体を読む
    private func announce(_ panel: PalettePanel) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let selected = panel.selection.flatMap { position in
            panel.rows.first { $0.index == position.row }.flatMap { $0.cells.indices.contains(position.column) ? $0.cells[position.column].name : nil }
        }
        let unicodeName = panel.preview.map(\.unicodeName).flatMap { $0.isEmpty ? nil : $0 }
        let text = [selected, unicodeName, panel.message].compactMap { $0 }.joined(separator: "、")
        guard !text.isEmpty, text != lastAnnounced else { return }
        lastAnnounced = text
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// OS の絵文字の書体がその絵文字を 1 つの字として描けるか(R-26)．確かめ方は hajime-playground と同じ(EmojiGlyphProbe)
enum EmojiRendering {
    static func canRender(_ text: String) -> Bool {
        EmojiGlyphProbe.canRender(text, size: DesignTokens.Size.Palette.probeFontSize)
    }
}
