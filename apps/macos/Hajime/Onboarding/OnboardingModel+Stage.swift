import AppKit
import HajimeApplication
import HajimeDomain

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
    }

    /// 終わりの場面を見せる．見せる舞台が無ければ false
    func endStage() -> Bool {
        guard let stage, !reducesMotion, let window else { return false }
        if page.kind == .end {
            stage.perform { $0.farewell($1) }
            return true
        }
        guard page.kind == .ready else { return false }
        let place = OnboardingStageGeometry(window.frame.size)
        // 入力メニューは，メニューバーの右の，時計とコントロールセンターの左にある
        let target = StagePoint(place.area.maxX - 230 / place.unit, place.area.y + 12 / place.unit)
        stage.perform { $0.finish(target, $1) }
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

extension StageLook {
    /// 製品の候補ウィンドウの配色から
    init(_ theme: ResolvedTheme) {
        func color(_ color: NSColor) -> StageColor {
            guard let color = color.usingColorSpace(.sRGB) else { return StageColor(0.5, 0.5, 0.5) }
            return StageColor(color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
        }
        var surface = color(theme.surface)
        // すりガラスのテーマは後ろが透けるので，見本では後ろの色を足しておく
        if theme.kind == .glass { surface.alpha = 1 }
        self.init(surface: surface, frame: color(theme.frame), line: color(theme.line), text: color(theme.text), detail: color(theme.textDetail),
                  selection: color(theme.selection), selectionText: color(theme.selectionText), isSquare: theme.kind == .platinum || theme.kind == .desk, isSerif: theme.kind == .washi)
    }
}
