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

    var isCompleted: Bool { defaults.bool(forKey: Self.completedKey) }
    /// 見たページ
    var seen: Set<String> { Set(defaults.stringArray(forKey: Self.seenKey) ?? []) }
    /// 最後に開いていたページ
    var last: String? { defaults.string(forKey: Self.lastKey) }

    func complete() {
        defaults.set(true, forKey: Self.completedKey)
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
    func show(from start: Start = .setup) {
        let guide: OnboardingGuide
        do {
            guide = try OnboardingGuide.load().limited(to: "mac")
        } catch {
            // 埋め込んだデータが読めないのは作り方の誤り(テストで確かめている)．入力は使えるので，開かずに記録だけする
            logger.fault("初期設定のデータを読めませんでした: \(String(describing: error), privacy: .public)")
            return
        }
        model?.stop()
        let model = OnboardingModel(guide: guide, store: settings, progress: progress, start: start,
                                    reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, input: input, openSettings: openSettings, settingsPreview: settingsPreview)
        let window = window ?? Self.makeWindow(title: guide.text("windowTitle"))
        model.onEnd = { [weak window] in window?.close() }
        window.delegate = self
        window.contentView = Self.makeContent(model: model)
        self.window = window
        self.model = model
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
        model?.stop()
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
                return model.handle(event)
            }
            return isHandled ? nil : event
        }
    }

    /// ウィンドウの中身．ウィンドウの大きさは変えない(画面の中身の大きさに合わせてウィンドウが伸びないようにする)
    static func makeContent(model: OnboardingModel) -> NSView {
        let hosting = NSHostingView(rootView: OnboardingView(model: model))
        hosting.sizingOptions = []
        return OnboardingFittedView(hosting)
    }

    /// 初期設定のウィンドウを作る．書き出し(デバッグビルド)でも同じウィンドウを使う
    static func makeWindow(title: String) -> NSWindow {
        let window = OnboardingWindow(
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

/// 初期設定のウィンドウ．見本の中の部品は見せるだけなので，Tab で移るときは飛ばして，次のボタンへ移る
private final class OnboardingWindow: NSWindow {
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard var view = responder as? NSView, ScaledHost.contains(view) else { return super.makeFirstResponder(responder) }
        let goesBack = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        var passed: Set<ObjectIdentifier> = []
        while ScaledHost.contains(view) {
            guard passed.insert(ObjectIdentifier(view)).inserted, let next = goesBack ? view.previousValidKeyView : view.nextValidKeyView else { return false }
            view = next
        }
        return super.makeFirstResponder(view)
    }
}

/// ウィザードの中身を，元の大きさのまま並べ，ウィンドウの大きさに合わせて縮めて見せる．
/// 座標ごと縮めるので，押す場所と，読み上げに伝わる部品の場所も，見えている場所と同じになる
private final class OnboardingFittedView: NSView {
    init(_ content: NSView) {
        super.init(frame: NSRect(origin: .zero, size: OnboardingView.size))
        autoresizesSubviews = false
        content.frame = bounds
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if size.width > 0, size.height > 0 { setBoundsSize(OnboardingView.size) }
    }
}
