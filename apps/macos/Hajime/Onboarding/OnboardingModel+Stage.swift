import AppKit
import HajimeApplication
import HajimeDomain

/// 実演で測ったウィンドウの見分け
struct DemoWindow: Equatable {
    let panel: JSONValue?
    let mode: String?
    let marked: String
    let committed: String
}

private extension StageRect {
    init(_ rect: CGRect) { self.init(Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)) }
}

/// 初期設定の舞台(光の面の画面)に渡す値と，舞台の上のボタン
extension OnboardingModel {
    /// 窓の下に並べる選択肢の 1 つ
    struct StageChoice: Identifiable, Equatable {
        enum Action: Equatable {
            case option(String)
            case toggle(Bool)
            case edit(String)
        }

        var index: Int
        /// ボタンに書く短い名前と，読み上げる名前
        var label: String
        var name: String
        var isChosen: Bool
        var action: Action

        var id: Int { index }
    }

    private static let names = (style: "inputStyle", live: "liveConversion", view: "candidatePresentation", theme: "theme", updates: "checksForUpdates")

    private func optionIndex(_ name: String) -> Int {
        let current = value(name).map(OnboardingPlayer.keyText)
        return guide.settings[name]?.options?.firstIndex { $0.value == current } ?? 0
    }

    /// 今のページの題(白い面に並べるときは，語の切れ目で折り返す)
    var stageTitle: [String] {
        guard let layout = guide.stageScene(of: pageIndex).layout, layout != .open else { return [page.title] }
        let font = StageLettering.heavyFont(27)
        return OnboardingLines.lines(page.title, width: 376) { Double($0.size(withAttributes: [.font: font]).width) }
    }

    var stageFacts: StageFacts {
        var facts = StageFacts()
        facts.style = optionIndex(Self.names.style)
        facts.isLive = value(Self.names.live) != .bool(false)
        facts.view = optionIndex(Self.names.view)
        facts.theme = optionIndex(Self.names.theme)
        facts.checksUpdates = value(Self.names.updates) == .bool(true)
        facts.switchNames = ["toEn", "toJa"].map { guide.macKeyLabel($0, single: usesSingleKey) }
        facts.title = stageTitle
        facts.notice = page.notice
        facts.summary = guide.overview.map { [$0.label, summary(of: $0.page)] }
        facts.themeNames = (guide.settings[Self.names.theme]?.options ?? []).map(\.label.macOS)
        facts.look = StageLook(ResolvedTheme.resolve(theme))
        facts.variants = ScriptVariant.allCases.map(\.label)
        facts.hoveredTheme = hoveredTheme
        facts.hoveredChapter = hoveredChapter
        if page.kind == .contents {
            let font = StageLettering.heavyFont(20)
            facts.chapters = guide.chapters.dropFirst().map { chapter in
                let pages = guide.pages(in: chapter), name = OnboardingLines.lines(chapter.name, width: 128) { Double($0.size(withAttributes: [.font: font]).width) }
                return .init(name: name, seen: Double(pages.count(where: isSeen)) / Double(max(pages.count, 1)))
            }
        }
        facts.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return facts
    }

    private func summary(of page: String) -> String {
        let name = switch page {
        case "switch": OnboardingValues.modeSwitch
        case "style": Self.names.style
        case "live": Self.names.live
        case "view": Self.names.view
        case "theme": Self.names.theme
        default: Self.names.updates
        }
        switch value(name) {
        case .bool(let isOn)?: return isOn ? "オン" : "オフ"
        case .string(let value)?:
            guard let option = guide.settings[name]?.options?.first(where: { $0.value == value }) else { return "" }
            return shortLabel(name, option)
        default: return ""
        }
    }

    /// ボタンに書く短い名前(切り替えキーは，キーの名前だけにする)
    private func shortLabel(_ name: String, _ option: OnboardingGuide.Setting.Option) -> String {
        guard name == OnboardingValues.modeSwitch else { return option.label.macOS }
        let isSingle = option.value == ModeSwitchStyle.single.rawValue
        let keys = ["toEn", "toJa"].map { guide.macKeyLabel($0, single: isSingle) }
        return isSingle ? keys[1] : keys.joined(separator: "・")
    }

