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

/// 章の色(pages.json の color の名前)．知らない名前は最初の章の色
struct OnboardingStageColors {
    let ground: Color
    let disc: Color
    let text: Color

    init(_ name: String) {
        typealias Stage = DesignTokens.OnboardingStage
        let colors: (RGB, RGB, RGB) = switch name {
        case "blue": (Stage.Blue.ground, Stage.Blue.disc, Stage.Blue.text)
        case "violet": (Stage.Violet.ground, Stage.Violet.disc, Stage.Violet.text)
        case "teal": (Stage.Teal.ground, Stage.Teal.disc, Stage.Teal.text)
        case "orange": (Stage.Orange.ground, Stage.Orange.disc, Stage.Orange.text)
        case "crimson": (Stage.Crimson.ground, Stage.Crimson.disc, Stage.Crimson.text)
        case "navy": (Stage.Navy.ground, Stage.Navy.disc, Stage.Navy.text)
        case "green": (Stage.Green.ground, Stage.Green.disc, Stage.Green.text)
        default: (Stage.Indigo.ground, Stage.Indigo.disc, Stage.Indigo.text)
        }
        (ground, disc, text) = (colors.0.swiftUI, colors.1.swiftUI, colors.2.swiftUI)
    }
}

/// 舞台の中の置き場所(舞台の左上から)．入力欄の文字は，測った位置に 1 つずつ置く(候補のウィンドウを文節の頭にそろえるため)
struct OnboardingStageLayout {
    let page: OnboardingGuide.Page
    let frame: OnboardingFrame
    /// 大きなウィンドウを出さないページか(入力欄を下げて真ん中に寄せる)
    let isRoomy: Bool
    let head: String?
    let isTerminal: Bool

    static let font = NSFont.systemFont(ofSize: Size.fieldFontSize)

    static func width(_ text: some StringProtocol) -> CGFloat {
        String(text).size(withAttributes: [.font: font]).width
    }

    init(page: OnboardingGuide.Page, frame: OnboardingFrame, frames: [OnboardingFrame], guide: OnboardingGuide) {
        self.page = page
        self.frame = frame
        isRoomy = frames.allSatisfy { $0.panelKind.map(["note", "predict", "reading"].contains) ?? true }
        head = frame.app ?? (page.look == .doc ? guide.text("newDocument") : nil)
        isTerminal = page.look == .term || (frame.app != nil && frame.app == guide.terminalName)
    }

    private var headHeight: CGFloat { head == nil ? 0 : Size.fieldHeadHeight }

    /// 入力欄(上の帯を含む)．発言と帯は入力欄の上に足し，字の高さはどのページでもそろえる
    var paper: CGRect {
        let top = (isRoomy ? Size.fieldRoomyTop : Size.fieldTop) - headHeight + (page.bubble == nil ? 0 : Space.group)
        return CGRect(x: Size.stagePadding, y: top, width: Size.stageWidth - Size.stagePadding * 2, height: Size.fieldHeight + headHeight)
    }

    /// 入力欄の，文字の行
    var field: CGRect {
        CGRect(x: paper.minX, y: paper.maxY - Size.fieldHeight, width: paper.width, height: Size.fieldHeight)
    }

    /// 絵だけを見せる場面か(入力欄を出さない)
    var hidesPaper: Bool {
        let isEmpty = frame.marked.isEmpty && frame.committed.isEmpty
        return switch frame.panelKind {
        case "game", "calcapp", "toast", "table", "file", "chips", "sync": true
        case "form", "palette", "privacy": frame.committed.isEmpty
        case "hand", "kb", "thumb", "ai", "swkeys": isEmpty
        default: false
        }
    }

    /// 押すキーの行の上の端(ウィンドウと絵は，ここまでに収める)
    static var keysTop: CGFloat { Size.height - Size.stageFooterHeight - Space.group - Size.keycapHeight }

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
        return CGRect(x: Size.stagePadding, y: top, width: Size.stageWidth - Size.stagePadding * 2, height: Self.keysTop - Space.group - top)
    }
}

/// 左の舞台: 章の色の背景に，入力欄の見本と，製品の部品で描いた候補のウィンドウを置く．下に押すキー，見出し，見方のボタンを出す
struct OnboardingStageView: View {
    @ObservedObject var model: OnboardingModel

