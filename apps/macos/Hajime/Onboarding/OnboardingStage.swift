import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding
private typealias Motion = DesignTokens.Motion.Onboarding
private typealias Parts = DesignTokens.OnboardingParts.Part

extension RGB {
    var swiftUI: Color { Color(nsColor: color) }
}

/// 舞台の中の置き場所(舞台の左上から)．入力欄の文字は，測った位置に 1 つずつ置く(候補のウィンドウを文節の頭にそろえるため)
struct OnboardingStageLayout {
    let frame: OnboardingFrame
    /// ウィンドウと絵を収める範囲の下の端
    var floor = Size.height - Size.stagePadding

    static let font = NSFont.systemFont(ofSize: Size.fieldFontSize)

    static func width(_ text: some StringProtocol) -> CGFloat {
        String(text).size(withAttributes: [.font: font]).width
    }

    /// 入力欄
    var paper: CGRect {
        CGRect(x: Size.stagePadding, y: Size.fieldTop, width: Size.stageWidth - Size.stagePadding * 2, height: Size.fieldHeight)
    }

    /// 絵だけを見せる場面か(入力欄を出さない)
    var hidesPaper: Bool {
        let isEmpty = frame.marked.isEmpty && frame.committed.isEmpty
        return switch frame.panelKind {
        case "settings", "rule", "game", "calcapp", "toast", "table", "file", "chips", "sync": true
        case "form", "palette", "privacy": frame.committed.isEmpty
        case "hand", "kb", "thumb", "ai", "swkeys": isEmpty
        default: false
        }
    }

    var textStart: CGFloat { paper.minX + Size.cardPadding }
    var committedEnd: CGFloat { textStart + Self.width(frame.committed) }

    /// 文節ごとの左端と幅
    var segmentSpans: [(x: CGFloat, width: CGFloat)] {
        var x = committedEnd
        return frame.segments.map { segment in
            let width = Self.width(segment.text)
            defer { x += width + Space.fine }
            return (x, width)
        }
    }

    var textEnd: CGFloat { segmentSpans.last.map { $0.x + $0.width } ?? committedEnd }

    /// 入力位置の x
    var caretX: CGFloat {
        guard frame.cursor > 0, let text = frame.segments.last?.text else { return textEnd }
        return textEnd - Self.width(text.suffix(frame.cursor))
    }

    /// ウィンドウを出す位置の x(選んでいる文節の頭)
    var anchorX: CGFloat {
        var wanted = frame.segments.firstIndex { $0.style == .focused || $0.style == .uncertain } ?? 0
        if case .object(let panel)? = frame.panel, case .number(let index)? = panel["at"] { wanted = Int(index) }
        let spans = segmentSpans
        return spans.indices.contains(wanted) ? spans[wanted].x : committedEnd
    }

    /// ウィンドウと絵を置く範囲．extra は入力欄との間
    func area(below extra: CGFloat) -> CGRect {
        let top = hidesPaper ? Size.fieldTop : paper.maxY + extra
        return CGRect(x: Size.stagePadding, y: top, width: Size.stageWidth - Size.stagePadding * 2, height: floor - top)
    }
}

