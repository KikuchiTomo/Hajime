import AppKit
import CoreText
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part

/// 舞台の書体(LINE Seed JP)．このプロセスだけで使えるようにして，ボタンと題にも使う
enum StageLettering {
    private static let isRegistered: Bool = ["LINESeedJP-ExtraBold.subset", "LINESeedJP-Bold.subset"].allSatisfy { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    static func bold(_ size: CGFloat) -> Font { isRegistered ? .custom("LINESeedJP-Bold", fixedSize: size) : .system(size: size, weight: .bold) }

    static func heavyFont(_ size: CGFloat) -> NSFont {
        (isRegistered ? NSFont(name: "LINESeedJP-ExtraBold", size: size) : nil) ?? .systemFont(ofSize: size, weight: .heavy)
    }
}

/// 舞台の上の色
enum StageInkColor {
    static let white = color(StageTokens.white)
    static let ink = color(StageTokens.ink)
    static let caret = color(StageTokens.caret)
    /// 選んでいないボタンの地(明るい面でも暗い面でも，白い字が読める濃さ)
    static let chip = color(StageTokens.chip).opacity(0.3)

    private static func color(_ color: StageColor) -> Color { Color(.sRGB, red: color.red, green: color.green, blue: color.blue) }
}

/// 舞台を置く，画面いっぱいの枠の無いウィンドウ
final class OnboardingStageWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 描画用のスレッドが描いた層を見せる面．押しても何も起こさない(押すものは，上に重ねた SwiftUI の部品)
struct OnboardingStageSurface: NSViewRepresentable {
    let renderer: OnboardingStageRenderer
    let onPress: () -> Void

    final class Surface: NSView {
        var renderer: OnboardingStageRenderer?
        var onPress: () -> Void = {}

        override func makeBackingLayer() -> CALayer { CALayer() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onPress() }

        override func layout() {
            super.layout()
            refresh()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            refresh()
        }

        private func refresh() {
            let place = OnboardingStageGeometry(bounds.size)
            renderer?.resize(place.area, unit: place.unit, pixels: Double(window?.backingScaleFactor ?? 2))
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.renderer = renderer
        view.layer?.addSublayer(renderer.layer)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) { view.onPress = onPress }
}

/// 画面の大きさから決まる，舞台の範囲と倍率
struct OnboardingStageGeometry {
    /// 窓とまわりの余白が入る大きさ
    private static let room = CGSize(width: 1000, height: 690)
    /// 窓を真ん中より少し上に置くための，舞台のずれ
    private static let lift = 8.0

    let unit: Double
    let area: StageRect

    init(_ size: CGSize) {
        unit = min(1, max(size.width / Self.room.width, 0.4), max(size.height / Self.room.height, 0.4))
        let width = size.width / unit, height = size.height / unit
        area = StageRect((StageTheatre.size.width - width) / 2, (StageTheatre.size.height - height) / 2 + Self.lift, width, height)
    }

