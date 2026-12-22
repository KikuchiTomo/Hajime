import AppKit
import Combine
import HajimeApplication
import HajimeDomain
import os

/// 初期設定ウィザードの状態: 開いているページ，選んだ値，見本のコマ．
/// 「基本の設定」で選んだ値は章を終えるときにまとめて書き，機能の紹介の値は変えるたびに書く
@MainActor
final class OnboardingModel: ObservableObject {
    static let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "onboarding")

    let guide: OnboardingGuide
    /// 「視差効果を減らす」．見本を動かさず，場面を番号で選んで見せる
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
    @Published var showsContents = false {
        didSet { if showsContents != oldValue { play(showsContents ? .watch : playback.mode) } }
    }

    /// ウィンドウを閉じる処理
    var onEnd: () -> Void = {}
    private let store: any SettingsStoring
    private let progress: OnboardingProgress
    private let openSettings: (SettingsView.Page) -> Void
    private let input: OnboardingInputSource
    /// 日本語を打てないことの案内を見せたか
    private var hasShownInputGuide = false
    private var timer: Timer?

    init(guide: OnboardingGuide, store: any SettingsStoring, progress: OnboardingProgress, start: OnboardingWindowController.Start = .setup,
         reducesMotion: Bool, input: OnboardingInputSource, openSettings: @escaping (SettingsView.Page) -> Void) {
        self.guide = guide
        self.store = store
        self.progress = progress
        self.reducesMotion = reducesMotion
        self.openSettings = openSettings
        self.input = input
        settings = store.current
        seen = progress.seen
        let today = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        values = OnboardingValues(today: .init(year: today.year ?? 0, month: today.month ?? 0, day: today.day ?? 0))
        enter(start == .tour ? tourPage : 0)
    }

    // MARK: - ページ

    var page: OnboardingGuide.Page { guide.pages[pageIndex] }
    var chapterIndex: Int { guide.chapterIndex(ofPage: pageIndex) }
    var chapter: OnboardingGuide.Chapter { guide.chapters[chapterIndex] }
    /// 今の章のページの番号
    var chapterPages: Range<Int> { guide.pages(in: chapter) }
    private var isSetup: Bool { chapterIndex == 0 }

    /// 機能の紹介を開くページ．前に閉じたページがあれば，その続き
    private var tourPage: Int {
        let first = guide.chapters.first.map { guide.pages(in: $0).upperBound } ?? 0
        guard let last = progress.last.flatMap(guide.pageIndex), last >= first, guide.pages[last].kind != .end else { return first }
        return last
    }

    /// 「章をスキップ」で移る，次の章の最初のページ．基本の設定と最後の章では出さない
    var nextChapterPage: Int? {
        let next = chapterIndex + 1
        return !isSetup && next < guide.chapters.count ? guide.pages(in: guide.chapters[next]).lowerBound : nil
    }

    /// 基本の設定か機能の紹介の終わりのページか
    var endsHere: Bool { page.kind == .ready || page.kind == .end }

    var nextTitle: String {
        if endsHere { return guide.text("start") }
        return guide.text(pageIndex + 1 == chapterPages.upperBound ? "nextChapter" : "next")
    }

    func isSeen(_ index: Int) -> Bool { seen.contains(guide.pages[index].id) }

    func go(to index: Int) {
        guard guide.pages.indices.contains(index) else { return }
        // 基本の設定から機能の紹介へ移るときに，選んだ値を書く
        if isSetup, guide.chapterIndex(ofPage: index) > 0, !save() { return }
        enter(index)
        progress.visit(page.id, seen: seen)
    }

    func back() { go(to: pageIndex - 1) }

    func advance() {
        if endsHere { finish() } else { go(to: pageIndex + 1) }
    }

    /// 選んだ値を書いて閉じる
    func finish() {
        if save(), !guidesInput() { onEnd() }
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

    /// 「推奨設定で開始」: 基本の設定の項目に推奨の値を適用して閉じる
    func startWithRecommended() {
        values.chooseRecommended(guide)
        finish()
    }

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
        if showsContents { showsContents = false }
        play(.watch)
    }

    // MARK: - 設定の値

    func value(_ name: String) -> JSONValue? { values.current(name, in: settings) }

    /// 見本で使う値(既定がオフの機能は，触れるまで仮の値)
    func shown(_ name: String) -> JSONValue? { values.shown(name, on: page, in: settings) }

    /// 仮の値で見せているか
    var isAssumed: Bool { values.isAssumed(on: page, in: settings) }

    /// カスタムテーマを使っているあいだは，どのテーマも選んでいない
    func isChosen(_ option: String, of name: String) -> Bool {
        value(name) == .string(option) && !(name == "theme" && values.keepsCustomTheme(in: settings))
    }

    /// 値を選ぶ．基本の設定では章を終えるときに，ほかではすぐに書く
    func set(_ name: String, _ value: JSONValue) {
        guard name == "theme" || self.value(name) != value else { return }
        if isSetup {
            values.choose(name, value)
        } else {
            guard write({ OnboardingValues.write(value, to: name, in: &$0) }) else { return }
            values.touch(name)
        }
        play(playback.mode)
    }

    /// 設定の画面やシステム設定で変わった値を読み直す
    func reload() {
        inputState = input.state()
        guard settings != store.current else { return }
        settings = store.current
        if playback.mode != .trial { play(playback.mode) }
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

    /// 見方を選び，見本を初めから見せる
    func play(_ mode: OnboardingPlayback.Mode) {
        // 基本の設定で選んだ値はまだ書いていないので，書いてから試す
        let mode = mode == .trial && !save() ? .watch : mode
        let pace = OnboardingPlayer.Pace.tokens
        playback = OnboardingPlayback(frames: OnboardingPlayer(page: page, pace: pace).frames(shown), mode: mode, reducesMotion: reducesMotion,
                                      loopGap: DesignTokens.Motion.Onboarding.loopGap)
        playCount += 1
        schedule()
    }

    func showStill(_ number: Int) { playback.showStill(number) }

    /// 画面のキーを押した
    func acceptKey() {
        playback.accept()
        schedule()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func schedule() {
        stop()
        guard !showsContents, let delay = playback.delay else { return }
        timer = Timer.scheduledTimer(withTimeInterval: delay / 1000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playback.step()
                self?.schedule()
            }
        }
    }

    /// 舞台に出すウィンドウか絵
    func panel(for frame: OnboardingFrame) -> OnboardingPanel? {
        frame.panel.flatMap(OnboardingPanelBuilder(guide: guide, page: page, get: shown).panel)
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

    /// 受け取ったら true(ほかの部品と入力メソッドに渡さない)
    func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.type == .keyDown, modifiers == .command {
            // 入力メソッドはメニューバーを持たないので，よく使うキーをここで受ける
            switch event.charactersIgnoringModifiers {
            case "]": advance()
            case "[": back()
            case "w": onEnd()
            default: return false
            }
            return true
        }
        guard playback.mode == .keys, !showsContents else { return false }
        if playback.press(matching: { OnboardingKey.matches($0, event: event, single: usesSingleKey) }) {
            schedule()
            return true
        }
        guard event.type == .keyDown else { return false }
        // 違うキーで次のページに進んだり，押し続けた文字が鳴ったりしないようにする．ほかのボタンへ移る Tab と，押す Space，やめる Esc は通す
        switch OnboardingKey(rawValue: event.keyCode) {
        case .tab, .space: return false
        case .escape:
            play(.watch)
            return true
        default: return true
        }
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
