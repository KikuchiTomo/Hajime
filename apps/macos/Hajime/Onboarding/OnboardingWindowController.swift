import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

/// ウィザードをどこまで進めたかの記録(利用者ごとの UserDefaults)．ページの名前だけを残し，選んだ値や打った文字は残さない
struct OnboardingProgress {
    /// 済んだかどうかを記録するキー
    static let completedKey = "onboardingCompleted"
    private static let seenKey = "onboardingSeenPages"
    private static let lastKey = "onboardingLastPage"

    let defaults: UserDefaults
    /// 済んだかどうかを記録するキーの，この入れ方での名前(アプリを消して入れ直すと変わる)
    private let installedKey: String

    init(defaults: UserDefaults, installID: String? = OnboardingProgress.writtenInstallID()) {
        self.defaults = defaults
        installedKey = InstallMark.name(for: Self.completedKey, written: installID)
    }

    /// 初めて入れたときにパッケージが書いた番号(tools/macos/pkg/preinstall)．サンドボックスの中からも読める場所に置く
    static func writtenInstallID() -> String? {
        try? String(contentsOfFile: "/Library/Application Support/\(AppIdentity.bundleIdentifier)/install-id", encoding: .utf8)
    }

    var isCompleted: Bool { defaults.bool(forKey: installedKey) }
    /// 見たページ
    var seen: Set<String> { Set(defaults.stringArray(forKey: Self.seenKey) ?? []) }
    /// 最後に開いていたページ
    var last: String? { defaults.string(forKey: Self.lastKey) }

    func complete() {
        defaults.set(true, forKey: Self.completedKey)
        defaults.set(true, forKey: installedKey)
    }

    func visit(_ page: String, seen: Set<String>) {
        defaults.set(seen.sorted(), forKey: Self.seenKey)
        defaults.set(page, forKey: Self.lastKey)
    }
}