    /// 今のページの，窓の下に並べる選択肢
    var stageChoices: [StageChoice] {
        if let place = page.link, (page.set ?? []).isEmpty { return [editChoice(place, title: guide.places[place] ?? place)] }
        guard let name = page.set?.first, let setting = guide.settings[name] else { return [] }
        switch setting.kind {
        case .toggle:
            let isOn = value(name) == .bool(true)
            return [("オン", true), ("オフ", false)].enumerated().map { index, item in
                StageChoice(index: index, label: item.0, name: "\(setting.label) \(item.0)", isChosen: isOn == item.1, action: .toggle(item.1))
            }
        case .list, .note: return [editChoice(setting.place ?? page.link ?? "", title: setting.label)]
        case .pick, .num:
            return (setting.options ?? []).enumerated().map { index, option in
                StageChoice(index: index, label: shortLabel(name, option), name: option.label.macOS, isChosen: isChosen(option.value, of: name), action: .option(option.value))
            }
        }
    }

    private func editChoice(_ place: String, title: String) -> StageChoice {
        StageChoice(index: 0, label: guide.text("edit"), name: "\(title)、\(guide.editText(place))", isChosen: false, action: .edit(place))
    }

    func choose(_ choice: StageChoice) {
        switch choice.action {
        case .edit(let place): edit(place)
        case .toggle(let isOn): if let name = page.set?.first { set(name, .bool(isOn)) }
        case .option(let value): if let name = page.set?.first { choose(value, of: name) }
        }
    }

    /// 機能の紹介で，選ぶボタンの左に出す設定の名前．題と同じなら出さない
    var choiceName: String? {
        guard guide.stageScene(of: pageIndex).layout == .open, let name = page.set?.first, let label = guide.settings[name]?.label, label != page.title else { return nil }
        return label
    }

    // MARK: - 実演

    /// 今の設定ではなく，ほかの値にしたときの動きを見せているとき(既定がオフの機能のページ)に，添える文
    var pretense: String? {
        guard let name = ((page.set ?? []) + (page.more ?? [])).first(where: { page.show?[$0] != nil && value($0) != shown($0) }) else { return nil }
        // 選択肢が「オン・オフ」でない設定では，選択肢の名前を書く
        guard let option = guide.settings[name]?.options?.first(where: { shown(name) == .string($0.value) }) else { return guide.text("asOn") }
        return guide.text("asChosen").replacingOccurrences(of: "%@", with: option.label.macOS)
    }

    /// 実演の中の，ウィンドウを収める範囲の下の端(実演の座標)
    static func demoFloor(_ layout: StageLayout) -> CGFloat { layout == .open ? (490 - demoOrigin(layout).y) / demoScale(layout) : 528 }
    /// 絵を写す倍率と位置
    static func demoScale(_ layout: StageLayout) -> CGFloat { layout == .open ? 1.3 : 1 }
    static func demoOrigin(_ layout: StageLayout) -> CGPoint {
        let width = DesignTokens.Size.Onboarding.stageWidth
        return switch layout {
        case .open: CGPoint(x: (StageTheatre.window.width - width * demoScale(layout)) / 2, y: -14)
        case .left: CGPoint(x: StageTheatre.window.width - width, y: 0)
        case .right: .zero
        }
    }

    /// 今のコマの構図
    var demoCamera: StageCamera { playback.index.flatMap { demoCameras.indices.contains($0) ? demoCameras[$0] : nil } ?? StageCamera(scale: 1, x: 0, y: 0) }

    /// 今のコマの，舞台が描く絵
    var demoArt: StageArt? { playback.frame.flatMap { StageArt($0, guide: guide) } }

    /// コマごとの構図を決め直す(ページか設定が変わったとき)．
    /// ウィンドウの大きさを測るのは 1 つに数十ミリ秒かかることがある．このプロセスはほかのアプリの入力も処理しているので，
    /// まとめて測らず，1 つ測るたびに，たまっている入力を先に処理させる
    func planDemo() {
        demoCameras = []
        demoPlan += 1
        guard stage != nil, let layout = guide.stageScene(of: pageIndex).layout, !isGrandPage else { return }
        measureDemo([], layout, plan: demoPlan)
    }