/// 左の舞台: アクセントカラーと補正の色をにじませた背景に，入力欄の見本と，製品の部品で描いた候補のウィンドウを置く．
/// 説明の文は出さず，動きで見せる．読み上げには，何のページかと，今の場面を伝える
struct OnboardingStageView: View {
    @ObservedObject var model: OnboardingModel
    /// 光の面の上に重ねるときの，下の端．nil なら，背景も描く今までの画面
    var floor: CGFloat?
    /// 候補のウィンドウと知らせだけを出す(文は大きい字で別に見せる)
    var showsPanelOnly = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if floor == nil { background }
            if let frame = model.playback.frame { scene(frame) }
        }
        .frame(width: Size.stageWidth, height: Size.height, alignment: .topLeading)
        .modifier(ClipsStage(isOn: floor == nil))
        .allowsHitTesting(false)
        // 見本の中の部品は読まず，何のページかと，今の場面を文として読めるようにする
        .accessibilityRepresentation {
            VStack {
                Text(model.guide.macText(model.page.body)).accessibilityHint(model.guide.macNotes(model.page).joined(separator: " "))
                Text(model.playback.frame.map(description) ?? "").accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    private var background: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            RadialGradient(colors: [Color.accentColor.opacity(Shade.stageGlow), .clear], center: .topLeading,
                           startRadius: 0, endRadius: Size.height * 0.8)
            RadialGradient(colors: [Color(nsColor: .systemPink).opacity(Shade.stageGlowSecondary), .clear], center: .bottomTrailing,
                           startRadius: 0, endRadius: Size.height * 0.7)
        }
    }

    // MARK: - 場面

    private func scene(_ frame: OnboardingFrame) -> some View {
        let layout = OnboardingStageLayout(frame: frame, floor: floor ?? Size.height - Size.stagePadding)
        let panel = model.panel(for: frame)
        return ZStack(alignment: .topLeading) {
            if !layout.hidesPaper, !showsPanelOnly {
                if let app = frame.app { applicationTag(app, above: layout.paper) }
                OnboardingPaper(layout: layout, textChange: model.playback.textChange, commitChange: model.playback.commitChange,
                                correction: Color(nsColor: ResolvedTheme.resolve(model.theme).correction), reducesMotion: model.reducesMotion, isOnLight: floor != nil)
            }
            if !frame.keys.isEmpty, !showsPanelOnly { keys(frame, above: layout.paper) }
            self.panel(panel, frame: frame, layout: layout)
                .modifier(Rise(lift: isDrawing(panel) ? Size.enterLift : Space.group, duration: isDrawing(panel) ? Motion.screenOpen : Motion.panelOpen,
                               reducesMotion: model.reducesMotion))
                .id([model.playCount, model.playback.panelChange])
        }
        .frame(width: Size.stageWidth, height: Size.height, alignment: .topLeading)
    }

    /// 読み上げる場面の中身．見出し，入力欄の文字，押したキー
    private func description(of frame: OnboardingFrame) -> String {
        [model.guide.macText(frame.caption), frame.committed + frame.segments.map(\.text).joined() + frame.after, frame.keys.map(keyLabel).joined(separator: " ")]
            .filter { !$0.isEmpty }.joined(separator: "、")
    }

    private func isDrawing(_ panel: OnboardingPanel?) -> Bool {
        if case .drawing? = panel { true } else { false }
    }

    @ViewBuilder private func panel(_ panel: OnboardingPanel?, frame: OnboardingFrame, layout: OnboardingStageLayout) -> some View {
        // 入力モードの表示を選ぶページのほかでは，切り替わったことが分かるように，設定によらず出す(オフなら macOS の表示が出る)
        let showsMode = model.page.set?.contains("showsModeIndicator") != true || model.shown("showsModeIndicator") == .bool(true)
        let mode = showsMode && !layout.hidesPaper ? model.playback.modeLabel : nil
        ZStack(alignment: .topLeading) {
            if case .drawing(let drawing)? = panel {
                // 切り替えキーの絵は，入力欄の下に出るモード表示の分だけ下げる
                let area = layout.area(below: drawing.kind == .switchKeys ? Size.rowHeight : Size.cardGap * 2)
                OnboardingDrawingView(drawing: drawing, frame: frame, model: model, isAlone: layout.hidesPaper)
                    .frame(width: area.width, height: area.height)
                    .offset(x: area.minX, y: area.minY)
            }
            OnboardingWindows(panel: panel, mode: mode, theme: theme(for: frame), fontSize: model.number("candidateFontSize"),
                              cellSize: model.number("paletteCellSize"), paletteScale: model.number("paletteScale"), layout: layout)
        }
    }

    /// 候補のウィンドウの色．カスタムテーマのページは，選択の色と角の丸みを変えて見せる
    private func theme(for frame: OnboardingFrame) -> ResolvedTheme {
        let theme = ResolvedTheme.resolve(model.theme)
        guard case .object(let panel)? = frame.panel else { return theme }
        var tint: NSColor?
        var radius: CGFloat?
        if case .string(let text)? = panel["tint"] { tint = HexColor(text)?.color }
        if case .number(let value)? = panel["radius"] { radius = CGFloat(value) }
        return theme.customized(selection: tint, cornerRadius: radius)
    }

    // MARK: - 入力欄の上

    private func keyLabel(_ key: String) -> String { model.guide.macKeyLabel(key, single: model.usesSingleKey) }

    /// 1 行の欄の左右の余白とタグの上下の余白を付け，入力欄の上に stack だけ離して置く
    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Font(NSFont.systemFont(ofSize: Size.applicationTabFontSize, weight: .semibold)))
            .foregroundStyle(color)
            .fixedSize()
            .padding(.horizontal, Part.fieldPaddingX)
            .padding(.vertical, Part.tagPaddingY)
    }

    /// 押したキーを，入力欄の右上にキーキャップで出す．押している瞬間は，アクセントカラーの枠線にする
    private func keys(_ frame: OnboardingFrame, above paper: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous)
        return HStack(spacing: Space.inline) {
            ForEach(Array(frame.keys.enumerated()), id: \.offset) { _, key in
                if floor != nil {
                    // 光の面の上では，押したキーを薄い白で添える．押している瞬間だけ濃くする
                    tag(keyLabel(key), color: frame.isDown ? StageInkColor.ink : StageInkColor.white)
                        .background(Capsule().fill(StageInkColor.white.opacity(frame.isDown ? 1 : 0.2)))
                } else {
                    tag(keyLabel(key), color: Color(nsColor: .labelColor))
                        .background(shape.fill(Color(nsColor: .textBackgroundColor).opacity(Shade.field)))
                        .overlay(shape.strokeBorder(frame.isDown ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: Part.stroke))
                }
            }
        }
        .frame(width: paper.width, height: paper.minY - Space.stack, alignment: .bottomTrailing)
        .offset(x: paper.minX)
    }

    /// 入力先のアプリの名前を，ウィンドウの見出しのように出す
    private func applicationTag(_ name: String, above paper: CGRect) -> some View {
        tag(name, color: floor == nil ? Color(nsColor: .secondaryLabelColor) : StageInkColor.white)
            .background(Capsule().fill(floor == nil ? Color.accentColor.opacity(Shade.cardSelected) : StageInkColor.white.opacity(0.2)))
            .frame(width: paper.width, height: paper.minY - Space.stack, alignment: .bottomLeading)
            .offset(x: paper.minX)
    }
}

