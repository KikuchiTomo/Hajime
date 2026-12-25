import AppKit
import os
import InputMethodKit
import HajimeApplication
import HajimeDomain

/// InputMethodKit の入口．OS との受け渡しだけを行い，判断は InputSession に任せる．
///
/// InputMethodKit は入力先のアプリ(クライアント)ごとにこのクラスを作る．呼び出しはすべてメインスレッドから来る．
/// InputMethodKit には並行性の注釈が無いので，メソッドに @MainActor を付けてメインスレッドで動くことを示す
/// (このターゲットだけ Swift 5 の言語モードにしている理由．docs/dev/GUIDELINES.md)．
/// 打鍵から表示までの時間を Instruments(os_signpost)で測るための区間．名前と時間だけを残し，打った文字・読み・候補は残さない．
/// 記録していないときはほとんど何もしない(OSSignposter は記録の有無を見てから印を付ける)
enum InputSignposts {
    static let signposter = OSSignposter(subsystem: AppIdentity.bundleIdentifier, category: "latency")
}

@objc(HajimeInputController)
final class HajimeInputController: IMKInputController {
    private let root: CompositionRoot
    private let session: InputSession
    private let presenter: ClientActionPresenter
    private let menuBuilder: InputMenuBuilder
    /// 打鍵が止まったことを知らせるタイマー(ライブ変換で，かなのまま見せていた語を変換して見せる)
    private var settleTask: Task<Void, Never>?
    /// キーのあとで，画面を出してから 1 つずつ求めて足す処理(InputSession.followUps)．次のキーが来たらやめる
    private var followUpTask: Task<Void, Never>?
    /// 打っているあいだに前もって求めている打ち間違いの訂正(見直すときに待たせないため)．次のキーで取り消す
    private var prefetchTask: Task<Void, Never>?
    /// 打鍵が止まってから予測を出す設定で，予測を出す時機を待つタイマー(InputSession.revealPrediction)．次のキーが来たらやめる
    private var predictionTask: Task<Void, Never>?
    /// 親指シフト入力で，同時打鍵の判定時間が過ぎるのを待つタイマー(InputSession.resolveThumbShift)．次のキーが来たらやめる
    private var thumbShiftTask: Task<Void, Never>?
    /// キーで入力メニューを出しているあいだだけ持つ，出す直前に選んでいた範囲(「再変換」で使う)
    private var menuSelection: NSRange?
    /// 左右の ⌥ ⌘ を単独で押しているか(R-09)
    private var soloTap = SoloKeyTap()
    /// 直前に CapsLock を押したときの，大文字のロックの状態と時刻(ミリ秒)．押したときと離したときの両方が届くキーボードで，2 回押したことにしない
    private var lastCapsLock: (isOn: Bool, time: UInt32)?
    /// 打ち間違いの見直しの記録．補正が出ないときに，求めなかったのか・時間切れか・直さないと決めたのかを実機で見分けるため．
    /// 打った文字・読み・候補は記録せず，数と時間と結果の種類だけを残す(docs/dev/SECURITY-MODEL.md)
    private static let correctionLogger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "correction")

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        let (root, session, presenter, menuBuilder) = MainActor.assumeIsolated {
            guard let root = CompositionRoot.installed else {
                preconditionFailure("main.swift で CompositionRoot を組み立ててからサーバーを作る")
            }
            let session = root.makeSession()
            return (root, session, root.makePresenter(session: session), root.inputMenu)
        }
        self.root = root
        self.session = session
        self.presenter = presenter
        self.menuBuilder = menuBuilder
        super.init(server: server, delegate: delegate, client: inputClient)
        // 打っているあいだの変換は裏で求め，キーの処理では待たない．届いたら表示を出し直す
        MainActor.assumeIsolated {
            session.setConversionArrivalHandler { [weak self] in self?.conversionArrived() }
        }
    }

    /// 裏で求めていた変換が届いた．打っている途中なら，届いた変換で組み立て中の文字と候補を出し直す
    @MainActor
    private func conversionArrived() {
        guard let client = client() else { return }
        let context = presenter.context
        let actions = InputSignposts.signposter.withIntervalSignpost("arrival") { session.conversionDidArrive(context: context) }
        if !actions.isEmpty {
            InputSignposts.signposter.withIntervalSignpost("present") { presenter.apply(actions, to: client) }
        }
        // 変換を待っていて求められなかった予測は，届いたいま求める
        if session.needsFollowUpsAfterArrival {
            followUpTask?.cancel()
            runFollowUps(client: client, context: context)
        }
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        // 修飾キーの押し方も受け取る(分岐図で，押し続けている修飾キーを使うキーの案内を出すため)．キーとしては処理せず，入力先のアプリに渡す
        var events: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]
        // 親指シフト入力では，離したキーも受け取る(同時打鍵を待たずに決めるため)．届かなくても，判定時間が過ぎたときに決まる
        if MainActor.assumeIsolated({ root.settings.current.inputStyle == .thumbShift }) { events.insert(.keyUp) }
        return Int(events.rawValue)
    }

    @MainActor
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        MainActor.assumeIsolated { root.noteInputActivity() }
        if let event, event.type == .flagsChanged {
            presenter.modifiersChanged(event.modifierFlags)
            handleSoloKey(event, client: sender)
            handleCapsLock(event, client: sender)
            return false
        }
        if let event, event.type == .keyUp {
            // 離したキーはアプリにも渡す
            if session.wantsKeyReleases, let client = sender as? any IMKTextInput, let key = keyEvent(from: event) {
                thumbShiftTask?.cancel()
                finishThumbShift(session.release(key), client: client, context: presenter.context)
                scheduleThumbShift(client: client, context: presenter.context)
            }
            return false
        }
        soloTap.interrupt()
        guard let event, let client = sender as? any IMKTextInput,
            let key = keyEvent(from: event) else { return false }
        if process(key, client: client) { return true }
        // OS が持たない英字の配列では，使わなかったキーをアプリに渡すと，OS の配列の文字が入る．配列の文字を入れる
        guard letterLayout != nil, key.modifiers.subtracting(.shift).isEmpty, !key.isKeypad, case .character(let character) = key.key else { return false }
        client.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        return true
    }

    /// OS が持たない英字の配列を選んでいるときの表．かなを直接打つ入力方式では使わない
    @MainActor
    private var letterLayout: LetterLayout? {
        let settings = root.settings.current
        return settings.inputStyle.typesKana ? nil : settings.typingLayout.letterLayout
    }

    /// 押したキーを変える．CapsLock を割り当てているときは，大文字のロックが残っていても英字を小文字のまま扱う(R-09)
    @MainActor
    private func keyEvent(from event: NSEvent) -> KeyEvent? {
        let ignoresCapsLock = event.modifierFlags.contains(.capsLock) && root.settings.current.keymap.assignsCapsLock
        return NSEventKeyTranslator.translate(event, ignoringCapsLock: ignoresCapsLock, letters: letterLayout)
    }

    /// CapsLock を押したら，割り当てたキーとして処理する(R-09)．押したことは，CapsLock の flagsChanged で分かる．
    /// Shift などと一緒に押したときは何もしない(⇧CapsLock は，これまでどおり大文字のロックをかける)．
    /// 入力メソッドは大文字のロックを戻せない(サンドボックスの中では IOKit を使えない)ので，ロックと点灯は残る
    @MainActor
    private func handleCapsLock(_ event: NSEvent, client sender: Any!) {
        guard event.keyCode == NSEventKeyTranslator.capsLockKeyCode else { return }
        let isOn = event.modifierFlags.contains(.capsLock), time = NSEventKeyTranslator.pressedAt(event)
        // 同じ押下に離したときの知らせが続くキーボードでは，ロックの状態が同じまま短い間に届く
        let isRepeatNotice = lastCapsLock.map { $0.isOn == isOn && time &- $0.time < UInt32(DefaultSettings.capsLockNoticeMilliseconds) } ?? false
        lastCapsLock = (isOn, time)
        guard !isRepeatNotice, event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
              root.settings.current.keymap.assignsCapsLock, let client = sender as? any IMKTextInput else { return }
        _ = process(KeyEvent(.capsLock, pressedAt: time), client: client)
    }

    /// 左右の ⌥ ⌘ を単独で押して離したら，割り当てたキーとして処理する(R-09)．修飾キーはアプリにもこれまでどおり渡す
    @MainActor
    private func handleSoloKey(_ event: NSEvent, client sender: Any!) {
        let others = event.modifierFlags.intersection([.shift, .control, .function])
        guard let solo = NSEventKeyTranslator.soloKey(event), others.isEmpty else {
            // Shift や Control と組み合わせた
            soloTap.interrupt()
            return
        }
        let time = NSEventKeyTranslator.pressedAt(event), count = NSEventKeyTranslator.pressCount()
        if solo.isPressed {
            soloTap.press(solo.key, at: time, activity: count)
        } else if soloTap.release(solo.key, at: time, activity: count), let client = sender as? any IMKTextInput,
                  root.settings.current.keymap.entries.contains(where: { KeyStroke(KeyEvent(solo.key)) == $0.stroke }) {
            _ = process(KeyEvent(solo.key, pressedAt: time), client: client)
        }
    }

    /// 1 つのキーを処理し，結果を入力先に出す
    /// - Returns: 受け取ったか(アプリに渡さないか)
    @MainActor
    private func process(_ key: KeyEvent, client: any IMKTextInput) -> Bool {
        let signposter = InputSignposts.signposter
        let keyInterval = signposter.beginInterval("key")
        defer { signposter.endInterval("key", keyInterval) }
        followUpTask?.cancel()
        followUpTask = nil
        predictionTask?.cancel()
        predictionTask = nil
        thumbShiftTask?.cancel()
        thumbShiftTask = nil
        // キーを受けた入力先が，候補・予測・案内のウィンドウを使う(ほかの入力先の遅れた処理では出させない)
        presenter.claimWindows()
        let context = root.contextProvider.context(for: client, includePrecedingText: !session.isComposing)
        // 矢印キーは表示の向きに効かせる．今出している分岐図が先の枝を左へ出しているかを，キーを渡す前に知らせる
        session.branchMirrored = presenter.isBranchMirrored
        let result = signposter.withIntervalSignpost("session") { session.handle(key, context: context) }
        if !result.handled {
            root.passThroughDiagnostics.recordPassThrough(key, mode: session.mode, context: context)
        }
        presenter.context = context
        signposter.withIntervalSignpost("present") { presenter.apply(result.actions, to: client) }
        runFollowUps(client: client, context: context)
        // 再変換できなかった(選んでいる文字が無い・読めない)ときは，キーをアプリに渡す(Ctrl+Shift+R などをアプリで使えるように)
        if result.actions.contains(.requestReconversion), !reconvert(client: client, context: context) {
            return false
        }
        // 入力メニューのキー．入力位置の下に入力メニューと同じ項目を出す
        if result.actions.contains(.openMenu) {
            var line = NSRect.zero
            _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &line)
            // メニューを出すと選択を外すアプリがあるので，出す直前の範囲を覚えておき，メニューの「再変換」で使う(文字は読まない)．
            // popUp は閉じるまで戻らず，項目の動作もそのあいだに呼ばれる
            menuSelection = root.contextProvider.isSecureInput ? nil : client.selectedRange()
            defer { menuSelection = nil }
            menuBuilder.popUp(actions: menuActions, target: self, at: NSPoint(x: line.minX, y: line.minY))
        }
        if result.actions.contains(.awaitCorrections) {
            correctAfterConversion(client: client, context: context)
        } else {
            scheduleSettle(client: client, context: context)
        }
        schedulePrediction(client: client, context: context)
        scheduleThumbShift(client: client, context: context)
        return result.handled
    }

    /// 親指シフト入力で決まっていない打鍵があれば，判定時間が過ぎたときに決めて，キーを処理したときと同じ続きの処理を行う．
    /// 次のキーが来たらやめる(決めるのは次のキーの処理の中で行う)
    @MainActor
    private func scheduleThumbShift(client: any IMKTextInput, context: InputContext) {
        guard let wait = session.thumbShiftWait else { return }
        thumbShiftTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.finishThumbShift(self.session.resolveThumbShift(), client: client, context: context)
        }
    }

    /// 同時打鍵が決まった打鍵の結果を出し，キーを処理したときと同じ続きの処理を行う
    @MainActor
    private func finishThumbShift(_ actions: [ClientAction], client: any IMKTextInput, context: InputContext) {
        guard !actions.isEmpty else { return }
        presenter.apply(actions, to: client)
        followUpTask?.cancel()
        runFollowUps(client: client, context: context)
        if actions.contains(.awaitCorrections) {
            correctAfterConversion(client: client, context: context)
        } else {
            scheduleSettle(client: client, context: context)
        }
        schedulePrediction(client: client, context: context)
    }

    /// 打鍵が止まってから予測を出す設定なら，最後のキーから設定の時間(predictionDelay)たったときに予測を出す．
    /// 待つのはメインスレッドの Task で，キーの処理は待たせない．次のキーが来たらやめるので，打ち続けているあいだは出さない
    @MainActor
    private func schedulePrediction(client: any IMKTextInput, context: InputContext) {
        guard session.awaitsPrediction else { return }
        let delay = root.settings.current.predictionDelay
        predictionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.presenter.apply(self.session.revealPrediction(context: context), to: client)
        }
    }

    /// 打鍵のあとで動かす処理(打鍵が止まったときの表示・見直し・あとから求めて足す処理・予測)をすべてやめる．
    /// 入力を終えたあとに，古い内容でウィンドウを出し直さないため
    @MainActor
    private func cancelPendingWork() {
        settleTask?.cancel()
        settleTask = nil
        followUpTask?.cancel()
        followUpTask = nil
        predictionTask?.cancel()
        predictionTask = nil
        thumbShiftTask?.cancel()
        thumbShiftTask = nil
        cancelPrefetch()
    }

    /// Space で変換したときに打ち間違いの訂正がまだ求め終わっていなければ，変換は出したまま訂正を裏で求め，
    /// 届いたら変換を直す(直した候補にするか「もしかして」と示す)．次のキーが来たら待ちをやめる(settleTask を取り消す)．
    /// 訂正が設定の時間(lateCorrectionTimeout)を過ぎても終わらなければあきらめる
    @MainActor
    private func correctAfterConversion(client: any IMKTextInput, context: InputContext) {
        settleTask?.cancel()
        settleTask = nil
        cancelPrefetch()
        guard let request = session.lateCorrectionRequest, let service = root.typoService else { return }
        let timeout = root.settings.current.lateCorrectionTimeout
        settleTask = Task { @MainActor [weak self] in
            let start = ContinuousClock.now
            let corrections = await Deadline.run(seconds: timeout) {
                await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
            }
            guard !Task.isCancelled else { return }
            guard let self, let corrections else {
                Self.correctionLogger.notice("変換後の補正: 時間切れ(\(timeout, privacy: .public) 秒)")
                return
            }
            let actions = self.session.applyLateCorrections(corrections, context: context)
            Self.logOutcome("変換後の補正", corrections: corrections, actions: actions, since: start)
            self.presenter.apply(actions, to: client)
        }
    }

    /// 打鍵が止まったら変換した文を見せ(settle)，さらに止まったら打ち間違いを見直す(review)．
    /// 次のキーが来たら待ちを取り消すので，打ち続けているあいだは見直さない．
    /// 待つのはメインスレッドの Task にし，入力コントローラと入力先を別のスレッドへ渡さない
    @MainActor
    private func scheduleSettle(client: any IMKTextInput, context: InputContext) {
        settleTask?.cancel()
        settleTask = nil
        // 前もって求めていた訂正は途中でやめる(途中までの探索は訂正を求めるものが覚えていて，次に使う)
        cancelPrefetch()
        let settles = session.awaitsSettle
        // 待ち時間は設定で変えられる(ライブ変換で漢字にするまで・打ち間違いを見直すまで)
        let settleDelay = root.settings.current.liveConversionDelay
        let correctionDelay = root.settings.current.correctionDelay
        guard settles || session.awaitsReview || session.awaitsRereading || session.showsRereadingChip else { return }
        settleTask = Task { @MainActor [weak self] in
            let start = ContinuousClock.now
            // Zenzai が遅い環境で入力中の表示を Zenzai なしで求めたときは，打鍵の合間に Zenzai の変換を求めておく
            // (打鍵が止まったときと Space ですぐ使える．Windows の EngineService の wake と同じ)
            if let self, self.session.awaitsDeferredConversion {
                try? await Task.sleep(for: .seconds(DefaultSettings.deferredConversionPollInterval))
                guard !Task.isCancelled else { return }
                self.session.performDeferredConversion()
                // 分岐図の候補も 1 文節ずつ前もって求める(文節ごとに次のキーに譲る)
                await self.warmLattice()
            }
            // 打鍵が少し止まったら，別のモデルとの合議を求め始める．終えたら，見直すときに求める訂正も前もって求め始める
            if let self {
                try? await Task.sleep(until: start + .seconds(DefaultSettings.fusionStartDelay), clock: .continuous)
                guard !Task.isCancelled else { return }
                let end = start + .seconds(settleDelay)
                if await self.fuse(until: end), await self.score(focusedOnly: true, until: end) { self.startPrefetch() }
                guard !Task.isCancelled else { return }
            }
            if settles {
                try? await Task.sleep(until: start + .seconds(settleDelay), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                // 止まったときの表示に使う変換は裏で求め，届いてから出す(メインスレッドで求めると，そのあいだに来たキーを待たせる)
                guard await self.waitUntilPrepared({ self.session.prepareSettle() }) else { return }
                InputSignposts.signposter.withIntervalSignpost("settle") {
                    self.presenter.apply(self.session.settle(context: context), to: client)
                }
                // 見直しを待つあいだに，Space で出す分岐図の候補を前もって求める
                await self.warmLattice()
            }
            guard let self else { return }
            guard self.session.awaitsReview else {
                await self.rereadAfterPause(since: start, client: client, context: context)
                return
            }
            // 見直すのは，打鍵が止まってから correctionDelay たったとき(前もって求めた時間を含める)
            try? await Task.sleep(until: start + .seconds(correctionDelay), clock: .continuous)
            guard !Task.isCancelled else { return }
            // 訂正はメインスレッドの外で求め，求め終わったときに打ったキーが変わっていなければ見直す
            let reviewStart = ContinuousClock.now
            var provided: [String: [ReadingCorrection]] = [:]
            if let request = self.session.correctionRequest, let service = self.root.typoService {
                let timeout = self.root.settings.current.reviewCorrectionTimeout
                // 前もって求めている途中なら，それを待ってから求める(同じ並びを二重に求めない)
                let prefetch = self.prefetchTask
                let corrections = await Deadline.run(seconds: timeout) {
                    await prefetch?.value
                    return await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
                }
                guard !Task.isCancelled else { return }
                guard let corrections else {
                    // 求め終わらないときはやめ，この入力は見直したことにする
                    Self.correctionLogger.notice("見直し: 時間切れ(\(timeout, privacy: .public) 秒)．この入力は見直さない")
                    self.session.skipReview()
                    return
                }
                provided = corrections
                self.session.provideCorrections(corrections)
            } else if self.root.typoService == nil {
                Self.correctionLogger.notice("見直し: 訂正を求める処理が無い(Zenzai を読み込めていない)")
            }
            let reviewActions = self.session.review(context: context)
            Self.logOutcome("見直し", corrections: provided, actions: reviewActions, since: reviewStart)
            self.presenter.apply(reviewActions, to: client)
            // 見直しで読みを直したときは，直した読みの候補も前もって求める(変わらない文節はためたものを使う)
            await self.warmLattice()
            await self.rereadAfterPause(since: start, client: client, context: context)
        }
    }

    /// 見直しまで済んだら，ほかの変換器の結果と比べて，変換が分かれた所に別の候補を示す(設定の「rereading」がオンのとき)．
    /// 裏で求める変換を待つあいだは次のキーに譲り，次のキーが来たらやめる．時間内に終わらなければ，この入力では示さない．
    /// 出したチップは，操作しないまま rereadingChipLifetime たったら閉じる(Tab などで操作したら，そこから数え直す)
    @MainActor
    private func rereadAfterPause(since start: ContinuousClock.Instant, client: any IMKTextInput, context: InputContext) async {
        guard !Task.isCancelled else { return }
        let delay = root.settings.current.rereadingDelay
        if session.awaitsRereading { try? await Task.sleep(until: start + .seconds(delay), clock: .continuous) }
        while !Task.isCancelled, session.awaitsRereading {
            guard ContinuousClock.now - start <= .seconds(delay + DefaultSettings.rereadingPatience) else {
                session.skipRereading()
                return
            }
            let progress = InputSignposts.signposter.withIntervalSignpost("reread") { session.advanceRereading(context: context) }
            switch progress {
            case .waiting: try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            case .finished(let actions): presenter.apply(actions, to: client)
            }
        }
        guard !Task.isCancelled, session.showsRereadingChip else { return }
        try? await Task.sleep(for: .seconds(DefaultSettings.rereadingChipLifetime))
        guard !Task.isCancelled else { return }
        presenter.apply(session.closeRereadingChip(context: context), to: client)
    }

    /// 見直しの結果を記録する．直したか(補正の下線)・示したか(「もしかして」)・どちらでもないか，求めた並びと候補の数，かかった時間だけ
    private static func logOutcome(_ label: String, corrections: [String: [ReadingCorrection]], actions: [ClientAction], since start: ContinuousClock.Instant) {
        let corrected = actions.contains { if case .setMarkedText(let text) = $0 { text.segments.contains { $0.style == .correction } } else { false } }
        let suggested = actions.contains { if case .showNote(let note) = $0 { note.tone == .suggestion } else { false } }
        let outcome = corrected ? "直した" : suggested ? "示した" : "直さない"
        let candidates = corrections.values.reduce(0) { $0 + $1.count }
        let milliseconds = Int((ContinuousClock.now - start) / .milliseconds(1))
        correctionLogger.notice("\(label, privacy: .public): \(outcome, privacy: .public)．並び \(corrections.count, privacy: .public) 件・候補 \(candidates, privacy: .public) 件・\(milliseconds, privacy: .public) ms")
    }

    /// 画面を出したあとで，分岐図の文節の候補や入力中の候補のウィンドウの予測を 1 つずつ求めて足す．
    /// 1 つごとにほかの処理(次のキー)に譲り，次のキーが来たらやめる(まず反応し，求まったものから出す)
    @MainActor
    private func runFollowUps(client: any IMKTextInput, context: InputContext) {
        let steps = session.followUps(context: context)
        guard !steps.isEmpty || session.awaitsWorkAfterShowing else { return }
        followUpTask = Task { @MainActor [weak self] in
            for step in steps {
                await Task.yield()
                guard !Task.isCancelled, let self else { return }
                let signposter = InputSignposts.signposter
                let actions = signposter.withIntervalSignpost("followUp") { step() }
                signposter.withIntervalSignpost("present") { self.presenter.apply(actions, to: client) }
                // 見えている文節の並べ替えは，ほかの文節の候補を足すより先に済ませる
                if self.session.awaitsShownScoring { guard await self.fuse() else { return } }
            }
            // 合議を終える前に出した一覧は，続けて求め，合議の候補を後ろに足す(conversionArrived で出し直す)
            if let self, self.session.awaitsWorkAfterShowing { _ = await self.fuse() }
        }
    }

    /// 打鍵が止まったあとの処理に使う変換を裏で求めているあいだ，届くまで待つ(InputSession.prepareSettle・prepareWarming)．
    /// 待つあいだメインスレッドは空いているので，次のキーはすぐ処理できる．次のキーで取り消されたら false
    @MainActor
    private func waitUntilPrepared(_ isPrepared: @MainActor () -> Bool) async -> Bool {
        while !isPrepared() {
            try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            if Task.isCancelled { return false }
        }
        return true
    }

    @MainActor
    private func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    /// 別のモデルとの合議を，推論を待たずに進める(待つあいだメインスレッドは空いている)．
    /// 取り消されるか until を過ぎたら途中でやめて false を返す(続きは次に呼んだときに進める)
    @MainActor
    private func fuse(until: ContinuousClock.Instant? = nil) async -> Bool {
        while !session.prepareWarming() || session.awaitsFusion {
            if let until, ContinuousClock.now >= until { return false }
            // 読み全体の変換が裏で求め終わってから始める
            let progress = session.prepareWarming() ? InputSignposts.signposter.withIntervalSignpost("fusion") { session.continueFusion() } : .waiting
            if progress == .finished { break }
            if progress == .waiting {
                try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            } else {
                await Task.yield()
            }
            if Task.isCancelled { return false }
        }
        return true
    }

    /// 候補の並べ替えに使う点数を，推論を待たずに求めておく．取り消されるか until を過ぎたら途中でやめて false を返す
    @MainActor
    private func score(focusedOnly: Bool = false, until: ContinuousClock.Instant? = nil) async -> Bool {
        while !Task.isCancelled {
            if let until, ContinuousClock.now >= until { return false }
            let progress = InputSignposts.signposter.withIntervalSignpost("scoring") { session.continueScoring(focusedOnly: focusedOnly) }
            switch progress {
            case .waiting: try? await Task.sleep(for: .seconds(DefaultSettings.idlePreparationPollInterval))
            case .advanced: await Task.yield()
            case .finished: return true
            }
        }
        return false
    }

    /// 見直すときに求める訂正を前もって求め始める(打鍵ごとに 1 回)
    @MainActor
    private func startPrefetch() {
        guard prefetchTask == nil, let service = root.typoService, let request = session.prefetchRequest else { return }
        prefetchTask = Task { await service.prefetch(forKeys: request.keys, leftContext: request.leftContext) }
    }

    /// 合議を終えてから，分岐図の候補を 1 文節ずつ前もって求める．文節ごとにほかの処理(次のキー)に譲り，取り消されたらやめる
    @MainActor
    private func warmLattice() async {
        // Space で初めに注目する文節の点数は，ほかの先読みより先に求める
        guard await fuse(), await score(focusedOnly: true) else { return }
        startPrefetch()
        // 要る変換は裏で求め，そろってから 1 歩進める(メインスレッドで求めると，そのあいだに来たキーを待たせる)
        guard await waitUntilPrepared({ self.session.preparesWarmingSteps() }) else { return }
        for step in session.latticeWarmingSteps {
            await Task.yield()
            guard !Task.isCancelled, await waitUntilPrepared({ self.session.preparesWarming(step) }) else { return }
            InputSignposts.signposter.withIntervalSignpost("warmingStep") { step() }
        }
        _ = await score()
    }

    @MainActor
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        // 入力先になったので，候補・予測・案内のウィンドウはこの入力先が使う(前の入力先の遅れた処理では出させない)
        presenter.claimWindows()
        root.inputSourceRegistration.repairIfNeeded()
        if let client = sender as? any IMKTextInput {
            KeyboardLayoutOverride.apply(root.settings.current.typingLayout, to: client)
            // 除外設定でアプリに入力先を移したときのモードを決めていれば，そのモードにする
            let application = client.bundleIdentifier()
            let profile = root.settings.current.modeProfile(forApplication: application)
            if let mode = root.modeMemory.enter(application, profile: profile) {
                presenter.apply([.selectMode(mode)], to: client)
            }
        }
        // Chromium 系のアプリでは，ここで入力位置を問い合わせると止まることがある(azooKey-Desktop の調査)．
        // そのため候補ウィンドウを閉じるだけにする
        presenter.hideWindows()
    }

    @MainActor
    override func deactivateServer(_ sender: Any!) {
        cancelPendingWork()
        if let client = sender as? any IMKTextInput {
            presenter.apply(session.deactivate(), to: client)
            root.modeMemory.record(session.mode, application: client.bundleIdentifier())
        }
        presenter.hideWindows()
        // 手書きのウィンドウは開いたときの入力先に文字を入れるので，入力先から外れたら閉じる
        presenter.closeHandwriting()
        root.engine.flushLearning()
        root.corrections.flush()
        root.usage.flush()
        super.deactivateServer(sender)
    }

    @MainActor
    override func commitComposition(_ sender: Any!) {
        // OS が組み立て中の文字を確定させた(マウスで入力位置を動かしたなど)．打鍵のあとの処理は要らないのでやめる
        cancelPendingWork()
        guard let client = sender as? any IMKTextInput else { return }
        presenter.apply(session.deactivate(), to: client)
    }

    @MainActor
    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        if let modeKey = value as? String, let client = sender as? any IMKTextInput {
            let mode: InputMode = modeKey == AppIdentity.directModeKey ? .direct : .japanese
            // モードを切り替えると OS が配列を戻すことがあるので，切り替えるたびに合わせ直す
            KeyboardLayoutOverride.apply(root.settings.current.typingLayout, to: client)
            presenter.apply(session.setMode(mode), to: client)
        }
        super.setValue(value, forTag: tag, client: sender)
    }

    @MainActor
    override func menu() -> NSMenu! {
        menuBuilder.menu(actions: menuActions)
    }

    @MainActor
    private var menuActions: InputMenuBuilder.Actions {
        .init(toggleLiveConversion: #selector(toggleLiveConversion(_:)), handwriting: #selector(openHandwriting(_:)),
              palette: #selector(openPalette(_:)), reconvert: #selector(reconvertSelection(_:)), openSettings: #selector(showPreferences(_:)),
              checkForUpdates: #selector(checkForUpdates(_:)), registerWord: #selector(registerWord(_:)),
              openUserDictionary: #selector(openUserDictionary(_:)), toggleLearningPause: #selector(toggleLearningPause(_:)))
    }

    /// 入力メニューの「単語の登録…」．入力先で選んでいる文字を単語の欄に，その読みを読みの欄に入れて，ユーザー辞書の画面を開く
    @MainActor @objc func registerWord(_ sender: Any) {
        // パスワード欄では，選んでいる文字を読まずに登録の画面だけを開く
        let word = root.contextProvider.isSecureInput ? "" : client().flatMap(Self.selectedWord) ?? ""
        menuBuilder.handleRegisterWord(word: word, reading: word.isEmpty ? "" : root.transcriber.reading(of: word) ?? "")
    }

    /// 入力メニューの「ユーザー辞書…」
    @MainActor @objc func openUserDictionary(_ sender: Any) {
        menuBuilder.handleOpenUserDictionary()
    }

    /// 入力先で選んでいる文字(単語の登録に使う)．選んでいない・長すぎる・改行やタブを含むときは nil
    @MainActor
    static func selectedWord(of client: any IMKTextInput) -> String? {
        let selection = client.selectedRange()
        guard selection.location != NSNotFound, selection.length > 0, selection.length <= DefaultSettings.maximumUserDictionaryWordLength * 2,
              let text = client.attributedSubstring(from: selection)?.string,
              text.count <= DefaultSettings.maximumUserDictionaryWordLength, !text.contains(where: { $0.isNewline || $0 == "\t" }) else { return nil }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// 再変換．入力先で選んでいる文字を読み，読みに戻して変換する．選んでいなければ何もしない．
    /// 最初に出す組み立て中の文字で選んでいた文字を置き換え，Esc なら元の文字を入れ直す
    @MainActor
    /// 再変換を始めたら true
    private func reconvert(client: any IMKTextInput, context: InputContext) -> Bool {
        var selection = client.selectedRange()
        // 入力メニューを出したことで選択が外れていれば，出す直前の範囲を使う
        if selection.location == NSNotFound || selection.length == 0, let menuSelection { selection = menuSelection }
        guard selection.location != NSNotFound, selection.length > 0, selection.length <= DefaultSettings.maximumReconversionLength,
              let text = client.attributedSubstring(from: selection)?.string else { return false }
        let actions = session.reconvert(text, transcriber: root.transcriber, context: context)
        guard !actions.isEmpty else { return false }
        presenter.replacement = selection
        presenter.apply(actions, to: client)
        return true
    }

    /// 入力メニューの「再変換」．キーの「再変換」と同じく，確定した直後なら確定する前の変換に戻し，そうでなければ選んでいる文字を変換し直す．
    /// パスワード欄では何もしない
    @MainActor @objc func reconvertSelection(_ sender: Any) {
        guard !root.contextProvider.isSecureInput, let client = client() else { return }
        presenter.claimWindows()
        let context = root.contextProvider.context(for: client, includePrecedingText: !session.isComposing)
        presenter.context = context
        let actions = session.requestReconversion(context: context)
        presenter.apply(actions, to: client)
        if actions.contains(.requestReconversion), !reconvert(client: client, context: context) { return }
        runFollowUps(client: client, context: context)
    }

    /// 入力メニューの「手書き入力」．キーの「手書き入力」と同じく，組み立て中の文字を確定してからウィンドウを開く．パスワード欄では開かない
    @MainActor @objc func openHandwriting(_ sender: Any) {
        guard !root.contextProvider.isSecureInput, let client = client() else { return }
        presenter.claimWindows()
        presenter.apply(session.openHandwriting(), to: client)
    }

    /// 入力メニューの「絵文字と記号」．前に見ていた種類(絵文字か記号か)で開く．パスワード欄では開かない
    @MainActor @objc func openPalette(_ sender: Any) {
        guard !root.contextProvider.isSecureInput, let client = client() else { return }
        presenter.claimWindows()
        presenter.apply(session.openPalette(), to: client)
    }

    @MainActor @objc func toggleLiveConversion(_ sender: Any) {
        menuBuilder.handleToggleLiveConversion()
    }

    /// 入力メニューの「学習を一時停止」
    @MainActor @objc func toggleLearningPause(_ sender: Any) {
        menuBuilder.handleToggleLearningPause()
        guard !root.contextProvider.isSecureInput, let client = client() else { return }
        presenter.showLearningPause(root.settings.current.learningPaused, to: client)
    }

    /// 入力メニューの「更新を確認」
    @MainActor @objc func checkForUpdates(_ sender: Any) {
        menuBuilder.handleCheckForUpdates()
    }

    /// 設定の画面を開く．InputMethodKit が入力メソッドの設定を開くときに呼ぶメソッドなので，
    /// 入力メニューの「設定を開く…」もこれに送る
    @MainActor
    override func showPreferences(_ sender: Any!) {
        menuBuilder.handleOpenSettings()
    }
}
