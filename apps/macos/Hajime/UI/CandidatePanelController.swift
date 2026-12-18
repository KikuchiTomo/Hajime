import AppKit
import HajimeApplication
import HajimeDomain

/// 候補ウィンドウ(一覧と分岐図)を出し入れする．ウィンドウはアプリ全体で 1 つだけ使い回す．
@MainActor
final class CandidatePanelController {
    private let window: NSPanel
    private let view = CandidateView()
    private let branchView = BranchView()
    private let backdrop = GlassBackdrop()
    /// 語の意味の吹き出し(候補のウィンドウの子のウィンドウ)
    private let bubble = MeaningBubbleController()
    private var fadeTimer: Timer?
    private var lastAnnounced: String?
    /// ウィンドウを出しているか(出していれば，置く場所が決まるまで前の場所で中身を変える．ClientActionPresenter)
    var isVisible: Bool { window.isVisible }
    /// 前に出した一覧と分岐図．あとから届いた候補で中身だけが変わったか(選んでいるものは同じか)を見分ける
    private var shownList: CandidatePanel?
    private var shownLattice: LatticePanel?
    /// ウィンドウを入力位置の上と下のどちらに置いているか．出しているあいだは同じ側に保ち，隠したら決め直す
    private var side: PanelPlacement.Side?
    /// ウィンドウを出していれば，入力位置の上と下のどちらに置いているか(予測のウィンドウを，候補のウィンドウに重ねずに置くのに使う)
    var placedSide: PanelPlacement.Side? { window.isVisible ? side : nil }
    /// 出している候補のウィンドウと語の意味の吹き出しの長方形(画面の座標)．読みのウィンドウを重ねずに置くのに使う
    var frames: [NSRect] { (window.isVisible ? [window.frame] : []) + [bubble.frame].compactMap { $0 } }
    /// 候補を選んでいるときに置いたウィンドウ．続けて選んでいるあいだは，候補が並び始める辺をこのウィンドウから動かさない
    private var held: PanelPlacement.Placement?
    /// ウィンドウの枠線を動かしている途中か
    private var isAnimatingFrame = false
    /// 分岐図の枝が小さくなったときに，大きいほうの大きさと位置を保つ覚え書き(R-17)．時計は表示の側だけで持ち，キーの処理は待たせない
    private var shrinkHold = BranchShrinkHold()
    private var shrinkTimer: Timer?
    /// 保つ秒数(設定の branchShrinkDelay)と，分岐図を最後に置いた入力位置
    private var shrinkDelay = 0.0
    private var latticeCaret = NSRect.zero
    /// 出している分岐図の変換の番号(LatticePanel.conversionID)
    private var shownConversion: UInt32 = 0

    /// 候補をマウスで押したときに知らせる先．押した対象(PointerTarget)を渡す
    var onChoose: ((PointerTarget) -> Void)? {
        didSet {
            view.onChoose = onChoose
            branchView.onChoose = onChoose
        }
    }

    init() {
        window = FloatingPanel.make(contentView: view)
        // 候補を押して選べるようにする．ウィンドウは前に出ない(フォーカスを入力先のアプリから移さない)
        window.ignoresMouseEvents = false
    }

    func show(_ panel: CandidatePanel, caret: NSRect, theme: ThemeChoice, fontSize: Double, keys: Keymap, showsHints: Bool) {
        resetShrink()
        view.keys = keys
        view.showsHints = showsHints
        view.theme = ResolvedTheme.resolve(theme)
        view.fontSize = CGFloat(fontSize)
        view.maximumWidth = Self.maximumWidth(caret: caret, grid: panel.columnLength != nil)
        // 選んでいる候補が同じまま中身が変わったときは，あとから届いた候補なので重ねて変える(選び直しはすぐ見せる)
        let arrived = shownList.map { $0 != panel && $0.selectedEntry == panel.selectedEntry && $0.focus == panel.focus } ?? false
        shownList = panel
        shownLattice = nil
        view.panel = panel
        // 打っているあいだの候補(どれも選んでいない一覧)は打つたびに中身が変わるので，枠線を動かさずにすぐ変える．
        // ウィンドウは入力位置に寄せて置き直す
        let choosing = panel.selectedEntry != nil
        let frame = present(view, size: view.fittingSize(for: panel), caret: caret, theme: view.theme, crossfades: arrived, animatesFrame: choosing, holdsEdges: choosing)
        // 語の意味は，候補の右に出す設定ならウィンドウの外の吹き出しに出す(候補のウィンドウの大きさは意味の有無で変えない)
        if panel.meaningPlacement == .side, let note = panel.homophone, let row = view.selectedRowRect(size: frame.size) {
            bubble.show(note, others: note.others, theme: view.theme, row: Self.screenRect(row, in: frame), anchor: frame,
                        obstacles: view.bubbleObstacles(size: frame.size).map { Self.screenRect($0, in: frame) } + [Self.caretLine(caret)],
                        screen: FloatingPanel.visibleFrame(for: caret), parent: window)
        } else {
            bubble.hide()
        }
        announceSelection(panel)
    }

