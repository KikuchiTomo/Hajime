import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

/// 初期設定の左の実演．入力欄の模型と，その下に候補ウィンドウと同じ部品(分岐図・一覧・案内・モード表示)を置き，台本のフレームを時間で切り替える
struct OnboardingStage: NSViewRepresentable {
    let page: OnboardingPage
    let settings: HajimeDomain.Settings
    var spotlight: OnboardingSpotlight?
    var appMode = AppProfile.imeOff
    /// 入力モードの表示のページで，macOS の表示を止めたあとの見え方を見せるか
    var hidesSystemIndicator = false

    func makeNSView(context: Context) -> DemoStageView {
        DemoStageView()
    }

    func updateNSView(_ view: DemoStageView, context: Context) {
        // 台本は時刻を含むことがある(日付の実演)ので，ページ・見せている機能・設定が変わったときだけ作り直す
        let key = "\(page.rawValue)-\(spotlight?.rawValue ?? -1)-\(appMode.rawValue)-\(hidesSystemIndicator)"
        guard view.needsReplay(key: key, settings: settings) else { return }
        view.play(DemoScripts.frames(for: page, settings: settings, spotlight: spotlight, appMode: appMode, hidesSystemIndicator: hidesSystemIndicator),
                  settings: settings, key: key)
    }
}

@MainActor
final class DemoStageView: NSView {
    /// 見本の画像を書き出すとき(デバッグビルド)は，動かさずに最後のフレームを写す
    static var showsLastFrameOnly = false

    private typealias Size = DesignTokens.Size.Onboarding

    private let branch = BranchView()
    private let list = CandidateView()
    private let note = NoteView()
    private let mode = ModeIndicatorView()
    private let panelHost = ScaledHost()

    private var frames: [DemoFrame] = []
    private var index = 0
    private var timer: Timer?
    private var settings = HajimeDomain.Settings()
    private var current: DemoFrame?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        branch.fillsSurface = true
        list.fillsSurface = true
        mode.fillsSurface = true
        branch.showsHints = false
        addSubview(panelHost)
        addSubview(mode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var key = ""

    /// ページ・見せている機能(key)か設定が変わり，台本を始め直すか
    func needsReplay(key: String, settings: HajimeDomain.Settings) -> Bool {
        key != self.key || settings != self.settings
    }

    /// 台本を始める
    func play(_ frames: [DemoFrame], settings: HajimeDomain.Settings, key: String) {
        self.key = key
        self.frames = frames
        self.settings = settings
        timer?.invalidate()
        // 「視差効果を減らす」が有効なら動かさず，最後のフレームだけを見せる
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Self.showsLastFrameOnly {
            index = max(frames.count - 1, 0)
            show(frames.last)
            return
        }
        index = 0
        step()
    }

    private func step() {
        guard !frames.isEmpty else { return }
        let frame = frames[index]
        show(frame)
        timer = Timer.scheduledTimer(withTimeInterval: frame.duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.index = (self.index + 1) % self.frames.count
                self.step()
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { timer?.invalidate() }
    }

    private func show(_ frame: DemoFrame?) {
        current = frame
        let theme = ResolvedTheme.resolve(ThemeChoice(settings), appearance: effectiveAppearance)
        let fontSize = CGFloat(settings.candidateFontSize)
        var content: NSView?
        var natural = NSSize.zero
        switch frame?.panel {
        case .lattice(let panel)?:
            branch.theme = theme
            branch.fontSize = fontSize
            branch.keys = settings.keymap
            branch.panel = panel
            natural = branch.fittingSize(for: panel)
            content = branch
        case .list(let panel)?:
            list.theme = theme
            list.fontSize = fontSize
            list.keys = settings.keymap
            list.panel = panel
            natural = list.fittingSize(for: panel)
            content = list
        case .note(let value)?:
            note.theme = theme
            note.note = value
            natural = note.fittingSize
            content = note
        case nil:
            content = nil
        }
        panelHost.set(content, natural: natural)
        mode.isHidden = frame?.mode == nil
        if let label = frame?.mode {
            mode.theme = theme
            mode.label = label
        }
        needsLayout = true
        needsDisplay = true
    }

    // MARK: - 配置

    private var fieldRect: NSRect {
        // タイトルバーの下から，舞台の上 1/4 ほどに置く(下に候補のウィンドウを広げる場所を空ける)
        NSRect(x: Size.stagePadding, y: Size.fieldTop, width: bounds.width - Size.stagePadding * 2, height: Size.fieldHeight)
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: Size.fieldFontSize), .foregroundColor: NSColor.labelColor]
    }

