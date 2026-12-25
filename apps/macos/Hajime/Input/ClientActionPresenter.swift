import AppKit
import InputMethodKit
import os
import HajimeApplication
import HajimeDomain

/// ClientAction を InputMethodKit の操作に置き換える．判断はしない(docs/dev/ARCHITECTURE.md)．
@MainActor
final class ClientActionPresenter {
    /// 手書きのウィンドウで選んだ文字を，組み立て中の文字と合わせて入れるのに使う
    private let session: InputSession
    private let candidatePanel: CandidatePanelController
    private let modeIndicator: ModeIndicatorController
    private let note: NoteController
    private let prediction: PredictionController
    /// 入力中の読みのウィンドウ(R-31)
    private let reading: ReadingController
    /// 候補・予測・読み・案内のウィンドウ(アプリで 1 組)を今使っている入力先
    private let windows: WindowOwnership
    private let openSettings: () -> Void
    /// 設定のユーザー辞書の画面を開き，語と読みを登録の欄に入れる(空なら入れない)
    private let openWordRegistration: (_ word: String, _ reading: String) -> Void
    /// 語の読み(入力先で選んでいた文字を登録するとき)．分からなければ nil
    private let readingOf: (String) -> String?
    private let handwriting: HandwritingController
    private let palette: PaletteController
    private let settings: any SettingsStoring
    /// コマンドの候補を選んで確定したときに動かす(R-22)
    private let runCommand: (LauncherCommand) -> Void
    private let keySender = AppKeySender()
    private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "settings")

    init(session: InputSession, candidatePanel: CandidatePanelController, modeIndicator: ModeIndicatorController, note: NoteController,
         prediction: PredictionController, reading: ReadingController, windows: WindowOwnership, settings: any SettingsStoring,
         openSettings: @escaping () -> Void, openWordRegistration: @escaping (_ word: String, _ reading: String) -> Void,
         readingOf: @escaping (String) -> String?, handwriting: HandwritingController, palette: PaletteController,
         runCommand: @escaping (LauncherCommand) -> Void) {
        self.session = session
        self.openWordRegistration = openWordRegistration
        self.readingOf = readingOf
        self.palette = palette
        self.runCommand = runCommand
        self.openSettings = openSettings
        self.handwriting = handwriting
        self.candidatePanel = candidatePanel
        self.modeIndicator = modeIndicator
        self.note = note
        self.prediction = prediction
        self.reading = reading
        self.windows = windows
        self.settings = settings
    }

    /// この入力先が候補・予測・案内のウィンドウを使う(キーを受けたとき・入力先になったとき)．
    /// ほかの入力先が出したままのウィンドウがあれば消す(その入力先は離れたことを知らされていないか，知らせが遅れている)
    /// 学習の一時停止を切り替えた直後に，入力位置の近くに出す(Windows と Linux のエンジンが出すものと同じ文言)．打った内容は扱わない
    func showLearningPause(_ paused: Bool, to client: any IMKTextInput) {
        modeIndicator.show(note: paused ? IndicatorLabels.learningPausedNote : IndicatorLabels.learningResumedNote, caret: caretRect(of: client),
                           theme: ThemeChoice(settings.current), duration: settings.current.modeIndicatorDuration)
    }

    func claimWindows() {
        guard windows.claim(self) else { return }
        shownCandidates = nil
        shownPrediction = nil
        shownReading = nil
        candidatePanel.hide()
        note.hide()
        prediction.hide()
        reading.hide()
    }

    /// 最後にキーを受けたときの入力先の文脈．候補をマウスで押したときも同じ文脈で処理する
    var context = InputContext()
    /// 次に組み立て中の文字を出すか確定するときに置き換える入力先の範囲(再変換で選んでいた文字)．1 回使ったら消す
    var replacement: NSRange?

    func apply(_ actions: [ClientAction], to client: any IMKTextInput) {
        // 候補をマウスで押したら，キーで選んだのと同じに処理して入力先に反映する
        candidatePanel.onChoose = { [weak self, weak client = client as AnyObject] target in
            guard let self, let client = client as? any IMKTextInput else { return }
            self.apply(self.session.choose(target, context: self.context), to: client)
        }
        // 同じ操作の列の中で，消したあとに出し直すウィンドウ(InputSession は案内を消すときなどに hideCandidates を前に足す)．
        // 置く場所はキーを返したあとに決めるので，ここで消すと 1 フレーム消えてから出る．出し直すなら消さずに中身を変える
        let showsCandidatesLater = actions.indices.map { index in
            actions[(index + 1)...].contains { if case .showCandidates = $0 { true } else if case .showLattice = $0 { true } else { false } }
        }
        let showsPredictionLater = actions.indices.map { index in
            actions[(index + 1)...].contains { if case .showPrediction(let shown) = $0 { shown != nil } else { false } }
        }
        let showsReadingLater = actions.indices.map { index in
            actions[(index + 1)...].contains { if case .showReading(let shown) = $0 { shown != nil } else { false } }
        }
        // ほかの入力先がウィンドウを使っているあいだ(この入力先の遅れた処理)は，ウィンドウを出さない．文字の確定や組み立て中の文字はそのまま反映する
        let ownsWindows = windows.isOwned(by: self)
        for (index, action) in actions.enumerated() {
            if !ownsWindows, Self.showsSharedWindow(action) { continue }
            switch action {
            case .commit(let text):
                client.insertText(text, replacementRange: takeReplacement())
            case .setMarkedText(let marked):
                let attributed = Self.attributedString(for: marked)
                markedLength = (marked.text as NSString).length
                markedTail = marked.text.last.map(String.init) ?? ""
                client.setMarkedText(attributed, selectionRange: NSRange(location: (marked.textBeforeCaret as NSString).length, length: 0), replacementRange: takeReplacement())
                // 予測のウィンドウ・候補のウィンドウ・読みのウィンドウは組み立て中の文字に付いていく(置き直すのはキーを返したあと)
                if prediction.isVisible || candidatePanel.isVisible || reading.isVisible { placesWindows = true }
            case .showCandidates(let panel):
                note.hide()
                showCandidates(.list(panel))
            case .showLattice(let panel):
                note.hide()
                showCandidates(.lattice(panel))
            case .hideCandidates:
                note.hide()
                guard !showsCandidatesLater[index] else { break }
                shownCandidates = nil
                candidatePanel.hide()
            case .requestReconversion:
                // 入力コントローラが入力先の選んでいる文字を読んで再変換する(HajimeInputController.reconvert)
                break
            case .replacePrecedingText(let length):
                // 確定を取り消す: 入力位置の前の確定した文字を，次に出す組み立て中の文字で置き換える(再変換と同じ置き換え)
                let selection = client.selectedRange()
                if selection.location != NSNotFound, selection.location >= length {
                    replacement = NSRange(location: selection.location - length, length: length + selection.length)
                }
            case .awaitCorrections:
                // 入力コントローラが裏で訂正を求め，届いたら変換を直す(HajimeInputController.correctAfterConversion)
                break
            case .openSettings:
                openSettings()
            case .openWordRegistration(let word, let reading):
                // 入力していなければ，入力先で選んでいる文字を登録する
                let registered = word ?? HajimeInputController.selectedWord(of: client) ?? ""
                openWordRegistration(registered, reading ?? (registered.isEmpty ? "" : readingOf(registered) ?? ""))
            case .openUserDictionary:
                openWordRegistration("", "")
            case .openMenu:
                // 入力コントローラが入力位置に入力メニューを出す(HajimeInputController.handle)
                break
            case .sendKey(let event):
                keySender.send(event, to: client)
            case .runCommand(let command):
                // 確定したときの設定にまだあり，使う設定のときだけ動かす(Windows の EngineService と同じ)
                guard settings.current.launcherCommands, settings.current.commands.contains(command) else { break }
                runCommand(command)
            case .showHandwriting:
                // ウィンドウはフォーカスを奪わないので，選んだときも入力先は開いたときのまま(入力先から外れたらウィンドウを閉じる)
                handwriting.show(caret: caretRect(of: client), owner: self) { [weak self] text in
                    guard let self else { return }
                    self.apply(self.session.insert(text), to: client)
                }
            case .showPalette(let shown):
                // パレットのウィンドウはアプリで 1 つなので，マウスの操作は今キーを受けている入力先のセッションに渡す
                palette.onTarget = { [weak self, weak client = client as AnyObject] target in
                    guard let self, let client = client as? any IMKTextInput else { return }
                    self.apply(self.session.palette(target, context: self.context), to: client)
                }
                palette.show(shown, caret: caretRect(of: client), theme: ThemeChoice(settings.current), cellSize: settings.current.paletteCellSize,
                             scale: settings.current.paletteScale)
            case .hidePalette:
                palette.hide()
            case .toggleLiveConversion:
                do {
                    try settings.update { $0.liveConversion.toggle() }
                } catch {
                    logger.error("ライブ変換の設定を保存できませんでした: \(String(describing: error), privacy: .public)")
                }
            case .showNote(let shown):
                note.show(shown, caret: caretRect(of: client), theme: ThemeChoice(settings.current))
                // 読みのウィンドウを出していれば，案内に重ならないよう置き直す
                if shownReading != nil { placesWindows = true }
            case .showPrediction(let shown):
                // 候補のウィンドウを出す・消す操作では触らず，これだけで出し入れする
                if let shown {
                    showPrediction(shown)
                } else if !showsPredictionLater[index] {
                    shownPrediction = nil
                    prediction.hide()
                }
            case .showReading(let shown):
                // 候補のウィンドウを出す・消す操作では触らず，これだけで出し入れする
                if let shown {
                    showReading(shown)
                } else if !showsReadingLater[index] {
                    shownReading = nil
                    reading.hide()
                }
            case .showModeIndicator(let mode):
                modeIndicator.show(mode, learningPaused: settings.current.learningPaused, caret: caretRect(of: client), theme: ThemeChoice(settings.current),
                                   duration: settings.current.modeIndicatorDuration)
                // 読みのウィンドウを出していれば，モード表示に重ならないよう置き直す
                if shownReading != nil { placesWindows = true }
            case .selectMode(let mode):
                client.selectMode(mode == .japanese ? AppIdentity.japaneseModeID : AppIdentity.directModeID)
            case .selectInputStyle(let style):
                do {
                    try settings.update { $0.inputStyle = style }
                    // 切り替えたことを入力位置の近くに出す
                    if settings.current.showsModeIndicator {
                        modeIndicator.show(style, caret: caretRect(of: client), theme: ThemeChoice(settings.current), duration: settings.current.modeIndicatorDuration)
                    }
                } catch {
                    logger.error("入力方式を保存できませんでした: \(String(describing: error), privacy: .public)")
                }
            }
        }
        if placesWindows {
            placesWindows = false
            schedulePlacement(for: client)
        }
    }

    /// 候補・予測・読み・案内のウィンドウ(入力先のあいだで共有するウィンドウ)を出す操作か
    private static func showsSharedWindow(_ action: ClientAction) -> Bool {
        switch action {
        case .showCandidates, .showLattice, .showNote: true
        case .showPrediction(let shown): shown != nil
        case .showReading(let shown): shown != nil
        default: false
        }
    }

    /// 出している(出す)候補のウィンドウの中身
    private enum ShownCandidates {
        case list(CandidatePanel)
        case lattice(LatticePanel)
    }

    /// 出している(出す)候補のウィンドウと予測のウィンドウの中身．置く場所が決まったときに出す・置き直すのに使う
    private var shownCandidates: ShownCandidates?
    private var shownPrediction: Prediction?
    /// 出している(出す)読みのウィンドウの読み
    private var shownReading: String?
    /// 今の apply で，キーを返したあとにウィンドウを置く場所を問い合わせるか
    private var placesWindows = false
    /// 置く場所の問い合わせの世代．続けて打ったときは最後の 1 回だけ問い合わせ，古い結果で置き直さない
    private var placementGeneration = 0
    /// 最後に候補のウィンドウ・予測のウィンドウを置いた場所(次の場所が決まるまで，出ているウィンドウの中身はここで変える)
    private var candidateCaret: NSRect?
    private var predictionTail: NSRect?
    private var readingLine: NSRect?

    /// 候補のウィンドウの中身を変える．出ていれば前の場所ですぐ変え，場所はキーを返したあとに問い合わせて置き直す．
    /// 出ていなければ，場所が決まるまで出さない(見当違いの場所に一瞬出ないように)
    private func showCandidates(_ shown: ShownCandidates) {
        shownCandidates = shown
        if candidatePanel.isVisible, let candidateCaret { display(shown, caret: candidateCaret) }
        placesWindows = true
    }

    /// 予測のウィンドウの中身を変える．出し方は候補のウィンドウと同じ
    private func showPrediction(_ shown: Prediction) {
        shownPrediction = shown
        if prediction.isVisible, let predictionTail {
            prediction.show(shown, tail: predictionTail, candidates: candidatePanel.placedSide, theme: ThemeChoice(settings.current),
                            fontSize: settings.current.candidateFontSize)
        }
        placesWindows = true
    }

    /// 読みのウィンドウの中身を変える．出し方は候補のウィンドウと同じ(出ていれば前の場所ですぐ変え，場所はキーを返したあとに決める)
    private func showReading(_ shown: String) {
        shownReading = shown
        if reading.isVisible, let readingLine {
            reading.show(shown, line: readingLine, occupied: occupiedFrames, theme: ThemeChoice(settings.current))
        }
        placesWindows = true
    }

    /// 出しているほかのウィンドウ(候補のウィンドウ・語の意味の吹き出し・予測のウィンドウ・案内・モード表示)の長方形．読みのウィンドウをこれらに重ねずに置く
    private var occupiedFrames: [NSRect] {
        candidatePanel.frames + [prediction.frame, note.frame, modeIndicator.frame].compactMap { $0 }
    }

    /// 組み立て中の文字の行の長方形．左端は組み立て中の文字の頭，上下は頭の行の上から最後の行の下まで
    /// (何行かに折り返していても，読みのウィンドウを組み立て中の文字に重ねない)．アプリが位置を教えなければ .zero
    private static func compositionLine(start: NSRect, end: NSRect) -> NSRect {
        guard start != .zero else { return .zero }
        let lines = [start, end].filter { $0 != .zero }
        let bottom = lines.map(\.minY).min() ?? start.minY
        let top = lines.map(\.maxY).max() ?? start.maxY
        return NSRect(x: start.minX, y: bottom, width: max(start.width, 1), height: top - bottom)
    }

    private func display(_ shown: ShownCandidates, caret: NSRect) {
        switch shown {
        case .list(let panel):
            candidatePanel.show(panel, caret: caret, theme: ThemeChoice(settings.current), fontSize: settings.current.candidateFontSize,
                                keys: settings.current.keymap, showsHints: settings.current.showsKeyHints)
        case .lattice(let panel):
            candidatePanel.showLattice(panel, caret: caret, theme: ThemeChoice(settings.current), fontSize: settings.current.candidateFontSize,
                                       keys: settings.current.keymap, showsHints: settings.current.showsKeyHints,
                                       shrinkDelay: settings.current.branchShrinkDelay)
        }
    }

    /// ウィンドウを置く場所を，キーを返したあと(入力先のアプリが組み立て中の文字を受け取ったあと)に 1 回だけ問い合わせる．
    /// 入力先への問い合わせは，アプリが組み立て中の文字を並べ終えるまで返らないので，キーの処理の中では待たない
    private func schedulePlacement(for client: any IMKTextInput) {
        placementGeneration &+= 1
        let generation = placementGeneration
        DispatchQueue.main.async { [weak self, weak client = client as AnyObject] in
            MainActor.assumeIsolated {
                guard let self, generation == self.placementGeneration, self.windows.isOwned(by: self),
                      let client = client as? any IMKTextInput else { return }
                self.placeWindows(in: client)
            }
        }
    }

    /// 組み立て中の文字の位置を問い合わせ，候補のウィンドウ・予測のウィンドウ・読みのウィンドウを置く(同じ問い合わせの結果をどれにも使う)
    private func placeWindows(in client: any IMKTextInput) {
        guard shownCandidates != nil || shownPrediction != nil || shownReading != nil else { return }
        // 入力先への問い合わせを先にすべて済ませる．問い合わせのあいだにウィンドウを消す操作が届いても，古い中身で出し直さないよう，
        // 出す中身は問い合わせを終えてから読む
        let start = lineRect(of: client, at: 0)
        var endAttributes: [AnyHashable: Any]?
        let end = markedLength > 1 ? lineRect(of: client, at: markedLength - 1, attributes: &endAttributes) : lineRect(of: client, at: 0, attributes: &endAttributes)
        var left: NSRect?
        if case .list(let panel)? = shownCandidates, let index = panel.anchor {
            left = index == 0 || markedLength <= 1 ? start : index == markedLength - 1 ? end : lineRect(of: client, at: min(max(index, 0), markedLength - 1))
        }
        let tail = shownPrediction == nil ? end : tailRect(of: client, line: end, attributes: endAttributes)
        if let shown = shownCandidates {
            let caret = Self.panelAnchor(start: start, end: end, left: left, markedLength: markedLength)
            if !candidatePanel.isVisible || caret != candidateCaret { display(shown, caret: caret) }
            candidateCaret = caret
        }
        if let shown = shownPrediction {
            // 候補のウィンドウを先に置き，その側(下か上)に重ならないように置く
            let side = candidatePanel.placedSide
            if prediction.isVisible {
                prediction.move(tail: tail, candidates: side)
            } else {
                prediction.show(shown, tail: tail, candidates: side, theme: ThemeChoice(settings.current), fontSize: settings.current.candidateFontSize)
            }
            predictionTail = tail
        }
        if let shown = shownReading {
            // 候補のウィンドウと予測のウィンドウを置いたあとに，それらに重ならない所(ふつうは行の上)に置く
            let line = Self.compositionLine(start: start, end: end)
            reading.show(shown, line: line, occupied: occupiedFrames, theme: ThemeChoice(settings.current))
            readingLine = line
        }
    }

    /// 組み立て中の文字の最後の字の長方形(横は字の幅，縦は行の高さ)．予測のウィンドウをこの右に置く．
    /// 行の長方形(lineRect)は，字の先頭に立つ幅 1 の長方形(IMKTextInput の決まり)で，その右端は最後の字の左端にあたる．
    /// そのまま右に予測のウィンドウを置くと最後の字に重なるので，字の長方形を入力先に問い合わせる．
    /// 教えないアプリでは，入力先の書体(無ければ行の高さ)から字の幅を見積もる
    private func tailRect(of client: any IMKTextInput, line: NSRect, attributes: [AnyHashable: Any]?) -> NSRect {
        guard line != .zero, !markedTail.isEmpty else { return line }
        // 縦書きの行の長方形は，行の幅いっぱいで高さ 1(行と同じ向き)
        let isVertical = line.width > line.height
        let length = (markedTail as NSString).length
        let marked = client.markedRange()
        if marked.location != NSNotFound, marked.length >= length {
            var actual = NSRange(location: NSNotFound, length: 0)
            let rect = client.firstRect(forCharacterRange: NSRange(location: marked.location + marked.length - length, length: length),
                                        actualRange: &actual).standardized
            // 字の長方形を教えるアプリだけ使う(行から離れた答えは使わない)
            let reach = max(line.width, line.height)
            if rect.width > 1, rect.height > 1, rect.insetBy(dx: -reach, dy: -reach).intersects(line) {
                // 縦は候補のウィンドウと同じ行の長方形にそろえる(候補のウィンドウとのあいだを同じ基準で測る)
                return isVertical ? rect : NSRect(x: rect.minX, y: line.minY, width: rect.width, height: line.height)
            }
        }
        guard !isVertical else { return line }
        let font = attributes?[AnyHashable(NSAttributedString.Key.font.rawValue)] as? NSFont
        let advance = font.map { (markedTail as NSString).size(withAttributes: [.font: $0]).width } ?? line.height
        return NSRect(x: line.minX, y: line.minY, width: max(line.width, advance.rounded(.up)), height: line.height)
    }

    /// 出している分岐図が，候補と先の枝を左へ出しているか．矢印キーを表示の向きに効かせるために，キーを渡す前にコアへ知らせる
    var isBranchMirrored: Bool { candidatePanel.isBranchMirrored }

    /// 修飾キーの押し方が変わった(分岐図のキーの案内を，押し続けているあいだだけ出す)
    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        candidatePanel.modifiersChanged(flags)
    }

    func hideWindows() {
        shownCandidates = nil
        shownPrediction = nil
        shownReading = nil
        // ほかの入力先が使っているウィンドウは消さない(前の入力先の遅れた deactivateServer で，今の入力先のウィンドウを消さない)
        guard windows.isOwned(by: self) else { return }
        candidatePanel.hide()
        note.hide()
        prediction.hide()
        reading.hide()
    }

    /// この入力先で開いた手書きのウィンドウを閉じる
    func closeHandwriting() {
        handwriting.close(openedBy: self)
    }

    private static let noReplacement = NSRange(location: NSNotFound, length: 0)

    private func takeReplacement() -> NSRange {
        defer { replacement = nil }
        return replacement ?? Self.noReplacement
    }

    private func caretRect(of client: any IMKTextInput) -> NSRect {
        lineRect(of: client, at: 0)
    }

    /// 組み立て中の文字の index 番目(UTF-16)の字がある行の長方形．アプリが教えなければ .zero
    private func lineRect(of client: any IMKTextInput, at index: Int) -> NSRect {
        var attributes: [AnyHashable: Any]?
        return lineRect(of: client, at: index, attributes: &attributes)
    }

    /// 行の長方形と，その字の属性(書体など)
    private func lineRect(of client: any IMKTextInput, at index: Int, attributes: inout [AnyHashable: Any]?) -> NSRect {
        var rect = NSRect.zero
        attributes = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        return rect
    }

    /// 最後に出した組み立て中の文字の長さ(UTF-16)
    private var markedLength = 0
    /// 最後に出した組み立て中の文字の最後の字．予測のウィンドウを置くときに，字の長方形を問い合わせる範囲と幅の見積もりに使う
    private var markedTail = ""

    /// 候補のウィンドウを置く基準．左端は anchor の字(left．無ければ組み立て中の文字の頭)，上の辺は頭の行の上，下の辺は最後の行の下．
    /// 組み立て中の文字が何行かに折り返しても，ウィンドウを文字に重ねない(下に置くときは最後の行の下，上に置くときは頭の行の上)
    private static func panelAnchor(start: NSRect, end: NSRect, left: NSRect?, markedLength: Int) -> NSRect {
        guard start != .zero, markedLength > 1 else { return start }
        let left = left ?? start
        let lines = [start, end, left].filter { $0 != .zero }
        let bottom = lines.map(\.minY).min() ?? start.minY
        let top = max(start.maxY, bottom)
        return NSRect(x: left == .zero ? start.minX : left.minX, y: bottom, width: max(left.width, 1), height: top - bottom)
    }

    private static func attributedString(for marked: MarkedText) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, segment) in marked.segments.enumerated() {
            var attributes: [NSAttributedString.Key: Any] = [
                // 文節の区切りをアプリに伝える．区切りごとに下線が分かれて見える
                .markedClauseSegment: index,
            ]
            switch segment.style {
            case .reading, .converted:
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            case .focused:
                attributes[.underlineStyle] = NSUnderlineStyle.thick.rawValue
            case .correction:
                attributes[.underlineStyle] = NSUnderlineStyle([.single, .patternDot]).rawValue
            }
            // 別の候補を出しているあいだ，結果がそろった所の字を薄くする(設定 dimsAgreedText．字の色を受け取るアプリだけで効く)
            if segment.mark == .agreed {
                let gray = DefaultSettings.agreedTextGray
                attributes[.foregroundColor] = NSColor(srgbRed: CGFloat((gray >> 16) & 0xFF) / 255, green: CGFloat((gray >> 8) & 0xFF) / 255,
                                                       blue: CGFloat(gray & 0xFF) / 255, alpha: 1)
            }
            result.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return result
    }
}