    private var colors: OnboardingStageColors { OnboardingStageColors(model.chapter.color) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            if model.playback.mode == .trial, let trial = model.page.try {
                OnboardingTrial(example: "\(model.guide.text("example"))  \(trial.input)", color: colors.text)
                    .id(model.page.id)
            } else if let frame = model.playback.frame {
                scene(frame)
                keys(frame)
            }
            footer
            if model.isAssumed { assumedTag }
        }
        .frame(width: Size.stageWidth, height: Size.height, alignment: .topLeading)
        .clipped()
        .animation(model.reducesMotion ? nil : .easeInOut(duration: Motion.page / 1000), value: model.chapterIndex)
    }

    private var background: some View {
        // 円の場所は，ページごとに少しずつ変える
        let place = [(0.75, 0.85), (0.1, 0.8), (0.5, 0.95)][model.pageIndex % 3]
        return ZStack(alignment: .topLeading) {
            colors.ground
            Circle().fill(colors.disc)
                .frame(width: Size.discSize, height: Size.discSize)
                .position(x: Size.stageWidth * place.0, y: Size.height * place.1)
                .animation(model.reducesMotion ? nil : .easeInOut(duration: Motion.page / 1000), value: model.pageIndex)
        }
        .accessibilityHidden(true)
    }

    // MARK: - 場面

    private func scene(_ frame: OnboardingFrame) -> some View {
        let layout = OnboardingStageLayout(page: model.page, frame: frame, frames: model.playback.frames, guide: model.guide)
        let panel = model.panel(for: frame)
        return ZStack(alignment: .topLeading) {
            if !layout.hidesPaper {
                if let bubble = model.page.bubble { self.bubble(bubble, above: layout.paper) }
                OnboardingPaper(layout: layout, textChange: model.playback.textChange, commitChange: model.playback.commitChange,
                                correction: Color(nsColor: ResolvedTheme.resolve(model.theme).correction), reducesMotion: model.reducesMotion)
            }
            self.panel(panel, frame: frame, layout: layout)
                .modifier(Rise(lift: isDrawing(panel) ? Size.enterLift : Space.group, duration: isDrawing(panel) ? Motion.screenOpen : Motion.panelOpen,
                               reducesMotion: model.reducesMotion))
                .id([model.playCount, model.playback.panelChange, model.playback.isStill ? model.playback.index ?? 0 : 0])
        }
        .frame(width: Size.stageWidth, height: Size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.guide.text("demo"))
        .accessibilityValue(description(of: frame))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// 読み上げる場面の中身．見出しと，入力欄の文字
    private func description(of frame: OnboardingFrame) -> String {
        [model.guide.macText(frame.caption), frame.committed + frame.segments.map(\.text).joined() + frame.after].filter { !$0.isEmpty }.joined(separator: "、")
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
                OnboardingDrawingView(drawing: drawing, frame: frame, model: model, isAlone: frame.marked.isEmpty && frame.committed.isEmpty)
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

    private func bubble(_ text: String, above paper: CGRect) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Parts.keycapText.swiftUI)
            .padding(.horizontal, Size.cardPadding)
            .frame(height: Size.bubbleHeight)
            .background(Capsule().fill(Parts.keycap.swiftUI))
            .offset(x: paper.minX, y: paper.minY - Space.group - Size.bubbleHeight)
    }

    // MARK: - 押すキー

    /// 打った字のキーキャップを並べる数
    private static let typedKeys = 9

    @ViewBuilder private func keys(_ frame: OnboardingFrame) -> some View {
        let awaited = model.playback.awaited
        let shown = awaited ?? frame
        HStack(spacing: Space.group) {
            if !shown.keys.isEmpty {
                ForEach(Array(shown.keys.enumerated()), id: \.offset) { _, key in
                    OnboardingKeycap(label: model.guide.macKeyLabel(key, single: model.usesSingleKey), isPressed: shown.isDown && awaited == nil,
                                     isAwaited: awaited != nil)
                }
            } else if let typed = shown.typed {
                if awaited != nil {
                    OnboardingKeycap(label: Self.label(ofTyped: typed), isAwaited: true)
                } else {
                    // 続けて打った字を，新しいものが右に来るように並べる
                    let run = model.playback.typedRun(limit: Self.typedKeys)
                    ForEach(Array(run.enumerated()), id: \.offset) { index, key in
                        OnboardingKeycap(label: Self.label(ofTyped: key), isSmall: true).opacity(index + 1 == run.count ? 1 : Shade.keycapOld)
                    }
                }
            }
        }
        .frame(width: Size.stageWidth, height: Size.keycapHeight)
        .contentShape(Rectangle())
        // キーボードを使わなくても進められるようにする
        .onTapGesture { model.acceptKey() }
        .allowsHitTesting(awaited != nil)
        .offset(y: OnboardingStageLayout.keysTop)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(awaited.map { ([caption(for: $0)] + keyNames($0)).joined(separator: " ") } ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.acceptKey() }
        .accessibilityHidden(awaited == nil)
    }

    private static func label(ofTyped key: String) -> String { key == " " ? "Space" : key.uppercased() }

    private func keyNames(_ frame: OnboardingFrame) -> [String] {
        frame.typed.map { [Self.label(ofTyped: $0)] } ?? frame.keys.map { model.guide.macKeyLabel($0, single: model.usesSingleKey) }
    }

    // MARK: - 見出しと見方

    private func caption(for awaited: OnboardingFrame) -> String {
        model.guide.text(awaited.typed == nil ? "pressKey" : "typeKeys")
    }

    private var caption: String {
        if model.playback.mode == .trial, let trial = model.page.try { return model.guide.macText(trial.text) }
        if let awaited = model.playback.awaited { return caption(for: awaited) }
        return model.guide.macText(model.playback.frame?.caption ?? "")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(caption)
                .font(.headline)
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            HStack(spacing: Space.group) {
                modeButton(.watch, "play")
                if model.playback.frames.contains(where: \.waits) { modeButton(.keys, "keys") }
                if model.page.try != nil { modeButton(.trial, "try") }
                Spacer(minLength: 0)
                if model.playback.isStill {
                    stills
                } else if model.playback.mode != .trial {
                    Button(model.guide.text("again")) { model.play(model.playback.mode) }
                        .buttonStyle(StageButtonStyle(text: colors.text))
                }
            }
        }
        .padding(.horizontal, Size.stagePadding)
        .padding(.vertical, Space.window)
        .frame(width: Size.stageWidth, height: Size.stageFooterHeight)
        .background(Parts.footer.swiftUI.opacity(Shade.stageFooter))
        .overlay(alignment: .bottomLeading) { meter }
        .offset(y: Size.height - Size.stageFooterHeight)
    }

    private func modeButton(_ mode: OnboardingPlayback.Mode, _ name: String) -> some View {
        let isSelected = model.playback.mode == mode
        return Button(model.guide.text(name)) { model.play(mode) }
            .buttonStyle(StageButtonStyle(text: colors.text, isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 動きを減らすときに，場面を番号で選ぶ
    private var stills: some View {
        HStack(spacing: Space.inline) {
            ForEach(Array(model.playback.stills.enumerated()), id: \.offset) { number, index in
                let isSelected = model.playback.index == index
                Button(String(number + 1)) { model.showStill(number) }
                    .buttonStyle(StageButtonStyle(text: colors.text, isSelected: isSelected, diameter: Size.stillSize))
                    .accessibilityLabel("\(model.guide.text("scene")) \(number + 1)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    /// 設定の秒数を待っているあいだ，下の端の線を伸ばす
    @ViewBuilder private var meter: some View {
        if let frame = model.playback.frame, frame.isMeter, model.playback.mode != .trial {
            Meter(duration: frame.duration, reducesMotion: model.reducesMotion).id(model.playback.index)
        }
    }

    /// 仮にオンで見せていることを添える
    private var assumedTag: some View {
        Text(model.guide.text("asOn"))
            .font(.caption)
            .foregroundStyle(colors.text)
            .padding(.horizontal, Space.group)
            .frame(height: Size.stillSize)
            .background(Capsule().fill(Parts.footer.swiftUI.opacity(Shade.stageFooter)))
            .padding(Space.window)
            .frame(width: Size.stageWidth, alignment: .trailing)
    }
}

/// 設定の秒数だけ，左から右へ伸びる線
private struct Meter: View {
    let duration: Double
    let reducesMotion: Bool
    @State private var isFull = false

    var body: some View {
        Rectangle().fill(Parts.highlight.swiftUI)
            .frame(width: isFull || reducesMotion ? Size.stageWidth : 0, height: Size.meterHeight)
            .onAppear { withAnimation(.linear(duration: duration / 1000)) { isFull = true } }
            .accessibilityHidden(true)
    }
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

/// 舞台の下のボタン(見方・もう一度・場面の番号)
private struct StageButtonStyle: ButtonStyle {
    let text: Color
    var isSelected = false
    /// 丸いボタンの大きさ．無ければ文字に合わせた横長の形
    var diameter: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(isSelected ? Parts.keycapText.swiftUI : text)
            .padding(.horizontal, diameter == nil ? Size.cardPadding : 0)
            .frame(width: diameter, height: diameter ?? Size.modeHeight)
            .background(Capsule().fill(isSelected ? Parts.keycap.swiftUI : text.opacity(configuration.isPressed ? Shade.stageButton * 2 : Shade.stageButton)))
            .contentShape(Capsule())
    }
}

/// 押すキー．小さいものは，続けて打った字
private struct OnboardingKeycap: View {
    let label: String
    var isSmall = false
    var isPressed = false
    var isAwaited = false

    var body: some View {
        let height = isSmall ? Size.keycapSmallHeight : Size.keycapHeight
        let depth = isSmall ? Space.fine : Size.keycapDepth
        let shape = RoundedRectangle(cornerRadius: isSmall ? Part.rowRadius : Size.keycapRadius, style: .continuous)
        Text(label)
            .font(isSmall ? .callout.weight(.semibold) : .title3.weight(.semibold))
            .foregroundStyle(Parts.keycapText.swiftUI)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, isSmall ? Space.inset : Space.window)
            .frame(minWidth: height)
            .frame(height: height)
            .background(shape.fill(Parts.keycap.swiftUI))
            .overlay(shape.strokeBorder(Parts.highlight.swiftUI, lineWidth: isAwaited ? Size.meterHeight : 0))
            .offset(y: isPressed ? depth : 0)
            .background(shape.fill(Parts.shadow.swiftUI.opacity(Shade.keycapShadow)).offset(y: depth))
    }
}

/// 入力欄の見本．上に文書かアプリの名前の帯を付ける
private struct OnboardingPaper: View {
    let layout: OnboardingStageLayout
    let textChange: Int
    let commitChange: Int
    let correction: Color
    let reducesMotion: Bool

    private var isTerminal: Bool { layout.isTerminal }
    private var ink: Color { isTerminal ? Parts.terminalText.swiftUI : Color(nsColor: .labelColor) }
    private var lineHeight: CGFloat {
        (OnboardingStageLayout.font.ascender - OnboardingStageLayout.font.descender).rounded(.up)
    }
    private var lineTop: CGFloat { (layout.field.midY - lineHeight / 2).rounded() }

    var body: some View {
        let paper = layout.paper
        let shape = RoundedRectangle(cornerRadius: layout.page.look == .chat ? Size.fieldHeight / 2 : Size.fieldRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.fill(isTerminal ? Parts.terminal.swiftUI : Color(nsColor: .textBackgroundColor))
                .background(shape.fill(Parts.shadow.swiftUI.opacity(Shade.keycapShadow)).offset(y: Space.fine))
                .frame(width: paper.width, height: paper.height)
                .offset(x: paper.minX, y: paper.minY)
            if let head = layout.head { self.head(head) }
            text
                .frame(width: paper.maxX, height: Size.height, alignment: .topLeading)
                .clipped()
        }
    }

    private func head(_ title: String) -> some View {
        Text(title)
            .font(.callout)
            .foregroundStyle(ink.opacity(Shade.swatchText))
            .padding(.horizontal, Size.cardPadding)
            .frame(width: layout.paper.width, height: Size.fieldHeadHeight, alignment: .leading)
            .overlay(alignment: .bottom) { ink.opacity(Shade.fieldStroke).frame(height: Part.stroke) }
            .offset(x: layout.paper.minX, y: layout.paper.minY)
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
        RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous).fill(Color.accentColor.opacity(Shade.selection))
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
                Rectangle().fill(Color.accentColor)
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

/// 「試し入力」: 舞台に打つ欄を出し，利用者がふだんどおり Hajime IME で打って試す．
/// 欄は OS の標準の部品なので，入力メソッドは，ほかのアプリの入力欄と同じ道筋で働く．打った文字は読まず，どこにも書かない．ページを移ると消える
private struct OnboardingTrial: View {
    let example: String
    let color: Color
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.group) {
            Text(example)
                .font(.headline)
                .foregroundStyle(color)
                .textSelection(.enabled)
            TextEditor(text: $text)
                .font(Font(OnboardingStageLayout.font))
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .padding(.horizontal, Space.group)
                .padding(.vertical, Size.cardPadding)
                .frame(height: Size.fieldHeight * 2)
                .background(RoundedRectangle(cornerRadius: Size.fieldRadius, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                .focused($isFocused)
                .accessibilityLabel(example)
        }
        .padding(.horizontal, Size.stagePadding)
        .frame(width: Size.stageWidth, alignment: .leading)
        .offset(y: Size.fieldTop)
        .onAppear { isFocused = true }
    }
}
