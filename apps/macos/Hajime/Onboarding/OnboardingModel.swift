import AppKit
import Combine
import HajimeApplication
import HajimeDomain
import HajimePersistence
import os

/// 初期設定ウィザードの状態: 開いているページ，選んだ値，見本のコマ．
/// 「基本の設定」で選んだ値は章を終えるときにまとめて書き，機能の紹介の値は変えるたびに書く
@MainActor
final class OnboardingModel: ObservableObject {
    static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "onboarding")

    let guide: OnboardingGuide
    /// 「視差効果を減らす」．見本を動かさず，いちばん分かる場面で止めて見せる
    let reducesMotion: Bool
    @Published private(set) var pageIndex = 0
    @Published private(set) var settings: HajimeDomain.Settings
    @Published private(set) var values: OnboardingValues
    @Published private(set) var playback = OnboardingPlayback(frames: [], mode: .watch, reducesMotion: true, loopGap: 0)
    /// 見本を始めた回数．描く側は，番号が変わったらウィンドウを作り直す(前の見本で広がったウィンドウの幅を引き継がない)
    @Published private(set) var playCount = 0
    @Published private(set) var seen: Set<String>
    /// 書けなかったときに，足元に知らせる
    @Published private(set) var saveFailed = false
    /// OS の入力ソースに Hajime IME があるか
    @Published private(set) var inputState = OnboardingInputSource.State.unknown
    /// システム設定を開けなかった
    @Published private(set) var inputFailed = false
    @Published var showsDetails = false
    /// 光の面の舞台．使えないとき(書体が読めない・「コントラストを上げる」)は nil にして，今までの画面で見せる
    private(set) var stage: OnboardingStageRenderer?
    /// 舞台が今見せているページ
    @Published private(set) var stageStatus = OnboardingStageRenderer.Status()
    /// ポインターを載せているテーマの帯と，章の札
    @Published var hoveredTheme: Int?
    var hoveredChapter: Int?
    /// 前に閉じたか，一覧に戻る前に見ていた，機能の紹介のページ
    @Published private(set) var resumePage: Int?
    /// 実演のコマごとの構図(ウィンドウか絵の出るページだけ)
    var demoCameras: [StageCamera] = []
    /// 構図を決め直した回数(途中で替わったら，前の測りかけをやめる)と，前に測ったウィンドウ
    var demoPlan = 0
    var demoWindow: (key: DemoWindow, shot: StageCamera.Shot)?
    /// 実演の文の幅を測る，メインスレッド用の書体
    let demoMeasure = OnboardingStageRenderer.faces().map { StageLineMeasure(faces: $0) { Double($0.size(withAttributes: [.font: NSFont.systemFont(ofSize: StageLine.size)]).width) } }
    let demoWindows = OnboardingWindowsView()
    /// 舞台を置いたウィンドウ
    weak var window: NSWindow?
    /// ウィンドウを閉じる処理
    var onEnd: () -> Void = {}
    /// 舞台を出せなかった．今までの画面で開き直す
    var onStageFailure: () -> Void = {}
    private let store: any SettingsStoring
    private let progress: OnboardingProgress
    private let openSettings: (SettingsView.Page) -> Void
    private let settingsPreview: (SettingsView.Page) -> NSView
    private let input: OnboardingInputSource
    /// 日本語を打てないことの案内を見せたか
    private var hasShownInputGuide = false
    private var timer: Timer?

    init(guide: OnboardingGuide, store: any SettingsStoring, progress: OnboardingProgress, start: OnboardingWindowController.Start = .setup,
         reducesMotion: Bool, input: OnboardingInputSource, openSettings: @escaping (SettingsView.Page) -> Void,
         settingsPreview: @escaping (SettingsView.Page) -> NSView) {
        self.guide = guide
        self.store = store
        self.progress = progress
        self.reducesMotion = reducesMotion
        self.openSettings = openSettings
        self.input = input
        self.settingsPreview = settingsPreview
        settings = store.current
        seen = progress.seen
        let today = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        values = OnboardingValues(today: .init(year: today.year ?? 0, month: today.month ?? 0, day: today.day ?? 0))
        resumePage = closedPage
        enter(start == .tour ? tourPage : 0)
    }

    // MARK: - ページ

    var page: OnboardingGuide.Page { guide.pages[pageIndex] }
    var chapterIndex: Int { guide.chapterIndex(ofPage: pageIndex) }
    var chapter: OnboardingGuide.Chapter { guide.chapters[chapterIndex] }
    /// 今の章のページの番号
    var chapterPages: Range<Int> { guide.pages(in: chapter) }
    private var isSetup: Bool { chapterIndex == 0 }

    /// 機能の紹介を開くページ(章の一覧)
    private var tourPage: Int { guide.contentsPage ?? guide.chapters.first.map { guide.pages(in: $0).upperBound } ?? 0 }

    /// 前に閉じた，機能の紹介のページ(終わりのページは除く)
    private var closedPage: Int? {
        let first = guide.chapters.first.map { guide.pages(in: $0).upperBound } ?? 0
        return progress.last.flatMap(guide.pageIndex).flatMap { $0 >= first && guide.pages[$0].kind != .end ? $0 : nil }
    }

    /// 主なボタンの名前．最後のページのほかは，いつも次のページへ進む
    var nextTitle: String {
        switch page.kind {
        case .end: guide.text("start")
        case .ready where stage != nil: guide.text("seeTour")
        case .contents: guide.text("fromFirst")
        default: guide.text("next")
        }
    }

    /// 控えめなボタンの名前．選んだ値を書いて閉じる
    var closeTitle: String { guide.text(page.kind == .ready ? "start" : isSetup && page.kind != .contents ? "later" : "finish") }

    func isSeen(_ index: Int) -> Bool { seen.contains(guide.pages[index].id) }

    func go(to index: Int) {
        guard guide.pages.indices.contains(index) else { return }
        // 基本の設定から機能の紹介へ移るときに，選んだ値を書く
        if isSetup, guide.chapterIndex(ofPage: index) > 0 || guide.pages[index].kind == .contents, !save() { return }
        enter(index)
        progress.visit(page.id, seen: seen)
    }

    func back() { go(to: pageIndex - 1) }

    /// 章の一覧へ戻る．見ていたページは，「続きから見る」で開ける
    func showContents() {
        guard let contents = guide.contentsPage else { return }
        resumePage = pageIndex
        go(to: contents)
    }

    func advance() {
        if page.kind == .end { finish() } else { go(to: pageIndex + 1) }
    }

    /// 選んだ値を書いて閉じる．基本の設定か機能の紹介を終えたときは，舞台の終わりの場面を見せてから閉じる
    func finish() {
        if save(), !guidesInput(), !endStage() { onEnd() }
    }

    /// 舞台を使う．ウィンドウを作るときに 1 度だけ呼ぶ
    func useStage() -> OnboardingStageRenderer? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { return nil }
        stage = OnboardingStageRenderer(isCalm: reducesMotion, isSheer: !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) { [weak self] status in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.showStage(status) } }
        }
        startStage()
        return stage
    }

    private func showStage(_ status: OnboardingStageRenderer.Status) {
        guard stage != nil else { return }
        guard !status.isBroken else { return onStageFailure() }
        stageStatus = status
        if status.phase == .closed { onEnd() }
        // 案内だけになったら，押すのも打つのも，後ろのアプリに返す
        if status.showsHintOnly, window?.ignoresMouseEvents == false {
            window?.ignoresMouseEvents = true
            NSApp.deactivate()
        }
    }

    /// 日本語をまだ打てない人が終えようとしたら，一度だけ，基本の設定の最後のページの案内を見せる．見せたら true
    func guidesInput() -> Bool {
        inputState = input.state()
        guard !hasShownInputGuide, inputState == .missing, let ready = guide.pages.firstIndex(where: { $0.kind == .ready }) else { return false }
        go(to: ready)
        return page.kind == .ready
    }

    /// 入力ソースを足すシステム設定を開く．戻ってきたら，足されたかを確かめ直す(reload)
    func addInput() { inputFailed = !input.openSettings() }

    private func enter(_ index: Int) {
        pageIndex = index
        seen.insert(page.id)
        showsDetails = false
        saveFailed = false
        if page.kind == .ready {
            inputState = input.state()
            inputFailed = false
            if inputState == .missing { hasShownInputGuide = true }
        }
        hoveredTheme = nil
        hoveredChapter = nil
        play()
        moveStage()
    }

    // MARK: - 設定の値

    func value(_ name: String) -> JSONValue? { values.current(name, in: settings) }

    /// 見本で使う値(既定がオフの機能は，触れるまで仮の値)
    func shown(_ name: String) -> JSONValue? {
        guard name.hasPrefix(OnboardingPlayer.templatePrefix) else { return values.shown(name, on: page, in: settings) }
        // 単語と変換マクロの書式を，今の日付と時刻にする
        let now = SystemCalendar(clock: Date.init).now()
        return .string(TextTemplate.expand(String(name.dropFirst(OnboardingPlayer.templatePrefix.count)), values: .init(now: now)))
    }

    /// カスタムテーマを使っているあいだは，どのテーマも選んでいない
    func isChosen(_ option: String, of name: String) -> Bool {
        value(name).map(OnboardingPlayer.keyText) == option && !(name == "theme" && values.keepsCustomTheme(in: settings))
    }

    /// 値を選ぶ．基本の設定では章を終えるときに，ほかではすぐに書く
    /// 選択肢(スイッチの項目なら "true" か "false")を選ぶ
    func choose(_ option: String, of name: String) {
        set(name, guide.settings[name]?.kind == .toggle ? .bool(option == "true") : .string(option))
    }

    func set(_ name: String, _ value: JSONValue) {
        guard name == "theme" || self.value(name) != value else { return }
        if isSetup {
            values.choose(name, value)
        } else {
            guard write({ OnboardingValues.write(value, to: name, in: &$0) }) else { return }
            values.touch(name)
        }
        play()
        updateStage()
    }

    /// 設定の画面やシステム設定で変わった値を読み直す
    func reload() {
        inputState = input.state()
        guard settings != store.current else { return }
        settings = store.current
        play()
        updateStage()
    }

    /// 基本の設定で選んだ値をまとめて書く
    private func save() -> Bool {
        guard values.hasPending else { return true }
        guard write({ self.values.apply(to: &$0) }) else { return false }
        values.saved()
        return true
    }

    private func write(_ change: (inout HajimeDomain.Settings) -> Void) -> Bool {
        do {
            try store.update(change)
            saveFailed = false
        } catch {
            Self.logger.error("初期設定を保存できませんでした: \(String(describing: error), privacy: .public)")
            saveFailed = true
        }
        settings = store.current
        return !saveFailed
    }

    /// 設定の画面のページ(places の名前)を開く
    func edit(_ place: String) {
        guard let page = SettingsView.Page(place: place) else {
            Self.logger.error("設定の画面に無いページです: \(place, privacy: .public)")
            return
        }
        openSettings(page)
    }

    // MARK: - 見本

    /// 見本を初めから見せる
    func play() {
        playback = OnboardingPlayback(frames: OnboardingPlayer(page: page, pace: .tokens).frames(shown), mode: .watch, reducesMotion: reducesMotion,
                                      loopGap: DesignTokens.Motion.Onboarding.loopGap)
        playCount += 1
        planDemo()
        showDemo(restarts: true)
        schedule()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// ウィンドウを閉じた
    func close() {
        stop()
        stage?.stop()
        stage = nil
    }

    private func schedule() {
        stop()
        guard let delay = playback.delay else { return }
        timer = Timer.scheduledTimer(withTimeInterval: delay / 1000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playback.step()
                self?.showDemo()
                self?.schedule()
            }
        }
    }

    /// 舞台に出すウィンドウか絵
    func panel(for frame: OnboardingFrame) -> OnboardingPanel? {
        frame.panel.flatMap(OnboardingPanelBuilder(guide: guide, page: page, get: shown).panel)
    }

    /// 舞台に出す，設定の画面の見本(place は places の名前)．同期のページは，設定の写しでなく同期そのものにつながるので出さない
    func preview(ofPlace place: String) -> NSView? {
        SettingsView.Page(place: place).flatMap { $0 == .sync ? nil : settingsPreview($0) }
    }

    /// 候補のウィンドウのテーマ
    var theme: ThemeChoice {
        if values.keepsCustomTheme(in: settings) { return ThemeChoice(settings) }
        guard case .string(let name)? = shown("theme") else { return ThemeChoice(settings) }
        return ThemeChoice(ThemePreference(rawValue: name) ?? .automatic)
    }

    /// 入力モードを 1 つのキーで切り替えるか
    var usesSingleKey: Bool { shown(OnboardingValues.modeSwitch) == .string(ModeSwitchStyle.single.rawValue) }

    func number(_ name: String) -> CGFloat? {
        guard case .number(let value)? = shown(name) else { return nil }
        return CGFloat(value)
    }

    // MARK: - キー

    /// ⌘W．ウィンドウの「閉じる」と同じに終える(舞台では右上の × と同じく，選んだ値を保存してから)
    private func closeByKey() {
        if stage != nil {
            finish()
        } else if !guidesInput() {
            onEnd()
        }
    }

    /// 入力メソッドはメニューバーを持たないので，よく使うキーをここで受ける．受け取ったら true
    func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return hurryStage() }
        switch event.charactersIgnoringModifiers {
        case "]": advance()
        case "[": back()
        case "w": closeByKey()
        default: return false
        }
        return true
    }
}

extension OnboardingPlayer.Pace {
    static var tokens: OnboardingPlayer.Pace {
        typealias Motion = DesignTokens.Motion.Onboarding
        return .init(keystroke: Motion.keystroke, press: Motion.keyPress, hold: Motion.hold, lead: Motion.directLead, meter: Motion.meterMinimum)
    }
}

extension SettingsView.Page {
    /// pages.json の places の名前(ページの case の名前)から
    init?(place: String) {
        guard let page = Self.allCases.first(where: { String(describing: $0) == place }) else { return nil }
        self = page
    }
}