    /// 窓の左上(ポイント)
    var windowOrigin: CGPoint { CGPoint(x: (StageTheatre.window.x - area.x) * unit, y: (StageTheatre.window.y - area.y) * unit) }
}

/// 初期設定の画面: 光の面の舞台と，その上のボタン・設定・実演
struct OnboardingStageScreen: View {
    @ObservedObject var model: OnboardingModel
    let renderer: OnboardingStageRenderer
    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let place = OnboardingStageGeometry(proxy.size)
            ZStack(alignment: .topLeading) {
                OnboardingStageSurface(renderer: renderer) { model.hurryStage() }
                if model.stageStatus.phase == .open {
                    page(in: place.area)
                        .frame(width: StageTheatre.window.width, height: StageTheatre.window.height, alignment: .topLeading)
                        .scaleEffect(place.unit, anchor: .topLeading)
                        .offset(x: place.windowOrigin.x, y: place.windowOrigin.y)
                    if model.page.kind != .ready, model.page.kind != .end { close.offset(x: proxy.size.width - 56, y: 40) }
                    if scene.layout != nil {
                        contents.frame(width: proxy.size.width - 64, height: 44, alignment: .trailing).offset(y: 40)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .tint(StageInkColor.ink)
        // 設定の行は，選んでいることを Color.accentColor で描く
        .accentColor(StageInkColor.ink)
        .onChange(of: model.pageIndex) { isTitleFocused = true }
    }

    private var scene: StageScene { model.guide.stageScene(of: model.pageIndex) }
    /// 舞台がこのページを見せ終えて，押すものを出してよいか
    private var isReady: Bool { model.stageStatus.scene == scene && !model.stageStatus.isChanging }

    private func page(in area: StageRect) -> some View {
        ZStack(alignment: .topLeading) {
            // 題は舞台が描くので，読み上げにだけ伝える
            Text(model.page.title).font(StageLettering.bold(15)).opacity(0.001)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .accessibilityHint(model.guide.macText(model.page.body))
                .offset(x: 46, y: 40)
                .allowsHitTesting(false)
            if isReady {
                if let layout = scene.layout {
                    OnboardingStageDemo(model: model, layout: layout).id(model.pageIndex)
                    if layout != .open { card(layout) }
                }
                choices
                navigation
                dots(in: area)
            }
        }
        .animation(model.reducesMotion ? nil : .easeOut(duration: 0.18), value: isReady)
    }

    // MARK: - 白い面

    /// 設定を並べる白い面の中身
    private func card(_ layout: StageLayout) -> some View {
        let lines = model.stageTitle.count
        return ScrollView {
            OnboardingPageContent(model: model)
                .padding(.vertical, Space.inset)
                .padding(.horizontal, Space.fine)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .font(StageLettering.bold(13))
        .frame(width: 380, height: 414 - CGFloat(lines - 1) * 39)
        .offset(x: layout == .left ? 46 : 474, y: 82 + CGFloat(lines - 1) * 39)
        .id(model.pageIndex)
    }

    // MARK: - 選ぶもの

    @ViewBuilder private var choices: some View {
        switch scene {
        case .theme: slats
        case .contents: tiles
        case .style: OnboardingFlow(spacing: Space.group, lineSpacing: Space.group) { options(size: 14, padding: Part.pillPaddingXSmall, height: 44) }.frame(width: 480, alignment: .leading).offset(x: 42, y: 98)
        case .hero, .tour(_, _, .left), .tour(_, _, .right): EmptyView()
        case .done:
            if model.inputState == .missing {
                Button(model.guide.text("addInput")) { model.addInput() }
                    .buttonStyle(StagePill(fill: StageInkColor.ink.opacity(0.08), ink: StageInkColor.ink, size: 14, padding: Part.pillPaddingXSmall, height: 40))
                    .accessibilityHint(model.guide.text(model.inputFailed ? "addInputFailed" : "addInputNote"))
                    .offset(x: 436, y: 446)
            }
        case .setupSwitch: HStack(spacing: Space.group) { options(size: 14, padding: Part.pillPaddingXChoice, height: 44) }.offset(x: 42, y: 508)
        case .view: HStack(spacing: Space.group) { options(size: 15, padding: Part.pillPaddingXChoice, height: 46) }.offset(x: 42, y: 508)
        default:
            HStack(spacing: Space.group) {
                if let name = model.choiceName {
                    Text(name).font(StageLettering.bold(15)).foregroundStyle(StageInkColor.white).fixedSize().padding(.leading, Space.window).padding(.trailing, Space.window - Space.group)
                }
                options(size: 15, padding: Part.pillPaddingX, height: 46)
            }
            // 名前とボタンを 1 つの枠にまとめる(明るい面の上でも，白い字が読める濃さ)
            .background(Capsule().fill(model.choiceName == nil ? .clear : StageInkColor.chip))
            .offset(x: 42, y: 508)
        }
        if model.saveFailed {
            Text(model.guide.text("saveFailed")).font(StageLettering.bold(13)).foregroundStyle(scene.layout == nil || scene.layout == .open ? StageInkColor.white : .red)
                .fixedSize().offset(x: 42, y: 572)
        }
    }

    @ViewBuilder private func options(size: CGFloat, padding: CGFloat, height: CGFloat) -> some View {
        ForEach(model.stageChoices) { choice in
            Button(choice.label) { model.choose(choice) }
                .buttonStyle(StagePill(fill: choice.isChosen ? StageInkColor.white : StageInkColor.chip, ink: choice.isChosen ? StageInkColor.ink : StageInkColor.white,
                                       size: size, padding: padding, height: height))
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(choice.isChosen ? .isSelected : [])
        }
    }

    /// テーマの帯．帯は舞台が描くので，押す所だけを重ねる
    private var slats: some View {
        ForEach(model.stageChoices) { choice in
            let place = StageTheatre.slat(choice.index, chosen: model.stageFacts.theme)
            Button { model.choose(choice) } label: { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .frame(width: place.width, height: place.height)
                .onHover { model.hoverTheme($0 ? choice.index : nil) }
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(choice.isChosen ? .isSelected : [])
                .offset(x: place.x, y: place.y)
        }
    }

    /// 機能の紹介の章の一覧．札は舞台が描くので，押す所だけを重ねる
    @ViewBuilder private var tiles: some View {
        let chapters = Array(model.guide.chapters.dropFirst().enumerated())
        ForEach(chapters, id: \.offset) { index, chapter in
            let place = StageTheatre.tile(index)
            Button { model.go(to: model.guide.pages(in: chapter).lowerBound) } label: { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .frame(width: place.width, height: place.height)
                .onHover { model.hoverChapter($0 ? index : nil) }
                .accessibilityLabel(chapter.name)
                .offset(x: place.x, y: place.y)
        }
        if let page = model.resumePage {
            Button(model.guide.text("resume")) { model.go(to: page) }.buttonStyle(StagePill(fill: StageInkColor.chip, ink: StageInkColor.white)).offset(x: 42, y: 508)
        }
    }

    // MARK: - 進む・戻る

    private var isDark: Bool { scene == .done || scene.layout == .left || scene.layout == .right }

    private var navigation: some View {
        let right: CGFloat = scene == .done ? 60 : scene.layout == .right ? 48 : scene.layout == .left ? 476 : 42
        return HStack(spacing: scene == .done ? Space.group + Space.inline : Space.inline) {
            if model.pageIndex > 0 {
                Button(model.guide.text("back")) { model.back() }
                    .buttonStyle(StagePill(fill: .clear, ink: isDark ? StageInkColor.ink : StageInkColor.white))
            }
            // 基本の設定の終わりでは，機能の紹介へ進むほかに，ここで終えられる
            if scene == .done {
                Button(model.closeTitle) { model.finish() }.buttonStyle(StagePill(fill: StageInkColor.ink.opacity(0.08), ink: StageInkColor.ink))
            }
            Button(model.nextTitle) { model.advance() }
                .buttonStyle(StagePill(fill: isDark ? StageInkColor.ink : StageInkColor.white, ink: isDark ? StageInkColor.white : StageInkColor.ink))
                .keyboardShortcut(.defaultAction)
        }
        .frame(width: StageTheatre.window.width - right, alignment: .trailing)
        .offset(y: 506)
    }

    private func dots(in area: StageRect) -> some View {
        // 章の一覧は，ページの並びに数えない
        let pages = scene == .contents ? [] : model.chapterPages.filter { model.guide.pages[$0].kind != .contents }, length = CGFloat(pages.count) * 14 + 10
        let place: CGPoint = switch scene {
        case .done: CGPoint(x: 50, y: 546)
        case .tour(_, _, .right): CGPoint(x: 36, y: 554)
        case .tour(_, _, .left): CGPoint(x: 496, y: 554)
        default: CGPoint(x: 852 - length, y: 50)
        }
        // 通知は，点より手前に出る
        let notice = StageTheatre.noticePlace(area), x = StageTheatre.window.x + place.x, y = StageTheatre.window.y + place.y
        let isCovered = model.stageStatus.isNotifying && notice.x < x + length && notice.y < y + 7 && notice.maxY > y
        return HStack(spacing: Part.pageDotGap) {
            ForEach(pages, id: \.self) { index in
                Capsule().fill(StageInkColor.white.opacity(index == model.pageIndex ? 1 : 0.42)).frame(width: index == model.pageIndex ? 24 : 7, height: 7)
            }
        }
        .opacity(isCovered ? 0 : 1)
        .offset(x: place.x, y: place.y)
        .accessibilityHidden(true)
    }

    /// 章の一覧へ戻るボタン(閉じるボタンの左)
    private var contents: some View {
        Button(model.guide.text("list")) { model.showContents() }
            .buttonStyle(StagePill(fill: .clear, ink: StageInkColor.white.opacity(0.85), size: 14, padding: Part.pillPaddingXSmall, height: 44))
    }

    /// 窓の外の右上に置く，閉じるボタン(選んだ値を書いて閉じる)
    private var close: some View {
        Button { model.finish() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)) }
            // 明るいデスクトップが透けても見える濃さ
            .buttonStyle(StagePill(fill: .clear, ink: StageInkColor.white.opacity(0.85), size: 14, padding: 14, height: 44))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(model.closeTitle)
    }
}

/// 丸い端のボタン
struct StagePill: ButtonStyle {
    let fill: Color
    let ink: Color
    var size: CGFloat = 15
    var padding: CGFloat = Part.pillPaddingX
    var height: CGFloat = 46

    func makeBody(configuration: Configuration) -> some View { Pill(style: self, configuration: configuration) }

    private struct Pill: View {
        let style: StagePill
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(StageLettering.bold(style.size))
                .foregroundStyle(style.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, style.padding)
                .frame(height: style.height)
                .background(Capsule().fill(style.fill))
                .overlay(Capsule().fill(style.ink.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.08 : 0)))
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
        }
    }
}

/// 左から並べ，入らなければ次の行へ送る
struct OnboardingFlow: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: .unspecified)
        }
    }
}