    func showLattice(_ panel: LatticePanel, caret: NSRect, theme: ThemeChoice, fontSize: Double, keys: Keymap, showsHints: Bool, shrinkDelay: Double) {
        branchView.keys = keys
        branchView.showsHints = showsHints
        branchView.theme = ResolvedTheme.resolve(theme)
        branchView.fontSize = CGFloat(fontSize)
        branchView.maximumWidth = Self.maximumWidth(caret: caret)
        shownLattice = panel
        shownList = nil
        branchView.panel = panel
        // 分岐図は，大きくなる変化も，キーで起きる中身の変化(候補・文節を移る，枝の反転，幹の送り)も，あとから届いた中身も，その瞬間に差し替える
        // (文字の位置が変わる変化を動かすと，読めない時間ができる)．小さくなる分だけは，操作が止まって設定の秒数が過ぎるまで
        // 大きいほうの大きさと位置を保ち，そのあと動かす(R-17)
        self.shrinkDelay = shrinkDelay
        latticeCaret = caret
        // 変換を始め直したとき(LatticePanel.conversionID が変わったとき)は，窓を出したままでも保った大きさを待たずに捨てる．
        // 数えていないエンジン(0)では番号で捨てない
        if panel.conversionID != shownConversion { resetShrink() }
        shownConversion = panel.conversionID
        shrinkHold.touch(at: Self.now)
        presentLattice(panel)
        // 分岐図の語の意味は，選んでいる候補の先の枝としてウィンドウの中に描く(BranchView)．吹き出しは一覧だけで使う
        bubble.hide()
        if let focused = panel.columns.first(where: \.isFocused) {
            // コマンドの候補を選んでいれば，その名前を「コマンド」と続けて読む(幹の文字には印が付いている)
            let command = focused.selectedAlternative.flatMap { index in
                focused.alternativeCommands.indices.contains(index) && focused.alternativeCommands[index] != nil ? focused.alternatives[index] : nil
            }
            let named = command.map(UIStrings.Candidate.commandAnnouncement) ?? focused.text
            // ユーザー辞書の語のコメントがあれば続けて読む(タグを押すとコメントを入れられる)
            let comment = focused.selectedAlternative.flatMap(focused.comment(at:))
            let text = comment.map { UIStrings.Candidate.commentAnnouncement(named, comment: $0) } ?? named
            announce(focused.homophone.map { "\(text)、\($0.text)" } ?? text)
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// 分岐図を置く．小さくなる分を保つ大きさと位置を決めてから，ウィンドウの大きさを決める
    private func presentLattice(_ panel: LatticePanel) {
        let now = Self.now
        let floor = shrinkHold.floor(
            natural: branchView.naturalExtent(for: panel), now: now, delay: shrinkDelay,
            duration: DesignTokens.Motion.BranchMap.shrink / 1000,
            curve: CubicBezier(x1: DesignTokens.Motion.BranchMap.shrinkEaseX1, y1: DesignTokens.Motion.BranchMap.shrinkEaseY1,
                               x2: DesignTokens.Motion.BranchMap.shrinkEaseX2, y2: DesignTokens.Motion.BranchMap.shrinkEaseY2),
            animates: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        branchView.shrinkFloor = floor
        present(branchView, size: branchView.fittingSize(for: panel), caret: latticeCaret, theme: branchView.theme, animatesFrame: false, holdsEdges: true)
        scheduleShrink(now: now)
    }

    /// 縮め始める時刻まで待つか，動いている途中なら毎フレーム，分岐図を置き直す
    private func scheduleShrink(now: Double) {
        shrinkTimer?.invalidate()
        shrinkTimer = nil
        switch shrinkHold.wake(at: now, delay: shrinkDelay) {
        case .none:
            return
        case .after(let seconds):
            shrinkTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.stepShrink() }
            }
        case .frame:
            shrinkTimer = Timer.scheduledTimer(withTimeInterval: Self.frameInterval, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.stepShrink() }
            }
        }
    }