/// 今までの画面では，舞台の外にはみ出さないようにする
private struct ClipsStage: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View { if isOn { content.clipped() } else { content } }
}

/// 出たときに，下から浮かび上がらせる
struct Rise: ViewModifier {
    let lift: CGFloat
    /// ミリ秒
    let duration: Double
    let reducesMotion: Bool
    @State private var isShown = false

    func body(content: Content) -> some View {
        let shown = isShown || reducesMotion
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : lift)
            .onAppear { withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: duration / 1000)) { isShown = true } }
    }
}

/// 出てから薄くなって消える
private struct FadeOut: ViewModifier {
    /// ミリ秒
    let duration: Double
    @State private var isGone = false

    func body(content: Content) -> some View {
        content
            .opacity(isGone ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: duration / 1000)) { isGone = true } }
    }
}

/// 入力欄の見本
private struct OnboardingPaper: View {
    let layout: OnboardingStageLayout
    let textChange: Int
    let commitChange: Int
    let correction: Color
    let reducesMotion: Bool
    /// 光の面の上か(枠を付けず，白い字で見せる)
    var isOnLight = false

    private var ink: Color { isOnLight ? StageInkColor.white : Color(nsColor: .labelColor) }
    private var caret: Color { isOnLight ? StageInkColor.caret : .accentColor }
    private var lineHeight: CGFloat {
        (OnboardingStageLayout.font.ascender - OnboardingStageLayout.font.descender).rounded(.up)
    }
    private var lineTop: CGFloat { (layout.paper.midY - lineHeight / 2).rounded() }