/// 機能の紹介の実演．ページごとに，違う向きから入ってくる．打つ文だけのページは，文を大きく見せる
struct OnboardingStageDemo: View {
    @ObservedObject var model: OnboardingModel
    let layout: StageLayout
    @State private var isShown = false

    private static let entrances: [(x: CGFloat, y: CGFloat, scale: CGFloat)] = [(0, 46, 1), (60, 0, 1), (0, 0, 0.82), (0, -40, 1), (-60, 10, 1), (0, 30, 1.16)]

    var body: some View {
        let from = Self.entrances[model.pageIndex % Self.entrances.count], isShown = isShown || model.reducesMotion
        content
            .scaleEffect(isShown ? 1 : from.scale)
            .offset(x: isShown ? 0 : from.x, y: isShown ? 0 : from.y)
            .opacity(isShown ? 1 : 0)
            .onAppear { withAnimation(.timingCurve(0.16, 1.18, 0.3, 1, duration: 0.9)) { self.isShown = true } }
    }

    @ViewBuilder private var content: some View {
        if model.isGrandPage {
            OnboardingGrandText(model: model, layout: layout)
        } else {
            let camera = model.demoCamera, art = model.demoArt
            ZStack(alignment: .topLeading) {
                // 打つ文と，製品に部品の無い絵は，舞台(StageTheatre)が描く．ここでは製品の部品だけを，同じ構図で重ねる
                if art == nil {
                    OnboardingStageView(model: model, floor: OnboardingModel.demoFloor(layout), showsPanelOnly: true)
                        .environment(\.isOnStage, true)
                        .scaleEffect(camera.scale, anchor: .topLeading)
                        .offset(x: camera.x, y: camera.y)
                        .animation(model.reducesMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: StageCamera.length / 1000), value: camera)
                }
                if model.pretends {
                    // 見本が，今の設定ではなく，オンにしたときの動きであることを知らせる
                    Text(model.guide.text("asOn")).font(StageLettering.bold(13.5)).foregroundStyle(StageInkColor.white.opacity(0.86)).fixedSize()
                        .frame(width: layout == .open ? 852 : layout == .left ? 880 : 416, height: 34, alignment: .trailing)
                        .offset(y: layout == .open ? 88 : 40)
                }
                if let frame = model.playback.frame, art?.showsKeys ?? true {
                    OnboardingDemoKeys(model: model, frame: frame).offset(x: layout == .open ? 50 : layout == .left ? 500 : 40, y: layout == .open ? 88 : 40)
                }
            }
            .frame(width: StageTheatre.window.width, height: StageTheatre.window.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// 入力先のアプリの名前と，押したキー
private struct OnboardingDemoKeys: View {
    @ObservedObject var model: OnboardingModel
    let frame: OnboardingFrame

    var body: some View {
        HStack(spacing: Part.keyPillGap) {
            if let app = frame.app {
                Text(app).font(StageLettering.bold(15)).foregroundStyle(StageInkColor.white).fixedSize().padding(.horizontal, Part.keyPillPaddingX).frame(height: 34)
                    .overlay(Capsule().strokeBorder(StageInkColor.white.opacity(0.5), lineWidth: 1.5))
                    .padding(.trailing, Space.group)
            }
            ForEach(Array(frame.keys.enumerated()), id: \.offset) { _, key in
                Text(model.guide.macKeyLabel(key, single: model.usesSingleKey))
                    .font(StageLettering.bold(15))
                    .foregroundStyle(frame.isDown ? StageInkColor.ink : StageInkColor.white)
                    .fixedSize()
                    .padding(.horizontal, Part.keyPillPaddingX)
                    .frame(height: 34)
                    .background(Capsule().fill(StageInkColor.white.opacity(frame.isDown ? 1 : 0.2)))
            }
        }
    }
}

/// 打つ文を，窓いっぱいの大きい字で見せる．訂正や予測の知らせは，字の下に添える
private struct OnboardingGrandText: View {
    @ObservedObject var model: OnboardingModel
    let layout: StageLayout

    private static let noticeScale: CGFloat = 1.45
    private let middle: CGFloat = 282

    private var place: (left: CGFloat, room: CGFloat, largest: CGFloat) {
        switch layout {
        case .open: (50, 790, 120)
        case .left: (500, 352, 72)
        case .right: (40, 352, 72)
        }
    }

    private func width(_ text: String, _ size: CGFloat) -> CGFloat { text.isEmpty ? 0 : text.size(withAttributes: [.font: StageLettering.heavyFont(size), .kern: -0.04 * size]).width }

    /// 途中で字の大きさが変わらないよう，いちばん長い文が収まる大きさにそろえる
    private var size: CGFloat {
        let longest = model.playback.frames.map { width($0.committed + $0.segments.map(\.text).joined() + $0.after, 100) }.max() ?? 100
        return min(place.room / max(longest, 1) * 100, place.largest)
    }

    var body: some View {
        if let frame = model.playback.frame {
            let size = size, rule = middle + size * 0.62
            ZStack(alignment: .topLeading) {
                line(frame, size: size, rule: rule)
                keys(frame).offset(x: place.left, y: 128)
                notice(frame, size: size, rule: rule)
            }
            .frame(width: StageTheatre.window.width, height: StageTheatre.window.height, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(frame.committed + frame.segments.map(\.text).joined() + frame.after)
        }
    }

    private func glyphs(_ text: String, _ size: CGFloat) -> some View {
        Text(text).font(Font(StageLettering.heavyFont(size))).kerning(-0.04 * size).foregroundStyle(StageInkColor.white).lineLimit(1).fixedSize()
            .frame(height: size * 1.4)
    }

    @ViewBuilder private func line(_ frame: OnboardingFrame, size: CGFloat, rule: CGFloat) -> some View {
        let start = place.left, committed = width(frame.committed, size)
        let spans = frame.segments.reduce(into: [(x: CGFloat, width: CGFloat)]()) { $0.append(($0.last.map { $0.x + $0.width } ?? start + committed, width($1.text, size))) }
        let end = spans.last.map { $0.x + $0.width } ?? start + committed
        glyphs(frame.committed, size).offset(x: start, y: middle - size * 0.7)
        ForEach(Array(zip(frame.segments, spans).enumerated()), id: \.offset) { _, item in
            let isReading = item.0.style == .reading
            glyphs(item.0.text, size)
                .modifier(Rise(lift: isReading ? 0 : size * 0.16, duration: DesignTokens.Motion.Onboarding.convert, reducesMotion: model.reducesMotion || isReading))
                .id(isReading ? 0 : model.playback.textChange)
                .offset(x: item.1.x, y: middle - size * 0.7)
            Capsule().fill(StageInkColor.white).frame(width: max(item.1.width - 6, 1), height: item.0.style == .focused ? 5 : 2).offset(x: item.1.x + 2, y: rule)
        }
        glyphs(frame.after, size).offset(x: end, y: middle - size * 0.7)
        if !frame.segments.contains(where: { $0.style == .focused }) {
            let behind = frame.cursor > 0 ? width(String((frame.segments.last?.text ?? "").suffix(frame.cursor)), size) : 0
            Capsule().fill(StageInkColor.caret).frame(width: 4, height: size * 1.04).offset(x: end - behind + 1, y: middle - size * 0.52)
        }
    }

    private func keys(_ frame: OnboardingFrame) -> some View { OnboardingDemoKeys(model: model, frame: frame) }

    /// 本物の部品で描いた知らせ(もしかして・予測・読み)．字の左にそろえ，下(読みは上)に置く
    private func notice(_ frame: OnboardingFrame, size: CGFloat, rule: CGFloat) -> some View {
        let stage = OnboardingStageLayout(frame: frame, floor: DesignTokens.Size.Onboarding.height)
        let scale = Self.noticeScale, isAbove = frame.panelKind == "reading"
        let x = stage.anchorX - DesignTokens.Size.Onboarding.cardPadding
        let y = isAbove ? stage.paper.minY - Space.stack : stage.paper.maxY + DesignTokens.Size.Onboarding.demoGap
        let target = isAbove ? middle - size * 0.72 - 14 : rule + 26
        return OnboardingStageView(model: model, floor: DesignTokens.Size.Onboarding.height, showsPanelOnly: true)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: place.left - x * scale, y: target - y * scale)
            .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
    }
}