    private func measureDemo(_ shots: [(shot: StageCamera.Shot, length: Double)], _ layout: StageLayout, plan: Int) {
        guard plan == demoPlan else { return }
        var shots = shots
        while shots.count < playback.frames.count {
            let index = shots.count, measured = demoShot(index, layout)
            shots.append((measured.shot, playback.frames[index].duration))
            if measured.isCostly {
                let next = shots
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.measureDemo(next, layout, plan: plan) } }
                return
            }
        }
        let origin = Self.demoOrigin(layout), drawing = StageCamera(scale: Double(Self.demoScale(layout)), x: Double(origin.x), y: Double(origin.y))
        demoCameras = StageCamera.plan(shots, layout: layout, drawing: drawing)
        showDemo(restarts: playback.index == 0)
    }

    /// index のコマに写っているもの
    private func demoShot(_ index: Int, _ layout: StageLayout) -> (shot: StageCamera.Shot, isCostly: Bool) {
        let frame = playback.frames[index], stage = OnboardingStageLayout(frame: frame, floor: Self.demoFloor(layout), measure: demoMeasure)
        let isEmpty = frame.committed.isEmpty && frame.marked.isEmpty && frame.after.isEmpty
        let space = DesignTokens.Size.Space.group
        let line = isEmpty || stage.hidesPaper ? nil : CGRect(x: stage.textStart, y: stage.paper.minY + space, width: stage.textEnd - stage.textStart + stage.measured(frame.after) + space,
                                                             height: stage.paper.height - space * 2)
        if case .drawing? = panel(for: frame) {
            // キーの絵は，打つ文と合わせて真ん中に収める
            guard let height = keysHeight(frame) else { return (.drawing, false) }
            // 親指キーの絵は，欄より狭い
            typealias Size = DesignTokens.Size.Onboarding
            let width = frame.panelKind == "thumb" ? Size.sliderWidth * 2 + Size.cardGap * 2 : stage.paper.width
            let keys = CGRect(x: stage.paper.midX - width / 2, y: stage.paper.maxY + Size.cardGap * 2, width: width, height: height)
            let whole = line.map(keys.union) ?? keys
            return (.window(StageRect(whole)), false)
        }
        let mode = playback.modeLabel(at: index)
        guard frame.panel != nil || mode != nil else { return (.line(line.map(StageRect.init)), false) }
        // 同じウィンドウが続くコマでは，測り直さない
        let key = DemoWindow(panel: frame.panel, mode: mode, marked: frame.marked, committed: frame.committed)
        if let known = demoWindow, known.key == key { return (known.shot, false) }
        demoWindows.show(OnboardingStageView.windows(self, frame: frame, mode: mode, layout: stage))
        let windows = demoWindows.shownFrames
        let whole = (windows + (line.map { [$0] } ?? [])).reduce(CGRect.null) { $0.union($1) }
        let shot: StageCamera.Shot = windows.isEmpty ? .line(line.map(StageRect.init)) : .window(StageRect(whole))
        demoWindow = (key, shot)
        return (shot, true)
    }

    /// キーの絵の高さ．ほかの絵では nil
    private func keysHeight(_ frame: OnboardingFrame) -> CGFloat? {
        typealias Size = DesignTokens.Size.Onboarding
        guard case .object(let panel)? = frame.panel else { return nil }
        return switch frame.panelKind {
        case "kb": (Size.cellSize + Size.cellGap) * (panel["nicola"] == .bool(true) ? 4 : 3)
        case "thumb": Size.rowHeight * 2 + Size.cellSize + Size.cardGap * 2
        default: nil
        }
    }

    /// 今のコマの文と絵を，舞台に渡す
    func showDemo(restarts: Bool = false) {
        guard let stage else { return }
        var demo: StageDemo?
        if let index = playback.index, let layout = guide.stageScene(of: pageIndex).layout, !isGrandPage {
            let frame = playback.frames[index], correction = StageColor(ResolvedTheme.resolve(theme).correction)
            let hidesLine = OnboardingStageLayout(frame: frame, floor: Self.demoFloor(layout), measure: demoMeasure).hidesPaper
            demo = StageDemo(art: demoArt, line: hidesLine ? nil : StageLine(frame, correction: correction), camera: demoCamera,
                             frame: index, textChange: playback.textChange, commitChange: playback.commitChange)
        }
        stage.perform { [demo] in $0.show(demo, restarts: restarts, $1) }
    }

    func hoverChapter(_ index: Int?) {
        guard hoveredChapter != index else { return }
        hoveredChapter = index
        updateStage()
    }

    /// 打つ文だけを見せるページか(候補のウィンドウや絵を出さない)
    var isGrandPage: Bool {
        guide.stageScene(of: pageIndex).layout != nil
            && playback.frames.allSatisfy { frame in frame.panelKind.map { ["note", "reading", "prediction"].contains($0) } ?? true }
            && playback.frames.contains { !$0.marked.isEmpty || !$0.committed.isEmpty }
    }

    // MARK: - 舞台を動かす

    /// 始まりか終わりの場面を見せているあいだなら，飛ばして true
    @discardableResult
    func hurryStage() -> Bool {
        guard let stage, stageStatus.phase == .intro || stageStatus.phase == .ending else { return false }
        stage.perform { $0.hurry($1) }
        return true
    }

    /// 選んだ値を舞台に伝える．色は，押した所から広がる
    func updateStage() {
        guard let stage else { return }
        let facts = stageFacts, point = pointer
        stage.perform { $0.update(facts, $1, at: point) }
    }

    /// 開いているページへ舞台を移す
    func moveStage() {
        guard let stage else { return }
        let facts = stageFacts, scene = guide.stageScene(of: pageIndex)
        stage.perform { $0.go(scene, facts, $1) }
    }

    /// 初めの場面(始まりの演出か，途中のページ)を見せる
    func startStage() {
        guard let stage else { return }
        let facts = stageFacts, scene = guide.stageScene(of: pageIndex), isFirst = pageIndex == 0
        stage.perform { theatre, now in
            theatre.update(facts, now)
            if isFirst { theatre.start(now) } else { theatre.settle(scene) }
        }
        planDemo()
        showDemo(restarts: true)
    }

    /// 終わりの場面を見せる．見せる舞台が無ければ false
    func endStage() -> Bool {
        guard let stage, let window else { return false }
        if page.kind == .end {
            stage.perform { $0.farewell($1) }
            return true
        }
        guard page.kind == .ready else { return false }
        let place = OnboardingStageGeometry(window.frame.size)
        // 入力メニューは，メニューバーの右の，時計とコントロールセンターの左にある
        let target = StagePoint(place.area.maxX - 230 / place.unit, place.area.y + 12 / place.unit)
        // 機能の紹介を見ずに終える人には，どこから見られるかを知らせる
        let text = guide.text("tourPlace")
        stage.perform {
            $0.finish(target, $1)
            $0.announce(text)
        }
        return true
    }

    /// ポインターの位置(舞台の座標)．ウィンドウの外なら nil
    private var pointer: StagePoint? {
        guard let window else { return nil }
        let mouse = window.mouseLocationOutsideOfEventStream, size = window.frame.size
        guard CGRect(origin: .zero, size: size).contains(mouse) else { return nil }
        let place = OnboardingStageGeometry(size)
        return StagePoint(place.area.x + mouse.x / place.unit, place.area.y + (size.height - mouse.y) / place.unit)
    }

    func hoverTheme(_ index: Int?) {
        guard hoveredTheme != index else { return }
        hoveredTheme = index
        updateStage()
    }
}

extension StageColor {
    init(_ color: NSColor) {
        guard let color = color.usingColorSpace(.sRGB) else {
            self.init(0.5, 0.5, 0.5)
            return
        }
        self.init(color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }
}

extension StageLook {
    /// 製品の候補ウィンドウの配色から
    init(_ theme: ResolvedTheme) {
        let color = { (color: NSColor) in StageColor(color) }
        var surface = color(theme.surface)
        // すりガラスのテーマは後ろが透けるので，見本では後ろの色を足しておく
        if theme.kind == .glass { surface.alpha = 1 }
        self.init(surface: surface, frame: color(theme.frame), line: color(theme.line), text: color(theme.text), detail: color(theme.textDetail),
                  selection: color(theme.selection), selectionText: color(theme.selectionText), isSquare: theme.kind == .platinum || theme.kind == .desk, isSerif: theme.kind == .washi)
    }
}