    var body: some View {
        let paper = layout.paper
        let shape = RoundedRectangle(cornerRadius: Size.fieldRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            if !isOnLight {
                shape.fill(Color(nsColor: .textBackgroundColor).opacity(Shade.field))
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Part.stroke))
                    .frame(width: paper.width, height: paper.height)
                    .offset(x: paper.minX, y: paper.minY)
            }
            text
                .frame(width: isOnLight ? Size.stageWidth : paper.maxX, height: Size.height, alignment: .topLeading)
                .clipped()
        }
    }

    private func line(_ text: some StringProtocol, x: CGFloat, color: Color) -> some View {
        Text(String(text))
            .font(Font(OnboardingStageLayout.font))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .frame(height: lineHeight)
            .offset(x: x, y: lineTop)
    }

    private func band(from start: CGFloat, to end: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous).fill(caret.opacity(Shade.selection))
            .frame(width: max(end - start, 0), height: lineHeight)
            .offset(x: start, y: lineTop)
    }

    private var text: some View {
        let frame = layout.frame
        return ZStack(alignment: .topLeading) {
            // 確定した直後は，文字の背景を付けて薄くしていく
            if commitChange > 0, !reducesMotion, frame.marked.isEmpty {
                band(from: layout.textStart, to: layout.committedEnd).modifier(FadeOut(duration: Motion.commit)).id(commitChange)
            }
            if let selection = frame.selection {
                let start = layout.textStart + OnboardingStageLayout.width(frame.committed.prefix(selection.lowerBound))
                band(from: start, to: layout.textStart + OnboardingStageLayout.width(frame.committed.prefix(selection.upperBound)))
            }
            line(frame.committed, x: layout.textStart, color: ink)
            ForEach(Array(zip(frame.segments, layout.segmentSpans).enumerated()), id: \.offset) { _, item in
                segment(item.0, x: item.1.x, width: item.1.width)
            }
            line(frame.after, x: layout.textEnd + Space.fine, color: ink)
            // 選んでいる文節があるあいだは，入力位置を出さない
            if !frame.segments.contains(where: { $0.style == .focused }) {
                Rectangle().fill(caret)
                    .frame(width: Space.fine, height: lineHeight)
                    .offset(x: layout.caretX.rounded(), y: lineTop)
            }
        }
    }

    @ViewBuilder private func segment(_ segment: OnboardingFrame.Segment, x: CGFloat, width: CGFloat) -> some View {
        switch segment.style {
        case .reading:
            line(segment.text, x: x, color: ink)
        case .corrected:
            // 修正した文字は，修正の色からふつうの色に戻す
            line(segment.text, x: x, color: ink)
            if !reducesMotion { line(segment.text, x: x, color: correction).modifier(FadeOut(duration: Motion.correct * 2)).id(textChange) }
        case .converted, .focused, .uncertain:
            line(segment.text, x: x, color: ink)
                .modifier(Rise(lift: Space.inset, duration: Motion.convert, reducesMotion: reducesMotion))
                .id(textChange)
        }
        underline(segment.style, width: width)
            .frame(width: width, height: Space.fine, alignment: .top)
            .offset(x: x, y: lineTop + lineHeight)
    }

    @ViewBuilder private func underline(_ style: OnboardingFrame.Style, width: CGFloat) -> some View {
        switch style {
        case .reading, .converted: Rectangle().fill(ink.opacity(Shade.swatchText)).frame(height: Part.stroke)
        case .focused: Rectangle().fill(ink)
        case .corrected: Dashes().stroke(correction, style: StrokeStyle(lineWidth: Space.fine, dash: [Space.fine, Space.fine]))
        case .uncertain: Dashes().stroke(Color(nsColor: .systemOrange), style: StrokeStyle(lineWidth: Space.fine, dash: [Space.group, Space.fine]))
        }
    }
}

/// 左から右への 1 本の線
struct Dashes: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