    /// 確定した文字の後ろ(組み立て中の文字の始まり)と，文字の終わりの x
    private var textPositions: (markedStart: CGFloat, end: CGFloat) {
        let start = fieldRect.minX + Size.cardPadding
        let committed = (current?.committed ?? "").size(withAttributes: textAttributes).width
        let marked = (current?.marked.text ?? "").size(withAttributes: textAttributes).width
        return (start + committed, start + committed + marked)
    }

    /// 入力位置(縦線)の x．組み立て中の文字は，文節ごとに segmentGap だけ空けて描く(draw と同じ)
    private var caretX: CGFloat {
        let attributes = textAttributes
        var x = fieldRect.minX + Size.cardPadding + (current?.committed ?? "").size(withAttributes: attributes).width
        for segment in current?.marked.segments ?? [] {
            x += segment.text.size(withAttributes: attributes).width + Self.segmentGap
        }
        return x.rounded()
    }

    /// 組み立て中の文字の文節のあいだ
    private static let segmentGap: CGFloat = 2

    override func layout() {
        super.layout()
        let field = fieldRect
        let positions = textPositions
        let top = field.maxY + Size.demoGap
        let available = NSSize(width: bounds.width - Size.stagePadding * 2, height: bounds.height - top - Size.stagePadding)
        let size = panelHost.fittingSize(in: available)
        let x = min(max(positions.markedStart - Size.cardPadding, Size.stagePadding), bounds.width - Size.stagePadding - size.width)
        panelHost.frame = NSRect(x: x.rounded(), y: top, width: size.width, height: size.height)
        let modeSize = mode.fittingSize
        if current?.modeAbove == true {
            // 本物と同じく入力位置の行の上に出すフレーム(macOS の表示と並べて見せる)では，入力欄の上に，入力位置と中心をそろえて置く
            mode.frame = NSRect(x: (caretX - modeSize.width / 2).rounded(), y: field.minY - Size.demoGap - modeSize.height,
                                width: modeSize.width, height: modeSize.height)
        } else {
            mode.frame = NSRect(x: min(positions.end + DesignTokens.Size.Space.group, bounds.width - Size.stagePadding - modeSize.width).rounded(),
                                y: top, width: modeSize.width, height: modeSize.height)
        }
    }

    // MARK: - 入力欄の模型

    override func draw(_ dirtyRect: NSRect) {
        let field = fieldRect
        let path = NSBezierPath(roundedRect: field, xRadius: Size.fieldRadius, yRadius: Size.fieldRadius)
        NSColor.textBackgroundColor.withAlphaComponent(DesignTokens.Opacity.Onboarding.field).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        let attributes = textAttributes
        let font = NSFont.systemFont(ofSize: Size.fieldFontSize)
        // 座標は上から下へ(isFlipped)．文字の行の高さを入力欄の真ん中にそろえる
        let lineHeight = font.ascender - font.descender
        let lineTop = (field.midY - lineHeight / 2).rounded()
        let baselineY = lineTop + font.ascender
        var x = field.minX + Size.cardPadding
        let theme = ResolvedTheme.resolve(ThemeChoice(settings), appearance: effectiveAppearance)
        func drawText(_ text: String) -> CGFloat {
            let width = text.size(withAttributes: attributes).width
            text.draw(at: NSPoint(x: x, y: baselineY - font.ascender), withAttributes: attributes)
            return width
        }
        x += drawText(current?.committed ?? "")
        let underlineY = baselineY + font.descender.magnitude / 2 + 2
        for segment in current?.marked.segments ?? [] {
            let from = x
            x += drawText(segment.text)
            switch segment.style {
            case .reading, .converted:
                NSColor.secondaryLabelColor.setFill()
                NSRect(x: from, y: underlineY, width: x - from, height: 1).fill()
            case .focused:
                NSColor.labelColor.setFill()
                NSRect(x: from, y: underlineY - 0.5, width: x - from, height: 2).fill()
            case .correction:
                GlassDrawing.drawUnderline(from: from, to: x, y: underlineY, color: theme.correction, dotted: true, theme: theme)
            }
            x += Self.segmentGap
        }
        // 入力位置
        NSColor.controlAccentColor.setFill()
        NSRect(x: x.rounded(), y: lineTop, width: 2, height: lineHeight).fill()
        if let application = current?.application {
            drawApplicationTab(application, above: field)
        }
        if let label = current?.systemMode {
            drawSystemIndicator(label, caretX: x.rounded(), below: field)
        }
        if let key = current?.key {
            drawKey(key, above: field)
        }
    }