    private func stepShrink() {
        shrinkTimer = nil
        guard window.isVisible, let panel = shownLattice else { return }
        presentLattice(panel)
    }

    /// 保っている大きさと動きを捨てる(変換を始め直したとき・確定したとき・窓を閉じたとき)
    private func resetShrink() {
        shownConversion = 0
        shrinkTimer?.invalidate()
        shrinkTimer = nil
        shrinkHold.reset()
        branchView.shrinkFloor = BranchExtent(width: 0, height: 0, top: 0)
    }

    /// 候補のウィンドウの中の rect(上下が反転した view の座標)を，枠 frame のウィンドウの画面の座標にする
    private static func screenRect(_ rect: NSRect, in frame: NSRect) -> NSRect {
        NSRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 入力中の文字の行(画面の幅いっぱい)．吹き出しはこれを覆わない
    private static func caretLine(_ caret: NSRect) -> NSRect {
        let screen = FloatingPanel.visibleFrame(for: caret)
        return NSRect(x: screen.minX, y: caret.minY, width: screen.width, height: max(caret.height, 1))
    }

    /// ウィンドウの幅の上限．トークンの上限(候補を表に広げていれば表の上限)と，入力位置がある画面の幅(左右に余白を空ける)の狭い方
    private static func maximumWidth(caret: NSRect, grid: Bool = false) -> CGFloat {
        let screen = FloatingPanel.visibleFrame(for: caret).width - DesignTokens.Size.Candidate.screenMargin * 2
        return min(grid ? DesignTokens.Size.Candidate.gridMaxWidth : DesignTokens.Size.Candidate.maxWidth, screen)
    }

    /// glass はすりガラスの背景(GlassBackdrop)の上に中身を重ね，ウィンドウの影を付ける．
    /// 出ているウィンドウの大きさが変わるときは枠線を滑らかに動かし(候補が増えた・文節を移った)，crossfades ならあとから届いた中身を重ねて変える．
    /// 「視差効果を減らす」が有効なら，大きさはすぐ変え，重ね変わりだけにする(Apple のヒューマンインターフェイスガイドラインの動きの決まり)．
    /// holdsEdges なら，前も選んでいたときに置いたウィンドウから候補が並び始める辺(上と左)を動かさない(PanelPlacement.place)
    /// 返すのはウィンドウの新しい枠(動かしている途中でも，動き終えたときの枠)
    @discardableResult
    private func present(_ content: NSView, size: NSSize, caret: NSRect, theme: ResolvedTheme, crossfades: Bool = false, animatesFrame: Bool = true,
                         holdsEdges: Bool) -> NSRect {
        let glass = theme.isRounded
        backdrop.cornerRadius = theme.cornerRadius
        // 一覧と分岐図を切り替えたときも，ウィンドウが出たままなら同じ側に置く
        let wasOnScreen = window.isVisible
        let wasVisible = FloatingPanel.attach(content, to: window, backdrop: glass ? backdrop : nil)
        let placed = FloatingPanel.place(size, caret: caret, keeping: wasOnScreen ? side : nil, holding: wasOnScreen && holdsEdges ? held : nil)
        side = placed.side
        held = holdsEdges ? placed : nil
        let frame = NSRect(x: placed.frame.x, y: placed.frame.y, width: placed.frame.width, height: placed.frame.height)
        if wasVisible, crossfades, let root = window.contentView {
            root.wantsLayer = true
            let transition = CATransition()
            transition.type = .fade
            transition.duration = DesignTokens.Motion.CandidateWindow.update / 1000
            root.layer?.add(transition, forKey: "arrived")
        }
        // 動かすのは，左右と上下のそれぞれで片方の辺がそのままで，大きさだけが変わるときに限る(上の辺を保って下の辺が動く，など)．
        // ウィンドウごと動くとき(入力位置が移った)は滑らせずにすぐ移す．動いている途中に次の大きさが届くと枠線が揺れて見えるため，
        // 動いている途中なら今の動きを止めてすぐ移す
        let current = window.frame
        let verticalEdgeStays = abs(frame.maxY - current.maxY) < 1 || abs(frame.minY - current.minY) < 1
        let horizontalEdgeStays = abs(frame.minX - current.minX) < 1 || abs(frame.maxX - current.maxX) < 1
        let animates = wasVisible && animatesFrame && frame != current && verticalEdgeStays && horizontalEdgeStays && !isAnimatingFrame
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animates {
            isAnimatingFrame = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = DesignTokens.Motion.CandidateWindow.resize / 1000
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.isAnimatingFrame = false
                    if glass { self?.window.invalidateShadow() }
                }
            }
        } else if isAnimatingFrame {
            // 動いている途中の動きを，長さ 0 の動きで置き換えて止める(そのままだと前の動きが新しい位置を上書きする)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                window.animator().setFrame(frame, display: true)
            }
            isAnimatingFrame = false
            if glass { window.invalidateShadow() }
        } else {
            window.setFrame(frame, display: true)
            if glass { window.invalidateShadow() }
        }
        if !wasVisible {
            startRestFadeIn()
            window.orderFrontRegardless()
        }
        return frame
    }

    // MARK: - 押し続けて出すキーの案内

    private var hintHoldTimer: Timer?
    private var hintFadeTimer: Timer?

    /// 修飾キーの押し方が変わった．分岐図を出しているあいだ，修飾キーを決まった時間(motion.branch-map.hint-hold)押し続けたら，
    /// その修飾キーを使うキーの案内を出す(BranchView．案内を常に出す設定では，始めから出ている)．
    /// キーを組み合わせて押しただけでは出さない．離したら，すぐに消す(離すのは次の操作の始まりなので待たせない)
    /// 出している分岐図が，候補と先の枝を左へ出しているか(BranchView.isMirrored)．分岐図を出していなければ false
    var isBranchMirrored: Bool { window.isVisible && shownLattice != nil && branchView.isMirrored }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let modifiers = flags.intersection([.shift, .option, .control, .command])
        hintHoldTimer?.invalidate()
        hintHoldTimer = nil
        guard !modifiers.isEmpty, window.isVisible, shownLattice != nil else {
            hideHeldHints()
            return
        }
        // すでに出しているときに修飾キーを足した・減らしたら，待たずに出す案内を替える
        guard branchView.heldModifiers.isEmpty else {
            branchView.heldModifiers = modifiers
            return
        }
        hintHoldTimer = Timer.scheduledTimer(withTimeInterval: DesignTokens.Motion.BranchMap.hintHold / 1000, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.revealHeldHints(modifiers) }
        }
    }

    /// 案内を，位置を変えずに濃くしながら出す(不透明度だけの変化なので「視差効果を減らす」でも同じ)
    private func revealHeldHints(_ modifiers: NSEvent.ModifierFlags) {
        hintHoldTimer = nil
        hintFadeTimer?.invalidate()
        branchView.hintOpacity = 0
        branchView.heldModifiers = modifiers
        let duration = DesignTokens.Motion.BranchMap.hintFade / 1000
        let start = Date()
        hintFadeTimer = Timer.scheduledTimer(withTimeInterval: Self.frameInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let progress = min(Date().timeIntervalSince(start) / duration, 1)
                self.branchView.hintOpacity = CGFloat(progress)
                if progress >= 1 {
                    self.hintFadeTimer?.invalidate()
                    self.hintFadeTimer = nil
                }
            }
        }
    }

    private func hideHeldHints() {
        hintHoldTimer?.invalidate()
        hintHoldTimer = nil
        hintFadeTimer?.invalidate()
        hintFadeTimer = nil
        branchView.heldModifiers = []
        branchView.hintOpacity = 1
    }

    func hide() {
        resetShrink()
        hideHeldHints()
        fadeTimer?.invalidate()
        fadeTimer = nil
        lastAnnounced = nil
        shownList = nil
        shownLattice = nil
        // 次の変換に，前の変換のウィンドウの幅の下限を持ち越さない
        branchView.panel = nil
        side = nil
        held = nil
        bubble.hide()
        window.orderOut(nil)
    }

    /// 第 1 候補はすぐに出し，残りを位置を変えずに濃くしていく．
    /// 「視差効果を減らす」が有効なら，最初から濃く出す
    private func startRestFadeIn() {
        fadeTimer?.invalidate()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setRestOpacity(1)
            return
        }
        setRestOpacity(0)
        let duration = DesignTokens.Motion.CandidateRest.fadeIn / 1000
        let start = Date()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: Self.frameInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepFade(start: start, duration: duration) }
        }
    }

    private static let frameInterval: TimeInterval = 1.0 / 60

    private func stepFade(start: Date, duration: TimeInterval) {
        let progress = min(Date().timeIntervalSince(start) / duration, 1)
        setRestOpacity(CGFloat(progress))
        if progress >= 1 {
            fadeTimer?.invalidate()
            fadeTimer = nil
        }
    }

    /// 一覧の 2 番目からの候補の濃さ．分岐図は動かさないので，分岐図には渡さない
    private func setRestOpacity(_ value: CGFloat) {
        view.restOpacity = value
    }

    /// VoiceOver が動いているときだけ，選んでいる候補を読み上げる
    private func announceSelection(_ panel: CandidatePanel) {
        let text: String? = switch panel.focus {
        case .candidate: panel.selectedEntry.flatMap { index in
            guard panel.entries.indices.contains(index) else { return nil }
            let entry = panel.entries[index]
            let text = entry.command == nil ? entry.text : UIStrings.Candidate.commandAnnouncement(entry.text)
            // ユーザー辞書の語のコメントがあれば続けて読む(タグを押すとコメントを入れられる)
            return entry.comment.map { UIStrings.Candidate.commentAnnouncement(text, comment: $0) } ?? text
        }
        case .variants: panel.selectedVariant.flatMap { panel.variants.indices.contains($0) ? panel.variants[$0].label : nil }
        }
        // 使い分けがあれば続けて読む(語・意味・例・ほかの語)
        announce(text.map { text in panel.homophone.map { "\(text)、\($0.text)" } ?? text })
    }

    private func announce(_ text: String?) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let text, text != lastAnnounced else { return }
        lastAnnounced = text
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// フォーカスを奪わず，入力先のアプリの上に浮かぶウィンドウ
@MainActor
enum FloatingPanel {
    static func make(contentView: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = contentView
        return panel
    }