/// 初期設定ウィザードのウィンドウ(基本の設定と機能の紹介)．まだ済んでいなければ起動したときに 1 回だけ開き，
/// 設定の画面の「情報」と入力メニューからも開き直せる
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    /// どこから始めるか
    enum Start {
        /// 基本の設定の最初のページ
        case setup
        /// 機能の紹介の，前に閉じたページ
        case tour
    }

    private let settings: any SettingsStoring
    private let progress: OnboardingProgress
    private let input: OnboardingInputSource
    private let openSettings: (SettingsView.Page) -> Void
    private let settingsPreview: (SettingsView.Page) -> NSView
    private var window: NSWindow?
    private var model: OnboardingModel?
    private var keyMonitor: Any?
    private let logger = OnboardingModel.logger

    init(settings: any SettingsStoring, defaults: UserDefaults = .standard, input: OnboardingInputSource, openSettings: @escaping (SettingsView.Page) -> Void,
         settingsPreview: @escaping (SettingsView.Page) -> NSView) {
        self.settings = settings
        self.input = input
        self.openSettings = openSettings
        self.settingsPreview = settingsPreview
        progress = OnboardingProgress(defaults: defaults)
        super.init()
        // 画面の大きさか，Dock の場所と大きさが変わった
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model != nil, let window = self.window else { return }
                self.fit(window)
            }
        }
    }

    /// まだ済んでいなければ開く
    func showIfNeeded() {
        guard !progress.isCompleted else { return }
        show()
    }

    /// 開く．開くたびに今の設定から作り直す(前に開いたときの，書いていない選択は残さない)
    /// - Parameter usesStage: 光の面の舞台で見せるか．GPU の準備ができなかったときだけ false で開き直す
    func show(from start: Start = .setup, usesStage: Bool = true) {
        let guide: OnboardingGuide
        do {
            guide = try OnboardingGuide.load().limited(to: "mac")
        } catch {
            // 埋め込んだデータが読めないのは作り方の誤り(テストで確かめている)．入力は使えるので，開かずに記録だけする
            logger.fault("初期設定のデータを読めませんでした: \(String(describing: error), privacy: .public)")
            return
        }
        model?.close()
        let model = OnboardingModel(guide: guide, store: settings, progress: progress, start: start,
                                    reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, input: input, openSettings: openSettings, settingsPreview: settingsPreview)
        // 光の面の舞台は，枠の無い画面いっぱいのウィンドウに置く．使えないときは，今までのウィンドウで見せる
        let stage = usesStage ? model.useStage() : nil
        if let window, (window is OnboardingStageWindow) != (stage != nil) {
            window.close()
            self.window = nil
        }
        let window = window ?? Self.makeWindow(title: guide.text("windowTitle"), isStage: stage != nil)
        model.onEnd = { [weak window] in window?.close() }
        model.onStageFailure = { [weak self] in self?.show(from: start, usesStage: false) }
        window.delegate = self
        window.contentView = stage.map { Self.makeStage(model: model, renderer: $0) } ?? Self.makeContent(model: model)
        self.window = window
        self.model = model
        model.window = window
        fit(window, opening: true)
        watchKeys()
        ForegroundWindow.present(window)
    }

    /// 右上の「閉じる」でも，日本語を打てない人には一度だけ案内する
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        model?.guidesInput() != true
    }

    /// 閉じた．どう閉じても済んだことにし，次からは自動では開かない
    func windowWillClose(_ notification: Notification) {
        progress.complete()
        model?.close()
        model = nil
        window?.contentView = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// 設定の画面で変えて戻ってきたときに，今の値を見せる
    func windowDidBecomeKey(_ notification: Notification) {
        model?.reload()
    }

    /// 別の画面に移った．動かしている途中かもしれないので，大きさだけを合わせる
    func windowDidChangeScreen(_ notification: Notification) {
        guard model != nil, let window else { return }
        fit(window, moves: false)
    }

    /// 画面の使える範囲(メニューバーと Dock を除いた所)に入り切らないときだけ，全体を同じ割合で縮め，はみ出していれば中へ動かす．
    /// 入る画面では，大きさも位置も変えない(Windows の wizard/placement.rs と同じ決まり)
    private func fit(_ window: NSWindow, opening: Bool = false, moves: Bool = true) {
        if window is OnboardingStageWindow {
            // 舞台は，メニューバーと Dock の後ろまで広げる(どちらも舞台の手前に見える)
            if let screen = window.screen ?? NSScreen.main, window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
            return
        }
        guard let area = (window.screen ?? NSScreen.main)?.visibleFrame, area.width > 0, area.height > 0 else { return }
        let natural = OnboardingView.size
        let scale = min(1, area.width / natural.width, area.height / natural.height)
        let height = (natural.height * scale).rounded(.down)
        let size = CGSize(width: (height * natural.width / natural.height).rounded(.down), height: height)
        var frame = window.frame
        if frame.size != size {
            frame = CGRect(origin: CGPoint(x: frame.minX, y: frame.maxY - size.height), size: size)
            if opening { frame.origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded()) }
        }
        if moves {
            frame.origin.x = max(area.minX, min(frame.minX, area.maxX - size.width))
            frame.origin.y = max(area.minY, min(frame.minY, area.maxY - size.height))
        }
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    /// ⌘ と組み合わせるキー(前後のページ・閉じる)を受け取る
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isHandled = MainActor.assumeIsolated {
                guard let self, let model = self.model, event.window === self.window else { return false }
                // Tab で移ったあと，見本の中にいれば，その先のボタンまで進める
                if event.specialKey == .tab || event.specialKey == .backTab {
                    let goesBack = event.modifierFlags.contains(.shift)
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.leaveSample(goesBack: goesBack) } }
                }
                return model.handle(event)
            }
            return isHandled ? nil : event
        }
    }

    /// 見本の中の部品は見せるだけなので，キーボードの選択が見本の中にあれば，見本を出るまで次へ(goesBack なら前へ)進める
    private func leaveSample(goesBack: Bool) {
        guard let window else { return }
        var passed: Set<ObjectIdentifier> = []
        while let view = window.firstResponder as? NSView, view !== window.contentView, ScaledHost.isSample(view), passed.insert(ObjectIdentifier(view)).inserted {
            if goesBack { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
        }
    }

    /// ウィンドウの中身．ウィンドウの大きさは変えない(画面の中身の大きさに合わせてウィンドウが伸びないようにする)
    static func makeContent(model: OnboardingModel) -> NSView {
        let hosting = NSHostingView(rootView: OnboardingFittedView(model: model))
        hosting.sizingOptions = []
        return hosting
    }

    /// 舞台と，その上のボタン
    static func makeStage(model: OnboardingModel, renderer: OnboardingStageRenderer) -> NSView {
        let hosting = NSHostingView(rootView: OnboardingStageScreen(model: model, renderer: renderer))
        hosting.sizingOptions = []
        return hosting
    }

    /// 初期設定のウィンドウを作る．書き出し(デバッグビルド)でも同じウィンドウを使う
    static func makeWindow(title: String, isStage: Bool = false) -> NSWindow {
        if isStage {
            let window = OnboardingStageWindow(contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
            window.title = title
            // 窓のまわりの暗い舞台は，後ろのデスクトップが透ける(濃さは舞台が決める)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isMovable = false
            // 舞台は明るさの設定によらず同じ色なので，その上の部品も明るい外観にそろえる
            window.appearance = NSAppearance(named: .aqua)
            ForegroundWindow.configure(window)
            return window
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        ForegroundWindow.configure(window)
        window.center()
        return window
    }
}

/// ウィザードの中身を，元の大きさのまま並べ，ウィンドウの大きさに合わせて縮めて見せる．
/// SwiftUI の中で縮めるので，押す場所と，読み上げに伝わる部品の場所も，見えている場所と同じになる
private struct OnboardingFittedView: View {
    let model: OnboardingModel

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / OnboardingView.size.width
            // 入る画面では縮める処理を通さず，描いた色のまま出す
            if scale < 1 { content.scaleEffect(scale, anchor: .topLeading) } else { content }
        }
        .ignoresSafeArea()
    }

    private var content: some View {
        OnboardingView(model: model).frame(width: OnboardingView.size.width, height: OnboardingView.size.height)
    }
}