    /// 押したキーを，入力欄の右上にキーキャップで出す．アプリの名前のタグと同じ高さにそろえ，入力欄と同じ背景と枠線にする
    private func drawKey(_ name: String, above field: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Size.applicationTabFontSize, weight: .semibold),
                                                         .foregroundColor: NSColor.labelColor]
        let text = name.size(withAttributes: attributes)
        let height = text.height + DesignTokens.Size.Part.tagPaddingY * 2
        let width = text.width + DesignTokens.Size.Part.fieldPaddingX * 2
        let cap = NSRect(x: field.maxX - width, y: field.minY - DesignTokens.Size.Space.stack - height, width: width, height: height)
        let radius = DesignTokens.Size.Part.tagRadius
        let path = NSBezierPath(roundedRect: cap.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor.textBackgroundColor.withAlphaComponent(DesignTokens.Opacity.Onboarding.field).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = DesignTokens.Size.Part.stroke
        path.stroke()
        name.draw(at: NSPoint(x: cap.minX + DesignTokens.Size.Part.fieldPaddingX, y: cap.minY + DesignTokens.Size.Part.tagPaddingY), withAttributes: attributes)
    }

    /// macOS が入力位置の下に出す入力ソースの表示の模型．アクセントカラーの面に白い字で，入力位置の真下に出す
    private func drawSystemIndicator(_ label: String, caretX: CGFloat, below field: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Size.applicationTabFontSize, weight: .semibold),
                                                         .foregroundColor: NSColor.white]
        let text = label.size(withAttributes: attributes)
        let height = text.height + DesignTokens.Size.Part.tagPaddingY * 2
        let width = max(text.width + DesignTokens.Size.Part.fieldPaddingX * 2, height)
        let bubble = NSRect(x: (caretX - width / 2).rounded(), y: field.maxY + Size.demoGap, width: width, height: height)
        let path = NSBezierPath(roundedRect: bubble, xRadius: DesignTokens.Size.Part.tagRadius, yRadius: DesignTokens.Size.Part.tagRadius)
        NSColor.controlAccentColor.setFill()
        path.fill()
        label.draw(at: NSPoint(x: (bubble.midX - text.width / 2).rounded(), y: bubble.minY + DesignTokens.Size.Part.tagPaddingY), withAttributes: attributes)
    }

    /// 入力欄の上に，入力先のアプリの名前をウィンドウの見出しのように出す
    private func drawApplicationTab(_ name: String, above field: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Size.applicationTabFontSize, weight: .semibold),
                                                         .foregroundColor: NSColor.secondaryLabelColor]
        let text = name.size(withAttributes: attributes)
        // タグの形(1 行の欄の左右の余白，タグの上下の余白)にし，入力欄の上に stack だけ離して置く
        let height = text.height + DesignTokens.Size.Part.tagPaddingY * 2
        let tab = NSRect(x: field.minX, y: field.minY - DesignTokens.Size.Space.stack - height,
                         width: text.width + DesignTokens.Size.Part.fieldPaddingX * 2, height: height)
        let path = NSBezierPath(roundedRect: tab, xRadius: tab.height / 2, yRadius: tab.height / 2)
        NSColor.controlAccentColor.withAlphaComponent(DesignTokens.Opacity.Onboarding.cardSelected).setFill()
        path.fill()
        name.draw(at: NSPoint(x: tab.minX + DesignTokens.Size.Part.fieldPaddingX, y: tab.minY + DesignTokens.Size.Part.tagPaddingY), withAttributes: attributes)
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

    override func layout() {
        super.layout()
        bounds = NSRect(origin: .zero, size: natural)
    }
}