    /// 中身をウィンドウに付ける．backdrop を渡したら，その上に重ねて影を付ける．
    /// 付ける前から同じ中身が見えていたら true を返す
    static func attach(_ content: NSView, to window: NSWindow, backdrop: GlassBackdrop?) -> Bool {
        let root: NSView = backdrop ?? content
        let wasVisible = window.isVisible && window.contentView === root && (backdrop == nil || content.superview === backdrop)
        if let backdrop { backdrop.host(content) }
        if window.contentView !== root { window.contentView = root }
        window.hasShadow = backdrop != nil
        return wasVisible
    }

    /// 入力位置の行の長方形から，ウィンドウの左下の座標を決める．規則は core の PanelPlacement
    static func origin(for size: NSSize, caret: NSRect) -> NSPoint {
        let frame = place(size, caret: caret, keeping: nil, holding: nil).frame
        return NSPoint(x: frame.x, y: frame.y)
    }

    /// 入力モードの表示の左下の座標．macOS が入力位置の行のすぐ下に出す入力ソースの表示と重ならない位置にする(PanelPlacement.placeIndicator)
    static func indicatorOrigin(for size: NSSize, caret: NSRect) -> NSPoint {
        let anchor = anchor(for: caret)
        let visible = visibleFrame(for: caret)
        let frame = PanelPlacement.placeIndicator(
            caret: Rect(x: anchor.minX, y: anchor.minY, width: anchor.width, height: anchor.height),
            size: Rect(x: 0, y: 0, width: size.width, height: size.height),
            screen: Rect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height),
            clearance: DesignTokens.Size.ModeIndicator.systemIndicatorClearance
        ).frame
        return NSPoint(x: frame.x.rounded(), y: frame.y.rounded())
    }

    /// 入力位置を教えないアプリでは，マウスの位置の近くに出す
    private static func anchor(for caret: NSRect) -> NSRect {
        caret == .zero ? NSRect(origin: NSEvent.mouseLocation, size: .zero) : caret
    }

    /// 入力位置がある画面の，使える範囲
    static func visibleFrame(for caret: NSRect) -> NSRect {
        let anchor = anchor(for: caret)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// 前に置いた側(keeping)をなるべく保ち，holding を渡したら候補が並び始める辺も保って置く(PanelPlacement.place)．
    /// 座標は整数に丸める
    static func place(_ size: NSSize, caret: NSRect, keeping side: PanelPlacement.Side?, holding held: PanelPlacement.Placement?) -> PanelPlacement.Placement {
        let anchor = anchor(for: caret)
        let visible = visibleFrame(for: caret)
        var placed = PanelPlacement.place(
            caret: Rect(x: anchor.minX, y: anchor.minY, width: anchor.width, height: anchor.height),
            size: Rect(x: 0, y: 0, width: size.width, height: size.height),
            screen: Rect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height),
            keeping: side,
            holding: held
        )
        placed.frame.x = placed.frame.x.rounded()
        placed.frame.y = placed.frame.y.rounded()
        return placed
    }
}
