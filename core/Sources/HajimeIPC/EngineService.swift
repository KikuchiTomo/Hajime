import Foundation
import HajimeApplication
import HajimeDomain

@MainActor
public final class EngineService {
    public struct ConnectionID: Hashable, Sendable {
        let rawValue: UInt64
    }

    public static let maximumSessionsPerConnection = 64
    public static let maximumSessions = 1024
    /// 手書きのウィンドウを開いているあいだ，DLL が選んだ文字を取りに来る(wake)間隔
    public static let handwritingPollMilliseconds = milliseconds(DefaultSettings.handwritingPollInterval)
    public static let latticeWarmingPollMilliseconds = milliseconds(DefaultSettings.latticeWarmingPollInterval)
    /// 入力中の表示で済ませなかった Zenzai の変換を，打鍵の合間に求めるために DLL に来てもらう間隔
    public static let deferredConversionPollMilliseconds = milliseconds(DefaultSettings.deferredConversionPollInterval)
    /// キーのあとで求めて足す処理(InputSession.followUps)を続けて動かすために，DLL に来てもらう間隔
    public static let followUpPollMilliseconds = milliseconds(DefaultSettings.followUpPollInterval)
    /// 候補のウィンドウを出しているあいだ，DLL がマウスで押した候補を取りに来る間隔
    public static let candidateClickPollMilliseconds = milliseconds(DefaultSettings.candidateClickPollInterval)

    private struct Connection {
        var hasGreeted = false
        var sessions: Set<UInt32> = []
        /// 候補ウィンドウのプロセスからの接続か(実行ファイルを EnginePipeServer・EngineSocketServer が確かめる)．手書きのウィンドウで選んだ文字はこの接続からだけ受ける
        var isCandidateWindow = false
        /// 設定の画面のプロセスからの接続か(実行ファイルを EnginePipeServer・EngineSocketServer が確かめる)．
        /// 設定・辞書・ファイルの要求(WireRequestBody.isForSettingsApp)はこの接続からだけ受ける
        var isSettingsApp = false
        /// コマンド(hajime-ime)からの接続か(実行ファイルを EngineSocketServer が確かめる)．コマンドが使う要求(WireRequestBody.isForCommand)だけを受ける
        var isCommand = false

        func accepts(_ request: WireRequestBody) -> Bool {
            isCommand ? request.isForCommand : isSettingsApp || !request.isForSettingsApp
        }
    }

    /// 開いている手書きのウィンドウ(R-14)．選んだ文字は入れる先のセッションに預け，DLL の wake・activate・次のキーで入れる
    /// (DLL は要求にしか答えられないので，エンジンから入力欄に押し込めない)．
    /// 入れる先はウィンドウを開いたセッションで，ほかのアプリ(セッション)に入力先が移ったらそちらに移す(Windows の手書きの
    /// パネルと同じく，今の入力先に入れる)．DLL は入力欄の中で注目が動くたびに deactivate を送るので，deactivate では閉じない
    private struct Handwriting {
        var session: UInt32
        var chosen: String?
    }

    /// 直近の入力先の種類(Windows の DLL が activate で知らせる)．不具合の報告のために設定の画面から読めるようにする
    public private(set) var targetLog = TargetLog()

    private struct Session {
        let owner: ConnectionID
        let input: InputSession
        /// 候補を手元側(Linux の Fcitx 5 のアドオン)が出すセッションか(openClientSession で開いた)
        var presentsInClient = false
        /// 手元側が候補ウィンドウと同じ画像を自分で描くセッションか(openClientSession の drawsWindow)．
        /// 先の枝を左へ出しているかは，候補ウィンドウではなく手元側が知らせる
        var drawsWindowInClient = false
        var hasSettled = false
        /// 打鍵が止まった時刻．見直すのは，ここから correctionDelay たったとき
        var stoppedAt: ContinuousClock.Instant?
        /// 打鍵が止まったあとに，分岐図の候補を 1 文節ずつ前もって求める残りの手順(InputSession.latticeWarmingSteps)
        var warming: [@MainActor () -> Void] = []
        /// 別のモデルとの合議を進めているか(InputSession.continueFusion)．終えたら warming を決める
        var fuses = false
        /// 分岐図の候補の並べ替えに使う点数を前もって求めているか(InputSession.continueScoring)．warming のあとに進める
        var scores = false
        /// Space で初めに注目する文節の点数を求めているか．合議のあと，warming より先に進める
        var scoresFocused = false
        /// キーのあとで，画面を出してから 1 つずつ求めて足す残りの処理(InputSession.followUps)．次のキーで捨てる
        var followUps: [@MainActor () -> [ClientAction]] = []
        /// 裏で求めている打ち間違いの訂正
        var correction: CorrectionWork?
        /// 打っているあいだに前もって求めている打ち間違いの訂正(見直すときに待たせないため)．次のキーで取り消す
        var prefetch: Task<Void, Never>?
        /// 入力先のアプリの識別子．activate で受け取り，モードを覚えるのに使う
        var application: String?
        /// 入力先が，自動で英数にするゲームか(Settings.isGame)．activate で決める．ゲームのモードはほかのアプリに引き継がない
        var isGame = false
        /// 入力先のアプリが候補を自分で描くか(UILess．フルスクリーンのゲームなど)．描くなら，こちらのウィンドウは出さず，候補の文字を状態に入れて渡す
        var appDrawsCandidates = false
        /// アプリに描いてもらう候補(appDrawsCandidates のときだけ)
        var appCandidates: WireAppCandidates?
        /// 打鍵の合間の Zenzai の変換(performDeferredConversion)が打鍵の間隔より長くかかったか．
        /// true のあいだは合間に求めず，打鍵が止まったときに求める(次の打鍵を待たせない)．入力を終えたら戻す
        var deferredIsSlow = false
        /// 読み直しのチップを出した時刻．rereadingChipLifetime たったら閉じる
        var chipShownAt: ContinuousClock.Instant?
        /// 裏で求めていた変換が届いたか(InputSession.setConversionArrivalHandler)．次の wake で表示を出し直す
        var conversionArrived = false
    }

    /// 打ち間違いの訂正を裏で求めている途中の仕事．求め終わったら result が入り，次の wake で使う
    private struct CorrectionWork {
        enum Purpose {
            /// Space で変換したあとに求めている(.awaitCorrections)．届いたら変換を直す．期限を過ぎたらやめる
            case conversion(deadline: ContinuousClock.Instant)
            /// 打鍵が止まったので見直す．期限を過ぎたらその入力は見直さない
            case review(deadline: ContinuousClock.Instant)
        }

        let id: UInt64
        let purpose: Purpose
        let task: Task<Void, Never>
        /// 求め始めた時刻(記録に使う)
        let started: ContinuousClock.Instant
        var result: [String: [ReadingCorrection]]?
    }

    /// 訂正を求めているあいだ，求め終わったかを見に来てもらう間隔(ミリ秒)．
    /// DLL からエンジンへは要求と応答しか無いので，DLL のタイマーの wake で結果を渡す
    public static let correctionPollMilliseconds: UInt32 = 30
    /// 読み直しで裏の変換を待つあいだ，次に来てもらうまでの時間
    public static let rereadingPollMilliseconds = latticeWarmingPollMilliseconds

    /// 候補を手元側が自分で出すセッション(openClientSession)の作り方と，その候補の指示の送り先．
    /// Linux の Fcitx 5 のアドオンが，候補のウィンドウを入力位置に置けない入力欄(Wayland)で使う(docs/dev/adr/0012-linux.md)．
    /// 手元側の出し方は 2 つある．1 列の一覧(Fcitx 5 の候補の一覧)に出すセッションは makeSession で作り，
    /// 候補ウィンドウと同じ画像を手元側が描くセッション(drawsWindow．Wayland の入力位置のウィンドウ)は makeWindowSession で作る．
    /// makeWindowSession が無ければ，どちらも makeSession で作る
    public struct ClientDisplay {
        let makeSession: () -> InputSession
        let makeWindowSession: (() -> InputSession)?
        let ui: (WireUiCommand) -> Void

        public init(makeSession: @escaping () -> InputSession, makeWindowSession: (() -> InputSession)? = nil, ui: @escaping (WireUiCommand) -> Void) {
            self.makeSession = makeSession
            self.makeWindowSession = makeWindowSession
            self.ui = ui
        }
    }

    private let makeSession: () -> InputSession
    private let settings: any SettingsStoring
    private let ui: (WireUiCommand) -> Void
    /// 無ければ openClientSession を断る(Windows)
    private let clientDisplay: ClientDisplay?
    /// 最後に編集を返したセッションが，候補を手元側で出すものか．セッションを指さない指示(入力方式を切り替えた知らせ)の送り先に使う
    private var lastPresentsInClient = false
    /// 打ち間違いの見直しの結果の記録(CorrectionReport の文．入力の中身は含めない)．Windows はデバッグ出力に流す
    private let log: (String) -> Void
    /// 設定の画面を開く．引数は開くページなどの指示(settingsDictionaryArguments など)．空なら最初のページ
    private let openSettings: (_ arguments: [String]) -> Void
    /// 単語の登録で設定の画面に渡す語と読み．設定の画面が takeWordRegistration で受け取ると消す．
    /// 入力内容なので，引数には入れずエンジンのプロセスの中に持つ
    private var pendingRegistration: (word: String, reading: String)?
    /// コマンドを動かす(R-22)．エンジンのプロセスで動かし，DLL(入力先のアプリの中)には任せない
    private let runCommand: (LauncherCommand) -> Void
    private let hints: (LatticePanel, Settings) -> [WireKeyHint]
    private let listHints: (CandidatePanel, Settings) -> [WireKeyHint]
    /// 分岐図の，操作する場所に置くキーの案内(FooterHints.placed)
    private let placedHints: (LatticePanel, Settings) -> WireBranchHints?
    /// 候補ウィンドウが先の枝を左へ出しているか(branchLayout)．キーを渡す前に InputSession.branchMirrored に入れる
    private var branchMirrored = false
    /// 候補ウィンドウと同じ画像を描く手元側が，先の枝を左へ出しているか(そのセッションを開いた接続からの branchLayout)
    private var clientBranchMirrored = false
    /// 打ち間違いの訂正を別に求めるもの(Zenzai があるとき)．nil なら InputSession が変換器で求める
    private let typoService: (any TypoCorrecting)?
    private let now: () -> ContinuousClock.Instant
    /// 届いた時刻(arrivalTime)を数える起点
    private let startedAt: ContinuousClock.Instant
    private var nextCorrection: UInt64 = 1
    /// 同期の操作(Windows の設定の画面から頼まれる)．無ければ同期の要求に malformed を返す
    let sync: (any SyncControlling)?
    /// リンクした辞書(設定の画面から頼まれる)．無ければリンクした辞書の要求に malformed を返す
    let linkedDictionaries: LinkedDictionaries?
    /// 設定に関わるファイルの読み書き．無ければファイルの要求に malformed を返す
    private let files: (any SettingsFileHandling)?
    /// 追加の語彙(設定の画面から頼まれる)．無ければ追加の語彙の要求に malformed を返す
    private let extraVocabulary: (any ExtraVocabularyManaging)?
    private var isRunningFileWork = false
    /// リンクした辞書のファイルを読む要求を動かしているか．ファイルの読み書きとは別に，同時に 1 つだけ動かす
    private var isRunningLinkedDictionaryWork = false
    private var services: SettingsServices
    /// 設定の画面に分けて返している，学習した内容の一覧
    private var listedLearned: [LearnedEntry] = []
    private var connections: [ConnectionID: Connection] = [:]
    private var sessions: [UInt32: Session] = [:]
    private var nextConnection: UInt64 = 1
    private var nextSession: UInt32 = 1
    /// アプリごとに最後に使ったモード．セッション(DLL を読み込んだアプリ)をまたいでモードを揃えるのにも使う
    private var modeMemory = AppModeMemory()
    /// 今の入力先のセッション．コマンド(hajime-ime)が，入力モードを読み，変える相手．入力先から外れたら nil
    private var activeSession: UInt32?
    private var lastAnchor: WireRect?
    /// 組み立て中の文字全体の位置(DLL が caret で知らせる)．予測のウィンドウを組み立て中の文字の右に置くのに使う．知らせない古い DLL では nil
    private var lastComposition: WireRect?
    private var handwriting: Handwriting?
    /// 候補のウィンドウを出しているセッション．候補ウィンドウで押した候補は，このセッションの次の wake で選ぶ
    private var shownCandidates: UInt32?
    /// 候補ウィンドウでマウスで押した候補(押したときに出ていたセッションと対象)
    private var chosen: (session: UInt32, target: WirePointerTarget)?
    /// 予測のウィンドウを出しているセッション．予測のウィンドウは候補のウィンドウを消す指示(hide)では消えないので，セッションが無くなったときに消す
    private var shownPrediction: UInt32?
    /// 読みのウィンドウ(R-31)を出しているセッション．セッションが無くなったら消す
    private var shownReading: UInt32?
    /// パレット(R-26)を出しているセッション．候補ウィンドウでパレットを操作した対象は，このセッションの次の wake で行う
    private var shownPalette: UInt32?
    /// 候補ウィンドウでパレットを操作した対象(届いた順)．ポインタを動かした・ホイールを回したものも順に渡す
    private var paletteTargets: [(session: UInt32, target: PaletteTarget)] = []

    /// 学んだことと使い方の記録をファイルに書き出す(AzooKeyConverterEngine.flushLearning と UsageStore の flush)
    private let flushLearning: () -> Void
    /// 打っているあいだの変換を裏で求め，キーの処理では待たないか．届いた変換は DLL の次の wake で渡す
    private let defersConversion: Bool

    public init(makeSession: @escaping () -> InputSession, settings: any SettingsStoring, ui: @escaping (WireUiCommand) -> Void,
                openSettings: @escaping (_ arguments: [String]) -> Void, hints: @escaping (LatticePanel, Settings) -> [WireKeyHint] = { _, _ in [] },
                listHints: @escaping (CandidatePanel, Settings) -> [WireKeyHint] = { _, _ in [] },
                placedHints: @escaping (LatticePanel, Settings) -> WireBranchHints? = { _, _ in nil },
                typoService: (any TypoCorrecting)? = nil, now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now },
                sync: (any SyncControlling)? = nil, files: (any SettingsFileHandling)? = nil,
                services: SettingsServices = SettingsServices(), runCommand: @escaping (LauncherCommand) -> Void = { _ in },
                flushLearning: @escaping () -> Void = {}, log: @escaping (String) -> Void = { _ in }, defersConversion: Bool = false,
                clientDisplay: ClientDisplay? = nil, linkedDictionaries: LinkedDictionaries? = nil,
                extraVocabulary: (any ExtraVocabularyManaging)? = nil) {
        self.clientDisplay = clientDisplay
        self.extraVocabulary = extraVocabulary
        self.linkedDictionaries = linkedDictionaries
        self.defersConversion = defersConversion
        self.runCommand = runCommand
        self.flushLearning = flushLearning
        self.services = services
        self.log = log
        self.typoService = typoService
        self.now = now
        self.startedAt = now()
        self.sync = sync
        self.files = files
        self.makeSession = makeSession
        self.settings = settings
        self.ui = ui
        self.openSettings = openSettings
        self.hints = hints
        self.listHints = listHints
        self.placedHints = placedHints
    }

    /// hasGreeted は，版を確かめる挨拶を接続のスレッドで済ませたか(EngineRequestLoop)
    public func connect(isCandidateWindow: Bool = false, isSettingsApp: Bool = false, isCommand: Bool = false, hasGreeted: Bool = false) -> ConnectionID {
        let id = ConnectionID(rawValue: nextConnection)
        nextConnection += 1
        connections[id] = Connection(hasGreeted: hasGreeted, isCandidateWindow: isCandidateWindow, isSettingsApp: isSettingsApp, isCommand: isCommand)
        return id
    }

    public func disconnect(_ id: ConnectionID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        var closedDisplays: Set<Bool> = []
        for session in connection.sessions {
            let removed = sessions.removeValue(forKey: session)
            noteLeft(session)
            removed?.correction?.task.cancel()
            removed?.prefetch?.cancel()
            let presentsInClient = removed?.presentsInClient ?? false
            closedDisplays.insert(presentsInClient)
            closeHandwriting(ofSession: session)
            closePalette(ofSession: session)
            closeWindows(ofSession: session, presentsInClient: presentsInClient)
        }
        for presentsInClient in closedDisplays { display(presentsInClient: presentsInClient)(.hide) }
    }

    public var sessionCount: Int { sessions.count }

    public func handle(_ request: WireRequest, from id: ConnectionID) -> WireResponse {
        Self.fitted(WireResponse(id: request.id, body: body(for: request.body, from: id)))
    }

    /// 送れる大きさの応答はそのまま返し，送れない大きさなら tooLarge に替える(送れない応答を書くと接続が切れるため)
    private static func fitted(_ response: WireResponse) -> WireResponse {
        // 設定の項目は大きくなりうる(ユーザー辞書など)．送れない大きさなら，項目を分けて頼んでもらう．
        // リンクした辞書の一覧はパスの長さと数に上限があるので収まるが，念のため同じに扱う
        switch response.body {
        case .settingsFields, .userDictionary, .learned, .languagePreview, .macroPreview, .linkedDictionaries:
            if fits(response) { return response }
        default:
            return response
        }
        return WireResponse(id: response.id, body: .error(code: .tooLarge))
    }

    private static func fits(_ response: WireResponse) -> Bool {
        guard let data = try? JSONEncoder().encode(response) else { return false }
        return data.count <= WireProtocol.maximumMessageBytes
    }

    /// 要求への答え方．すぐに答えるか，時間のかかる仕事(ファイルの読み書き)を終えてから答えるか
    public enum Reply: Sendable {
        case now(WireResponse)
        /// メインアクターで動かして待つ．重い部分はメインスレッドの外で動くので，待つあいだもほかの要求に答えられる
        case later(@MainActor @Sendable () async -> WireResponse)
    }

    /// 名前付きパイプから来た要求に答える．ファイルの読み書きと，リンクした辞書のファイルを読む要求は .later，ほかは handle と同じ
    public func reply(to request: WireRequest, from id: ConnectionID) -> Reply {
        // 版を確かめていない接続と，設定の画面でない接続から来た設定の要求は，handle が断る
        guard let connection = connections[id], connection.hasGreeted, connection.accepts(request.body) else {
            return .now(handle(request, from: id))
        }
        if let work = linkedDictionaryWork(for: request.body) {
            guard let linkedDictionaries else { return .now(WireResponse(id: request.id, body: .error(code: .malformed))) }
            guard !isRunningLinkedDictionaryWork else { return .now(WireResponse(id: request.id, body: .fileFailed(reason: .busy))) }
            isRunningLinkedDictionaryWork = true
            return .later { [self] in
                defer { isRunningLinkedDictionaryWork = false }
                return Self.fitted(WireResponse(id: request.id, body: await work(linkedDictionaries)))
            }
        }
        if case .installExtraVocabulary(let path) = request.body {
            guard let extraVocabulary else { return .now(WireResponse(id: request.id, body: .error(code: .malformed))) }
            guard !isRunningFileWork else { return .now(WireResponse(id: request.id, body: .fileFailed(reason: .busy))) }
            isRunningFileWork = true
            return .later { [self] in
                defer { isRunningFileWork = false }
                do throws(SettingsFileFailure) {
                    try await extraVocabulary.install(from: path)
                    return WireResponse(id: request.id, body: .extraVocabulary(info: WireExtraVocabularyInfo(extraVocabulary.status)))
                } catch {
                    return WireResponse(id: request.id, body: .fileFailed(reason: WireFileFailure(error)))
                }
            }
        }
        guard let work = fileWork(for: request.body) else { return .now(handle(request, from: id)) }
        guard let files else { return .now(WireResponse(id: request.id, body: .error(code: .malformed))) }
        guard !isRunningFileWork else { return .now(WireResponse(id: request.id, body: .fileFailed(reason: .busy))) }
        isRunningFileWork = true
        return .later { [self] in
            defer { isRunningFileWork = false }
            do throws(SettingsFileFailure) {
                return WireResponse(id: request.id, body: try await work(files))
            } catch {
                return WireResponse(id: request.id, body: .fileFailed(reason: WireFileFailure(error)))
            }
        }
    }

    private func body(for request: WireRequestBody, from id: ConnectionID) -> WireResponseBody {
        guard var connection = connections[id] else { return .error(code: .malformed) }
        if case .hello(let version) = request {
            guard version == WireProtocol.version else { return .error(code: .unsupportedVersion) }
            connection.hasGreeted = true
            connections[id] = connection
            return .hello(protocolVersion: WireProtocol.version)
        }
        guard connection.hasGreeted else { return .error(code: .unsupportedVersion) }
        guard connection.accepts(request) else { return .error(code: .malformed) }
        switch request {
        case .hello, .progress:
            // 進みの問いには，接続のスレッドで答える(EngineRequestLoop)
            return .error(code: .malformed)
        case .openSession, .openClientSession:
            guard connection.sessions.count < Self.maximumSessionsPerConnection, sessions.count < Self.maximumSessions else {
                return .error(code: .tooManySessions)
            }
            let session = nextSession
            nextSession &+= 1
            if nextSession == 0 { nextSession = 1 }
            var presentsInClient = false
            var drawsWindowInClient = false
            if case .openClientSession(let drawsWindow) = request {
                presentsInClient = true
                drawsWindowInClient = drawsWindow == true && clientDisplay?.makeWindowSession != nil
            }
            // 候補を手元側で出すセッションは，その接続を持つ作り(Linux)でだけ開ける
            if presentsInClient, clientDisplay == nil { return .error(code: .malformed) }
            let make = drawsWindowInClient ? clientDisplay?.makeWindowSession : clientDisplay?.makeSession
            let input = (presentsInClient ? make : nil)?() ?? makeSession()
            if defersConversion {
                input.setConversionArrivalHandler { [weak self] in self?.sessions[session]?.conversionArrived = true }
            }
            sessions[session] = Session(owner: id, input: input, presentsInClient: presentsInClient, drawsWindowInClient: drawsWindowInClient)
            connection.sessions.insert(session)
            connections[id] = connection
            return .sessionOpened(session: session, state: state(of: input, application: nil, wakeAfter: nil))
        case .closeSession(let session):
            guard owned(session, by: id) != nil else { return .error(code: .unknownSession) }
            let removed = sessions.removeValue(forKey: session)
            noteLeft(session)
            removed?.correction?.task.cancel()
            removed?.prefetch?.cancel()
            connection.sessions.remove(session)
            connections[id] = connection
            closeHandwriting(ofSession: session)
            closePalette(ofSession: session)
            closeWindows(ofSession: session, presentsInClient: removed?.presentsInClient ?? false)
            return .done
        case .key(let session, let input, let context):
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            activeSession = session
            return key(input, context: context, session: session, current: current)
        case .setMode(let session, let mode):
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            cancelCorrections(of: session)
            let actions = current.input.setMode(InputMode(mode))
            rememberMode(of: current)
            return edit(actions, handled: true, session: session, anchor: lastAnchor)
        case .activate(let session, let wire):
            guard var current = owned(session, by: id) else { return .error(code: .unknownSession) }
            activeSession = session
            cancelCorrections(of: session)
            current.application = wire.applicationId
            sessions[session]?.application = wire.applicationId
            if let target = wire.target {
                targetLog.record(TargetRecord(target, application: wire.applicationId))
                setAppDrawsCandidates(target.drawsCandidates, session: session)
            }
            // 除外設定で決めたモードにする．決めていなければ，どのアプリでも最後に使ったモードにそろえる
            // (macOS は OS がモードを 1 つだけ持つ．Windows はアプリごとにセッションがあるので，ここでそろえる)．
            // DLL はアプリ(スレッド)に入力先が移ったときだけ送るので，macOS と違って同じアプリの中の移動は除かなくてよい
            let record = wire.target.map { TargetRecord($0, application: wire.applicationId) }
            let windowClass = record?.windowClass
            let fullScreen = record?.exclusiveFullScreen
            current.isGame = settings.current.isGame(application: wire.applicationId, windowClass: windowClass, exclusiveFullScreen: fullScreen)
            sessions[session]?.isGame = current.isGame
            let profile = settings.current.modeProfile(forApplication: wire.applicationId, windowClass: windowClass, exclusiveFullScreen: fullScreen)
            var actions: [ClientAction] = []
            if let mode = modeMemory.mode(entering: wire.applicationId, profile: profile) ?? modeMemory.lastMode, mode != current.input.mode {
                // OS の入力モード(Windows の OPENCLOSE)も合わせて変える
                actions = current.input.setMode(mode) + [.selectMode(mode)]
            }
            // 移ったアプリのモードを先に覚える．前のアプリの deactivate より先に届いても，次のアプリがこのモードにそろう
            rememberMode(of: current)
            // 手書きのウィンドウを開いているあいだに入力先が移ったら，選んだ文字はこちらに入れる．もう選んでいれば今入れる
            // (パスワードなどの秘密の欄には入れず，入れる先は前の入力先のままにする)
            if !wire.isSecure { actions += retargetHandwriting(to: session, current: current) }
            return edit(actions, handled: true, session: session, anchor: wire.caret ?? lastAnchor)
        case .deactivate(let session, let leaves):
            // 同じアプリの別の欄に移っただけなら，activate は来ない．入力欄でない所から戻ったときも，ここで入力先に戻す
            defer { if leaves != false { noteLeft(session) } else if owned(session, by: id) != nil { activeSession = session } }
            return leave(session, by: id) { $0.deactivate() }
        case .abandon(let session, let shown, let leaves):
            defer { if leaves == true { noteLeft(session) } }
            return leave(session, by: id) { $0.abandon(shown: shown) }
        case .keyReleased(let session, let input, let context):
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            return keyReleased(input, context: context, session: session, current: current)
        case .wake(let session, let context):
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            return wake(session: session, current: current, context: context)
        case .reconvert(let session, let text, let reading, let context):
            // 再変換．DLL が入力先の選んでいる文字と，OS の機能で求めた読み(IFELanguage)を送ってくる
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            if let caret = context.caret { lastAnchor = caret }
            let actions = current.input.reconvert(text, reading: reading, context: InputContext(context, settings: settings.current))
            return edit(actions, handled: true, session: session, anchor: context.caret ?? lastAnchor)
        case .requestReconversion(let session, let context):
            // 入力メニューの「再変換」．再変換のキーと同じ答え(確定を取り消した変換か，選んでいる文字の求め)を返す
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            if let caret = context.caret { lastAnchor = caret }
            return edit(context.isSecure ? leaveForSecureField(session, input: current.input)
                            : current.input.requestReconversion(context: InputContext(context, settings: settings.current)),
                        handled: true, session: session, anchor: context.caret ?? lastAnchor)
        case .openHandwriting(let session, let context):
            // 入力メニューの「手書き入力」．キーの「手書き入力」と同じく，組み立て中の文字を確定してからウィンドウを開く
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            if let caret = context.caret { lastAnchor = caret }
            return edit(context.isSecure ? leaveForSecureField(session, input: current.input) : current.input.openHandwriting(),
                        handled: true, session: session, anchor: context.caret ?? lastAnchor)
        case .openPalette(let session, let context):
            // 入力メニューの「絵文字と記号」(R-26)．macOS の入力メニューと同じく，組み立て中の文字を確定し，前に見ていた種類で開く
            guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
            if let caret = context.caret { lastAnchor = caret }
            return edit(context.isSecure ? leaveForSecureField(session, input: current.input) : current.input.openPalette(),
                        handled: true, session: session, anchor: context.caret ?? lastAnchor)
        case .caret(let session, let rect, let composition):
            guard owned(session, by: id) != nil else { return .error(code: .unknownSession) }
            lastAnchor = rect
            lastComposition = composition
            display(of: session)(.move(anchor: rect, composition: composition))
            return .done
        case .handwritingChosen(let text):
            guard connection.isCandidateWindow, Self.isValidHandwritingText(text) else { return .error(code: .malformed) }
            handwriting?.chosen = text
            return .done
        case .branchLayout(let mirrored):
            // 候補ウィンドウが，先の枝を左へ出しているか(ウィンドウの右に入らないときは左右に反転する)を知らせた．
            // 矢印キーを表示の向きに効かせるために，次のキーから InputSession に渡す(知らせない前の版の候補ウィンドウでは false のまま)
            // 候補ウィンドウと同じ画像を手元側が描くセッションでは，そのセッションを開いた接続から受ける
            if connection.isCandidateWindow {
                branchMirrored = mirrored
            } else if connection.sessions.contains(where: { sessions[$0]?.drawsWindowInClient == true }) {
                clientBranchMirrored = mirrored
            } else {
                return .error(code: .malformed)
            }
            return .done
        case .announce(let text):
            // 候補ウィンドウと同じ画像を手元側が描くセッション(Linux の Wayland の入力位置のウィンドウ)は，スクリーンリーダーの API を持たない．
            // 読み上げてもらう文を，そのセッションを開いた接続から受けて，読み上げの API を持つ候補ウィンドウに渡す
            guard connection.sessions.contains(where: { sessions[$0]?.drawsWindowInClient == true }) else {
                return .error(code: .malformed)
            }
            ui(.announce(text: text))
            return .done
        case .chooseCandidate(let target):
            // 候補ウィンドウで候補を押した．押したときに候補を出していたセッションの次の wake で，キーで選んだのと同じに処理する
            // 候補を手元側で出すセッションでは，そのセッションを開いた接続(Fcitx 5 の候補の一覧で押した)から受ける
            guard let session = shownCandidates else { return .error(code: .malformed) }
            let fromOwner = sessions[session]?.presentsInClient == true && connection.sessions.contains(session)
            guard connection.isCandidateWindow || fromOwner else { return .error(code: .malformed) }
            chosen = (session, target)
            return .done
        case .choosePalette(let target):
            // 候補ウィンドウでパレットを操作した．出していたセッションの次の wake で，キーと同じに処理する
            guard connection.isCandidateWindow, let session = shownPalette else { return .error(code: .malformed) }
            guard let target = PaletteTarget(target) else { return .done }
            paletteTargets.append((session, target))
            if paletteTargets.count > DefaultSettings.maximumPendingPaletteTargets { paletteTargets.removeFirst() }
            return .done
        case .handwritingClosed:
            guard connection.isCandidateWindow else { return .error(code: .malformed) }
            if handwriting?.chosen == nil { handwriting = nil }
            return .done
        case .readSettings:
            return .settings(settings: snapshot)
        case .menu(let command):
            // 入力メニュー(言語バーの項目)で選んだ操作．キー設定の表の同じコマンドと同じに扱う
            switch command {
            case .toggleLiveConversion:
                perform(.toggleLiveConversion)
            case .openSettings:
                perform(.openSettings)
            case .openUserDictionary:
                perform(.openUserDictionary)
            case .toggleLearningPause:
                toggleLearningPause()
            }
            return .done
        case .openWordRegistration(let text, let reading):
            // 入力メニューの「単語の登録…」かキーで，DLL が入力先の選んでいる文字(と OS の機能で求めた読み)を送ってくる
            guard !connection.isCandidateWindow, !connection.isSettingsApp else { return .error(code: .malformed) }
            perform(.openWordRegistration(word: String(text.prefix(DefaultSettings.maximumUserDictionaryWordLength)),
                                          reading: String((reading ?? "").prefix(DefaultSettings.maximumUserDictionaryReadingLength))))
            return .done
        case .readControlStatus:
            return controlStatus
        case .selectMode(let mode):
            return selectMode(mode)
        case .takeWordRegistration:
            // 一度渡したら消す
            let pending = pendingRegistration
            pendingRegistration = nil
            return .wordRegistration(word: pending?.word, reading: pending?.reading)
        case .readSettingsFields(let names, let defaults):
            // 起動したときに脇に置いた設定のファイルは，設定の画面に一度だけ知らせる(答えたら忘れる)
            if names == [SettingsFields.setAsideFileName] {
                let name = services.setAsideSettingsFile
                services.setAsideSettingsFile = nil
                return fields { () throws(SettingsFields.Failure) in try SettingsFields.setAsideFile(name) }
            }
            if names == [SettingsFields.modelStatusesName] {
                return fields { () throws(SettingsFields.Failure) in try SettingsFields.modelStatuses(services.modelStatuses()) }
            }
            if connection.isCommand, names.isEmpty {
                return fields { () throws(SettingsFields.Failure) in try SettingsFields.summary(settings.current) }
            }
            return fields { () throws(SettingsFields.Failure) in
                let read = try SettingsFields.read(defaults ? DefaultSettings.settings : settings.current, names: names)
                return try SettingsFields.addingAutomaticJinenModel(services.automaticJinenModel(), to: read, names: names)
            }
        case .writeSettingsFields(let values):
            return fields { () throws(SettingsFields.Failure) in
                // 重ねるのは update の中．起動したときに開けなかった設定のファイルは update が先に読むので，外で重ねると，そのファイルの設定を既定値で上書きする
                var names: [String]?
                do {
                    try settings.update { current in
                        let merged = connection.isCommand ? try? SettingsFields.mergeFromCommand(values, into: current)
                            : try? SettingsFields.merge(values, into: current)
                        guard let merged else { return }
                        current = merged.settings
                        names = merged.names
                    }
                } catch {
                    throw .malformed
                }
                guard let names else { throw .malformed }
                return try SettingsFields.read(settings.current, names: names)
            }
        case .readKeymapPreset(let preset):
            return fields { () throws(SettingsFields.Failure) in try SettingsFields.keymapPreset(named: preset) }
        case .resetLearning:
            services.resetLearning()
            return .done
        case .readLearned(let offset, let limit):
            // 一覧は頼まれるたびに作り直さず，初めのページを頼まれたときのものを分けて返す(途中で並びが変わって抜けたり重なったりしないように)
            guard let learned = services.learned else { return .error(code: .malformed) }
            if offset == 0 { listedLearned = learned.entries() }
            let start = min(Int(offset), listedLearned.count)
            let end = min(start + min(Int(limit), Self.maximumLearnedPage), listedLearned.count)
            let page = listedLearned[start..<end].map { WireLearnedEntry($0) }
            return .learned(entries: page, total: UInt32(clamping: listedLearned.count))
        case .removeLearned(let entries):
            guard let learned = services.learned else { return .error(code: .malformed) }
            learned.remove(entries.map(\.entry))
            listedLearned = []
            return .done
        case .readUsage:
            return usage
        case .resetUsage:
            services.usage?.reset()
            return usage
        case .resetPaletteHistory:
            services.resetPaletteHistory()
            return .done
        case .previewLanguage(let text, let precedingText):
            let words = services.previewLanguage(text, precedingText)
            return .languagePreview(words: words.map { WirePreviewWord(typed: $0.typed, shown: $0.shown, language: $0.language.rawValue) })
        case .previewMacros(let text, let reading, let pattern):
            return .macroPreview(results: services.previewMacros(text, reading, pattern))
        case .readUserDictionary(let offset, let limit):
            let entries = settings.current.userDictionary
            let start = min(Int(offset), entries.count)
            let end = min(start + min(Int(limit), Self.maximumDictionaryPage), entries.count)
            return .userDictionary(entries: entries[start..<end].map { WireDictionaryEntry($0) },
                                   total: UInt32(clamping: entries.count))
        case .addUserDictionaryEntry(let entry):
            var result = UserDictionaryEditing.AddResult.invalid
            do {
                try settings.update {
                    let wanted = entry.entry
                    result = UserDictionaryEditing.add(reading: wanted.reading, word: wanted.word, wordClass: wanted.wordClass, comment: wanted.comment,
                                                       to: &$0.userDictionary)
                }
            } catch {
                return .error(code: .malformed)
            }
            return .dictionaryAdded(result: WireDictionaryAddResult(result))
        case .removeUserDictionaryEntry(let entry):
            do {
                try settings.update { UserDictionaryEditing.remove([entry.entry], from: &$0.userDictionary) }
            } catch {
                return .error(code: .malformed)
            }
            return .done
        case .mergeUserDictionary(let wanted):
            var added = 0
            do {
                try settings.update {
                    added = UserDictionaryEditing.merge(wanted.map(\.entry), into: &$0.userDictionary)
                }
            } catch {
                return .error(code: .malformed)
            }
            return .dictionaryMerged(added: UInt32(clamping: added))
        case .checkKeymap(let values):
            do {
                return .keymapReport(report: try SettingsFields.keymapReport(values))
            } catch {
                return .error(code: .malformed)
            }
        case .checkCustomTheme(let text):
            // カスタムテーマの読みやすさ(文字と背景のコントラスト)．テーマは設定のファイルと同じ形の JSON
            guard let theme = try? JSONDecoder().decode(CustomTheme.self, from: Data(text.utf8)) else { return .error(code: .malformed) }
            return .themeReport(issues: theme.lowContrastPairs.map { pair in
                WireContrastIssue(pair: WireContrastPair(pair), ratio: theme.contrastRatio(of: pair), minimum: pair.minimum)
            })
        case .readSymbolItems(let kind):
            // 記号のページの一覧．既定の決まりに利用者の決まりを重ねる(macOS の SymbolsPage と同じ表)
            let items = SymbolRuleEditing.items(SymbolRule.Kind(kind), in: settings.current)
            return .symbolItems(items: items.map(WireSymbolItem.init))
        case .saveSymbolRule(let kind, let input, let output, let isEnabled, let replacing):
            let rule = SymbolRule(kind: SymbolRule.Kind(kind), input: input, output: output, isEnabled: isEnabled)
            guard rule.isValid else { return .symbolSaved(result: .invalid) }
            var saved = false
            do {
                try settings.update { saved = SymbolRuleEditing.save(rule, replacing: replacing, in: &$0) }
            } catch {
                return .error(code: .malformed)
            }
            return .symbolSaved(result: saved ? .saved : .full)
        case .removeSymbolRules(let kind, let inputs):
            // 既定の決まりは重ねた分を外して既定に戻し，足した決まりは消す(macOS の SymbolsPage の削除と同じ)
            let kind = SymbolRule.Kind(kind)
            let removed = Set(inputs)
            do {
                try settings.update { $0.symbolRules.removeAll { $0.kind == kind && removed.contains($0.input) } }
            } catch {
                return .error(code: .malformed)
            }
            return .done
        case .readSync, .setSyncFolder, .setSyncEnabled, .setSyncScope, .setSyncLocalField, .syncNow:
            return syncResponse(for: request) ?? .error(code: .malformed)
        case .readTargets:
            // 利用者がゲームなどの不具合を報告するときに，設定の画面から写す．新しいものから並べる
            return .targets(targets: targetLog.records.reversed().map(WireTargetEntry.init))
        case .readLinkedDictionaries, .addLinkedDictionary, .removeLinkedDictionary, .setLinkedDictionaryEnabled, .reloadLinkedDictionaries:
            return linkedDictionaryResponse(for: request) ?? .error(code: .malformed)
        case .readExtraVocabulary:
            guard let extraVocabulary else { return .error(code: .malformed) }
            return .extraVocabulary(info: WireExtraVocabularyInfo(extraVocabulary.status))
        case .removeExtraVocabulary:
            guard let extraVocabulary else { return .error(code: .malformed) }
            do { try extraVocabulary.remove() } catch { return .fileFailed(reason: WireFileFailure(error)) }
            return .extraVocabulary(info: WireExtraVocabularyInfo(extraVocabulary.status))
        case .installExtraVocabulary, .importDictionary, .removeDictionary, .importAssociationDictionary, .removeAssociationDictionary, .previewImport, .importUserDictionary, .exportUserDictionary,
             .exportSettings, .importSettings, .importProfileRules, .exportProfileRules, .importRuleList, .exportRuleList, .readKeymapFile, .exportKeymap:
            // ファイルの読み書きは reply で受ける(時間がかかるので，答えるのを待つ形にする)
            return .error(code: .malformed)
        case .writeSettings(let wanted):
            do {
                try settings.update { current in
                    if let theme = ThemePreference(rawValue: wanted.theme) { current.theme = theme }
                    if let style = InputStyle(rawValue: wanted.inputStyle) { current.inputStyle = style }
                    current.liveConversion = wanted.liveConversion
                    current.showsModeIndicator = wanted.showsModeIndicator
                    current.showsKeyHints = wanted.showsKeyHints
                    current.candidateFontSize = wanted.candidateFontSize
                    current.clampToValidRanges()
                }
            } catch {
                return .error(code: .malformed)
            }
            return .settings(settings: snapshot)
        }
    }

    /// ユーザー辞書を 1 回で読む語の数の上限．1 語の大きさの上限から，応答がメッセージの上限に収まる数にする
    /// 設定の画面(hajime-settings.exe)をユーザー辞書の登録した単語のページで開く引数
    public static let settingsDictionaryArguments = ["--page", "dictionary"]
    /// あわせて渡すと，設定の画面が takeWordRegistration で受け取った語と読みを登録の欄に入れる
    public static let settingsRegistrationArgument = "--register-word"
    public static let maximumDictionaryPage = 500
    /// 学習した内容を 1 回で返す数の上限．文の全体を覚えた語句もあるので，ユーザー辞書より少なくする
    public static let maximumLearnedPage = 200

    private var usage: WireResponseBody {
        guard let counts = services.usage?.counts else { return .error(code: .malformed) }
        guard let data = try? JSONEncoder().encode(counts), let values = String(data: data, encoding: .utf8) else { return .error(code: .malformed) }
        return .usage(values: values, firstCandidateRate: counts.firstCandidateRate)
    }

    private func fields(_ make: () throws(SettingsFields.Failure) -> String) -> WireResponseBody {
        do {
            return .settingsFields(values: try make())
        } catch {
            return .error(code: .malformed)
        }
    }

    public var snapshot: WireSettingsSnapshot {
        let current = settings.current
        return WireSettingsSnapshot(theme: current.theme.rawValue, inputStyle: current.inputStyle.rawValue, liveConversion: current.liveConversion,
                                    showsModeIndicator: current.showsModeIndicator, showsKeyHints: current.showsKeyHints,
                                    candidateFontSize: current.candidateFontSize, handwriting: current.handwriting, palette: current.palette,
                                    learningPaused: current.learningPaused)
    }

    /// セッションの今のモードを，入力先のアプリのモードとして覚える．キーで切り替えたモードも，ほかのアプリに移る前に覚えておく
    /// (アプリを移ると，前のアプリの deactivate より先に次のアプリの activate が届くことがある)
    private func rememberMode(of current: Session) {
        modeMemory.record(current.input.mode, application: current.application, isGame: current.isGame)
    }

    private func noteLeft(_ session: UInt32) {
        if activeSession == session { activeSession = nil }
    }

    /// 今の入力先の入力モード．今の入力先で使われていなければ nil
    private var controlStatus: WireResponseBody {
        .controlStatus(version: services.version, mode: activeSession.flatMap { sessions[$0] }.map { WireInputMode($0.input.mode) })
    }

    /// コマンドから頼まれた入力モードに変えるよう，入力先の側に頼む．組み立て中の文字を確定するのは入力先の側なので，ここでは変えない
    /// (入力先の側が setMode で知らせてくる)．変わったかは，コマンドが readControlStatus で確かめる．
    /// 入力先の側に頼む口があるのは Linux だけ(Windows のコマンドは，OS の入力モードを直接変える)
    private func selectMode(_ mode: WireInputMode) -> WireResponseBody {
        guard let clientDisplay else { return .error(code: .malformed) }
        // もうそのモードなら頼まない(頼むと，組み立て中の文字が確定する)
        if let current = activeSession.flatMap({ sessions[$0] }), WireInputMode(current.input.mode) != mode { clientDisplay.ui(.selectMode(mode: mode)) }
        return controlStatus
    }

    private func owned(_ session: UInt32, by id: ConnectionID) -> Session? {
        guard let current = sessions[session], current.owner == id else { return nil }
        return current
    }

    private func key(_ input: WireKeyInput, context wire: WireFieldContext, session: UInt32, current: Session) -> WireResponseBody {
        let context = InputContext(wire, settings: settings.current)
        if let caret = wire.caret { lastAnchor = caret }
        if let draws = wire.appDrawsCandidates { setAppDrawsCandidates(draws, session: session) }
        guard var event = KeyEvent(input) else {
            return .edit(handled: false, operations: [], state: state(of: current.input, application: current.application, isGame: current.isGame, wakeAfter: nil))
        }
        // 次のキーが来たら，前のキーの並びの訂正は要らない(待たせていた変換も InputSession がやめる)．
        // 前もって求めていた分も途中でやめる(途中までの探索は訂正を求めるものが覚えていて，次に使う)
        cancelCorrections(of: session)
        sessions[session]?.prefetch?.cancel()
        sessions[session]?.prefetch = nil
        current.input.branchMirrored = current.drawsWindowInClient ? clientBranchMirrored : branchMirrored
        if context.isSecure { dropPendingWork(of: session) }
        // キーを受けた時刻を知らせない DLL・アドオンでは，届いた時刻で同時打鍵を判定する
        if event.pressedAt == nil { event.pressedAt = arrivalTime() }
        let result = input.setsMode.map { current.input.handleModeKey(to: InputMode($0), context: context) } ?? current.input.handle(event, context: context)
        let actions = didProcessKey(result.actions, session: session, current: current, context: context)
        sessions[session]?.stoppedAt = now()
        return edit(actions, handled: result.handled, session: session, anchor: lastAnchor)
    }

    /// キーを離した．親指シフト入力で，決まっていない打鍵を待たずに決めるのに使う．キーはアプリに渡す
    private func keyReleased(_ input: WireKeyInput, context wire: WireFieldContext, session: UInt32, current: Session) -> WireResponseBody {
        let context = InputContext(wire, settings: settings.current)
        var actions: [ClientAction] = []
        if !context.isSecure, var event = KeyEvent(input) {
            if event.pressedAt == nil { event.pressedAt = arrivalTime() }
            let decided = current.input.release(event)
            if !decided.isEmpty { actions = didProcessKey(decided, session: session, current: current, context: context) }
        }
        return edit(actions, handled: false, session: session, anchor: lastAnchor)
    }

    /// キーが届いた時刻(ミリ秒．32 ビットで一周する)
    private func arrivalTime() -> UInt32 {
        UInt32(truncatingIfNeeded: Int64((now() - startedAt) / .milliseconds(1)))
    }

    /// 同時打鍵の判定時間の残り(ミリ秒)．決まっていない打鍵が無ければ nil
    private func thumbShiftRemaining(_ current: Session) -> UInt32? {
        guard let wait = current.input.thumbShiftWait else { return nil }
        let elapsed = current.stoppedAt.map { Int((now() - $0) / .milliseconds(1)) } ?? 0
        return UInt32(clamping: max(wait - elapsed, 0))
    }

    /// キーを処理したあとの始末．打鍵が止まったあとの処理を初めからやり直し，続けて求めるものを決める
    private func didProcessKey(_ actions: [ClientAction], session: UInt32, current: Session, context: InputContext) -> [ClientAction] {
        rememberMode(of: current)
        // 入力を終えたら，次の入力は短い読みから始まるので，合間の変換をまた試す
        if !current.input.isComposing { sessions[session]?.deferredIsSlow = false }
        sessions[session]?.hasSettled = false
        // 読み直しのチップを操作したら，閉じるまでの時間を数え直す
        sessions[session]?.chipShownAt = now()
        sessions[session]?.warming = []
        sessions[session]?.scores = false
        sessions[session]?.scoresFocused = false
        // 合議を終える前に出した一覧は，続けて求め，合議の候補を後ろに足す
        sessions[session]?.fuses = current.input.awaitsWorkAfterShowing
        sessions[session]?.followUps = current.input.followUps(context: context)
        if actions.contains(.awaitCorrections), let request = current.input.lateCorrectionRequest {
            // 変換はもう出ている．訂正は裏で求め，届いたら次の wake で変換を直す(macOS の HajimeInputController と同じ)
            startCorrections(request, purpose: .conversion(deadline: now() + .seconds(settings.current.lateCorrectionTimeout)), session: session)
        }
        return actions
    }

    private func wake(session: UInt32, current: Session, context wire: WireFieldContext) -> WireResponseBody {
        let context = InputContext(wire, settings: settings.current)
        if let caret = wire.caret { lastAnchor = caret }
        if context.isSecure {
            return edit(leaveForSecureField(session, input: current.input), handled: true, session: session, anchor: lastAnchor)
        }
        var actions: [ClientAction] = []
        actions += takeHandwriting(for: session, current: current)
        let targets = paletteTargets.filter { $0.session == session }
        paletteTargets.removeAll { $0.session == session }
        for pending in targets {
            actions += current.input.palette(pending.target, context: context)
        }
        if let choice = chosen, choice.session == session {
            chosen = nil
            actions += current.input.choose(PointerTarget(choice.target), context: context)
            sessions[session]?.followUps = current.input.followUps(context: context)
        }
        if current.conversionArrived {
            // 裏で求めていた変換が届いた．打っている途中なら，届いた変換で表示を出し直す
            sessions[session]?.conversionArrived = false
            actions += current.input.conversionDidArrive(context: context)
            // 変換を待っていて求められなかった予測は，届いたいま求める
            if current.input.needsFollowUpsAfterArrival { sessions[session]?.followUps = current.input.followUps(context: context) }
        }
        if let remaining = thumbShiftRemaining(current) {
            // 同時打鍵の判定時間が過ぎたら，決まっていなかった打鍵を処理する．過ぎるまでは，ほかの続きの処理を待たせる
            if remaining == 0 {
                actions += didProcessKey(current.input.resolveThumbShift(), session: session, current: current, context: context)
            }
        } else if current.input.awaitsShownScoring {
            // 見えている文節の並べ替えは，ほかの文節の候補を足すより先に済ませる．推論は裏で動かし，終わったかを見るだけにする
            if current.input.prepareWarming() { _ = current.input.continueFusion() }
            if sessions[session]?.conversionArrived == true {
                sessions[session]?.conversionArrived = false
                actions += current.input.conversionDidArrive(context: context)
            }
        } else if let step = sessions[session]?.followUps.first {
            // 画面を出したあとで求めて足す処理を，1 回の wake に 1 つずつ動かす(macOS の HajimeInputController と同じ)
            sessions[session]?.followUps.removeFirst()
            actions += step()
            // 分岐図を出したあとの採点は，続けて裏で求める
            if current.input.awaitsWorkAfterShowing { sessions[session]?.fuses = true }
        } else if current.input.awaitsPrediction, predictionDelay(of: current) == 0 {
            // 打鍵が設定の時間止まったので，予測を出す(打鍵が止まってから出す設定)．訂正や分岐図の先読みより先に出す
            actions += current.input.revealPrediction(context: context)
        } else if let work = current.correction {
            switch work.purpose {
            case .conversion(let deadline):
                if let result = work.result {
                    sessions[session]?.correction = nil
                    let applied = current.input.applyLateCorrections(result, context: context)
                    log(CorrectionReport.outcome("変換後の補正", corrections: result, actions: applied, milliseconds: Self.elapsedMilliseconds(since: work.started, now: now())))
                    actions += applied
                } else if now() >= deadline {
                    // 長くかかるときは求めるのをやめる(変換は出ているので，そのまま使える)
                    log(CorrectionReport.timedOut("変換後の補正", seconds: settings.current.lateCorrectionTimeout))
                    cancelCorrections(of: session)
                }
            case .review(let deadline):
                if let result = work.result {
                    sessions[session]?.correction = nil
                    current.input.provideCorrections(result)
                    let reviewed = current.input.review(context: context)
                    log(CorrectionReport.outcome("見直し", corrections: result, actions: reviewed, milliseconds: Self.elapsedMilliseconds(since: work.started, now: now())))
                    actions += reviewed
                    // 見直しで読みを直したときは，直した読みの候補も前もって求める
                    startWarming(session)
                } else if now() >= deadline {
                    // 求め終わらないときはやめ，この入力は見直したことにする(求め直し続けない)
                    log(CorrectionReport.timedOut("見直し", seconds: settings.current.reviewCorrectionTimeout))
                    cancelCorrections(of: session)
                    current.input.skipReview()
                }
            }
        } else if current.input.awaitsDeferredConversion, !current.deferredIsSlow || settleDelay(of: current) == 0 {
            // 合間の変換が打鍵の間隔より長くかかる入力(長い読み・CPU の推論)では，打鍵が止まってから求める
            let started = now()
            current.input.performDeferredConversion()
            if now() - started > .seconds(DefaultSettings.deferredConversionBudget) { sessions[session]?.deferredIsSlow = true }
            // 打鍵の合間に，Space で出す分岐図の候補も 1 文節ずつ前もって求める．文節の候補は読みごとにためるので，
            // 打ち進めても前の文節の分は使える(打ってすぐ Space を押しても，求めるのは新しい文節の分だけになる)
            startWarming(session)
        } else if current.input.awaitsSettle, settleDelay(of: current) == 0 {
            actions += current.input.settle(context: context)
            sessions[session]?.hasSettled = true
            // 見直しを待つあいだに，Space で出す分岐図の候補を前もって求める(macOS の HajimeInputController と同じ)
            startWarming(session)
        } else if current.fuses {
            // 推論は裏で動かし，wake では終わった推論の結果を受け取って次を始めるだけにする(次のキーを待たせない)
            if current.input.prepareWarming(), current.input.continueFusion() == .finished {
                sessions[session]?.fuses = false
                sessions[session]?.scoresFocused = true
            }
            // 合議を求め終えて第 1 候補が替わったら，この wake で表示を出し直す(次のキーより先に，見えている文を合わせる)
            if sessions[session]?.conversionArrived == true {
                sessions[session]?.conversionArrived = false
                actions += current.input.conversionDidArrive(context: context)
            }
        } else if current.scoresFocused {
            if current.input.continueScoring(focusedOnly: true) == .finished, current.input.preparesWarmingSteps() {
                sessions[session]?.scoresFocused = false
                sessions[session]?.warming = current.input.latticeWarmingSteps
                sessions[session]?.scores = true
            }
        } else if let step = current.warming.first {
            // 要る変換は裏で求め，そろってから 1 歩進める(求めているあいだは，次の wake で聞き直す)
            if current.input.preparesWarming(step) {
                sessions[session]?.warming.removeFirst()
                step()
            }
        } else if startsFusion(current) {
            sessions[session]?.fuses = true
        } else if current.input.awaitsReview, reviewDelay(of: current) == 0 {
            // 訂正は裏で求め，求め終わったあとの wake で見直す(打鍵を待たせない)
            if typoService != nil, let request = current.input.correctionRequest {
                startCorrections(request, purpose: .review(deadline: now() + .seconds(settings.current.reviewCorrectionTimeout)), session: session)
            } else {
                if typoService == nil { log(CorrectionReport.unavailable) }
                actions += current.input.review(context: context)
                startWarming(session)
            }
        } else if current.scores {
            // 見直しと同じときは見直しを先にする．推論は裏で動かし，wake では結果を受け取って次を始めるだけにする
            if current.input.continueScoring() == .finished { sessions[session]?.scores = false }
        } else if rereads(current), rereadingDelay(of: current) == 0 {
            // 見直しまで済んだら，ほかの変換器の結果と比べて，変換が分かれた所を示す．裏で求める変換が届くまでは，次の wake で聞き直す(macOS の HajimeInputController と同じ)
            if elapsed(since: current.stoppedAt) > settings.current.rereadingDelay + DefaultSettings.rereadingPatience {
                current.input.skipRereading()
            } else if case .finished(let shown) = current.input.advanceRereading(context: context) {
                actions += shown
                sessions[session]?.chipShownAt = now()
            }
        } else if current.input.showsRereadingChip, elapsed(since: current.chipShownAt) >= DefaultSettings.rereadingChipLifetime {
            actions += current.input.closeRereadingChip(context: context)
        }
        startPrefetch(session: session)
        return edit(actions, handled: true, session: session, anchor: lastAnchor)
    }

    /// 合議と，そのあとの分岐図の先読みを始める
    private func startWarming(_ session: UInt32) {
        sessions[session]?.warming = []
        sessions[session]?.scores = false
        sessions[session]?.scoresFocused = false
        sessions[session]?.fuses = true
    }

    /// 打鍵が fusionStartDelay 止まったので，止まったときの表示を出す前に合議を始めるか
    private func startsFusion(_ current: Session) -> Bool {
        current.input.awaitsSettle && !current.input.awaitsConversion && current.input.awaitsFusion && fusionDelay(of: current) == 0
    }

    /// 合議を始めるまでの残りの時間(秒)．打鍵から fusionStartDelay たつまで待つ
    private func fusionDelay(of current: Session) -> Double {
        max(DefaultSettings.fusionStartDelay - elapsed(since: current.stoppedAt), 0)
    }

    /// 打鍵が correctionPrefetchDelay 止まったら，見直すときに求める訂正を前もって求め始める(打鍵ごとに 1 回)
    private func startPrefetch(session: UInt32) {
        guard let typoService, let current = sessions[session], current.prefetch == nil, current.correction == nil,
            !current.input.awaitsDeferredConversion, !current.input.awaitsFusion, !current.scoresFocused, prefetchDelay(of: current) == 0,
            let request = current.input.prefetchRequest else { return }
        sessions[session]?.prefetch = Task { @MainActor in
            await typoService.prefetch(forKeys: request.keys, leftContext: request.leftContext)
        }
    }

    private func startCorrections(_ request: (keys: [String], leftContext: String?), purpose: CorrectionWork.Purpose, session: UInt32) {
        guard let typoService else { return }
        cancelCorrections(of: session)
        let id = nextCorrection
        nextCorrection &+= 1
        // 前もって求めている途中なら，それを待ってから求める(同じ並びを二重に求めない)
        let prefetch = sessions[session]?.prefetch
        let task = Task { @MainActor [weak self] in
            await prefetch?.value
            let result = await typoService.corrections(forKeys: request.keys, leftContext: request.leftContext)
            guard !Task.isCancelled, let self, self.sessions[session]?.correction?.id == id else { return }
            self.sessions[session]?.correction?.result = result
        }
        sessions[session]?.correction = CorrectionWork(id: id, purpose: purpose, task: task, started: now())
    }

    /// パスワードなどの秘密の欄で，キーの外の操作(wake・入力メニュー)を受けた．組み立てを終え(InputSession.leaveForSecureField)，
    /// 裏で求めているもの・マウスで押した候補・手書きで選んだ文字を捨てる
    private func leaveForSecureField(_ session: UInt32, input: InputSession) -> [ClientAction] {
        dropPendingWork(of: session)
        return input.leaveForSecureField()
    }

    /// 前の入力のために，あとで行うことにしていた処理をすべて捨てる(秘密の欄に移ったとき)．次の入力欄にも持ち越さない
    private func dropPendingWork(of session: UInt32) {
        cancelCorrections(of: session)
        sessions[session]?.prefetch?.cancel()
        sessions[session]?.prefetch = nil
        sessions[session]?.followUps = []
        sessions[session]?.warming = []
        sessions[session]?.scores = false
        sessions[session]?.scoresFocused = false
        sessions[session]?.fuses = false
        sessions[session]?.conversionArrived = false
        if chosen?.session == session { chosen = nil }
        paletteTargets.removeAll { $0.session == session }
        if handwriting?.session == session { handwriting?.chosen = nil }
    }

    private func cancelCorrections(of session: UInt32) {
        sessions[session]?.correction?.task.cancel()
        sessions[session]?.correction = nil
    }

    /// 裏で求めている訂正がすべて終わるまで待つ(テスト用)
    func waitForCorrections() async {
        for task in sessions.values.compactMap(\.correction?.task) {
            await task.value
        }
    }

    /// wakeOnlyForHandwriting なら，手書きのウィンドウの文字を取りに来るときだけ来てもらう(入力欄から外れた deactivate の答え)
    private func edit(_ actions: [ClientAction], handled: Bool, session: UInt32, anchor: WireRect?, wakeOnlyForHandwriting: Bool = false) -> WireResponseBody {
        let current = settings.current
        let routed = RoutedActions(actions, anchor: anchor, composition: lastComposition, hints: { [hints] in hints($0, current) },
                                   listHints: { [listHints] in listHints($0, current) }, placedHints: { [placedHints] in placedHints($0, current) },
                                   paletteCellSize: current.paletteCellSize, paletteScale: current.paletteScale, learningPaused: current.learningPaused)
        lastPresentsInClient = sessions[session]?.presentsInClient ?? false
        routed.ui.forEach(display(of: session))
        let appDrawsCandidates = sessions[session]?.appDrawsCandidates == true
        if appDrawsCandidates, var candidates = sessions[session].map(\.appCandidates) {
            for command in routed.ui { command.updateAppCandidates(&candidates) }
            sessions[session]?.appCandidates = candidates
        }
        // 出しているウィンドウを覚える(アプリが候補を描くときに出すのはパレットだけ)
        for command in routed.ui where !appDrawsCandidates || command.isForPalette {
            switch command {
            case .showCandidates, .showBranchMap: shownCandidates = session
            case .hide where shownCandidates == session:
                shownCandidates = nil
                chosen = nil
            case .showPrediction(let prediction, _):
                if prediction != nil {
                    shownPrediction = session
                } else if shownPrediction == session {
                    shownPrediction = nil
                }
            case .showReading(let reading, _):
                if reading != nil {
                    shownReading = session
                } else if shownReading == session {
                    shownReading = nil
                }
            case .showPalette: shownPalette = session
            case .hidePalette where shownPalette == session:
                shownPalette = nil
                paletteTargets.removeAll { $0.session == session }
            default: break
            }
        }
        for action in routed.host {
            if action == .showHandwriting {
                openHandwriting(for: session, anchor: anchor)
            } else {
                perform(action)
            }
        }
        guard let input = sessions[session]?.input else {
            return .edit(handled: handled, operations: routed.edits, state: WireSessionState(mode: .japanese, isComposing: false, keymap: current.keymap, wakeAfterMilliseconds: nil,
                                                                                                  keyboardLayout: WireSessionState.keyboardLayout(for: current)))
        }
        let wake = wakeOnlyForHandwriting ? (handwriting?.session == session ? Self.handwritingPollMilliseconds : nil) : wakeAfter(session)
        return .edit(handled: handled, operations: routed.edits, state: state(of: input, application: sessions[session]?.application,
                                                                                    isGame: sessions[session]?.isGame ?? false, wakeAfter: wake,
                                                                                    candidates: sessions[session]?.appCandidates))
    }

    private func wakeAfter(_ session: UInt32) -> UInt32? {
        let typing = typingWakeAfter(session)
        var interval = typing
        if shownCandidates == session || shownPalette == session { interval = min(interval ?? .max, Self.candidateClickPollMilliseconds) }
        guard handwriting?.session == session else { return interval }
        return min(interval ?? .max, Self.handwritingPollMilliseconds)
    }

    /// 打っているあいだの続きの処理のために来てもらうまでの時間．予測を出す時機(打鍵が止まってから出す設定)にも来てもらう
    private func typingWakeAfter(_ session: UInt32) -> UInt32? {
        guard let current = sessions[session] else { return nil }
        if let remaining = thumbShiftRemaining(current) { return remaining }
        let other = otherTypingWakeAfter(current)
        guard current.input.awaitsPrediction else { return other }
        return min(other ?? .max, Self.milliseconds(predictionDelay(of: current)))
    }

    private func otherTypingWakeAfter(_ current: Session) -> UInt32? {
        if current.input.awaitsShownScoring { return Self.deferredConversionPollMilliseconds }
        if !current.followUps.isEmpty { return Self.followUpPollMilliseconds }
        // 裏で求めている変換を待っているあいだは，届いたらすぐ出せるよう短い間隔で来てもらう
        if current.conversionArrived || current.input.awaitsConversion { return Self.deferredConversionPollMilliseconds }
        if current.correction != nil { return Self.correctionPollMilliseconds }
        let delays = settings.current
        if current.input.awaitsDeferredConversion {
            // 合間の変換が長くかかる入力では，打鍵が止まったときに来てもらう
            return current.deferredIsSlow ? Self.milliseconds(settleDelay(of: current)) : Self.deferredConversionPollMilliseconds
        }
        if current.fuses || current.scoresFocused || current.scores || !current.warming.isEmpty { return Self.latticeWarmingPollMilliseconds }
        // 訂正を前もって求め始める時機にも来てもらう
        let prefetch = typoService != nil && current.prefetch == nil && current.input.prefetchRequest != nil && !current.input.awaitsFusion
            ? Self.milliseconds(prefetchDelay(of: current)) : nil
        if current.input.awaitsSettle {
            let fusion = current.input.awaitsFusion ? Self.milliseconds(fusionDelay(of: current)) : nil
            return min(Self.milliseconds(settleDelay(of: current)), prefetch ?? .max, fusion ?? .max)
        }
        if current.input.awaitsReview {
            return min(Self.milliseconds(reviewDelay(of: current)), prefetch ?? .max)
        }
        if rereads(current) {
            return min(max(Self.milliseconds(rereadingDelay(of: current)), Self.rereadingPollMilliseconds), prefetch ?? .max)
        }
        return prefetch
    }

    /// 読み直しを待っているか．候補を入力の枠組みの一覧に出す入力欄では，チップの出方を確かめるまで動かさない
    /// (手元側が候補ウィンドウと同じ画像を描く入力欄では動かす)
    private func rereads(_ current: Session) -> Bool {
        (!current.presentsInClient || current.drawsWindowInClient) && current.input.awaitsRereading
    }

    /// 読み直すまでの残りの時間(秒)．打鍵が止まってから rereadingDelay たつまで待つ
    private func rereadingDelay(of current: Session) -> Double {
        max(settings.current.rereadingDelay - elapsed(since: current.stoppedAt), 0)
    }

    /// instant からたった時間(秒)．無ければ 0
    private func elapsed(since instant: ContinuousClock.Instant?) -> Double {
        guard let instant else { return 0 }
        return (now() - instant) / .seconds(1)
    }

    /// 訂正を前もって求め始めるまでの残りの時間(秒)．打鍵から correctionPrefetchDelay たつまで待つ
    private func prefetchDelay(of current: Session) -> Double {
        let delay = DefaultSettings.correctionPrefetchDelay
        guard let stoppedAt = current.stoppedAt else { return delay }
        let elapsed = now() - stoppedAt
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return max(delay - seconds, 0)
    }

    /// 予測を出すまでの残りの時間(秒)．打鍵から predictionDelay たつまで待つ
    private func predictionDelay(of current: Session) -> Double {
        let delay = settings.current.predictionDelay
        guard let stoppedAt = current.stoppedAt else { return delay }
        let elapsed = now() - stoppedAt
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return max(delay - seconds, 0)
    }

    /// 打鍵が止まったとみなすまでの残りの時間(秒)．打鍵から liveConversionDelay たつまで待つ
    /// (打鍵の合間に Zenzai の変換を求めて wake が挟まっても，止まったとみなす時機は変えない)
    private func settleDelay(of current: Session) -> Double {
        let delay = settings.current.liveConversionDelay
        guard let stoppedAt = current.stoppedAt else { return delay }
        let elapsed = now() - stoppedAt
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return max(delay - seconds, 0)
    }

    /// 見直すまでの残りの時間(秒)．打鍵が止まってから correctionDelay たつまで待つ
    private func reviewDelay(of current: Session) -> Double {
        guard let stoppedAt = current.stoppedAt else { return 0 }
        let elapsed = now() - stoppedAt
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return max(settings.current.correctionDelay - seconds, 0)
    }

    private func openHandwriting(for session: UInt32, anchor: WireRect?) {
        handwriting = Handwriting(session: session)
        ui(.showHandwriting(anchor: anchor, recognitionDelayMilliseconds: Self.milliseconds(DefaultSettings.handwritingRecognitionDelay),
                            recognitionTimeoutMilliseconds: Self.milliseconds(DefaultSettings.handwritingRecognitionTimeout)))
    }

    /// 入力欄から外れた(か，組み立てをやめる)．finish で，組み立て中の文字の扱いを決める
    private func leave(_ session: UInt32, by id: ConnectionID, finish: (InputSession) -> [ClientAction]) -> WireResponseBody {
        guard let current = owned(session, by: id) else { return .error(code: .unknownSession) }
        cancelCorrections(of: session)
        // ここではモードを覚えない．モードは，変わるたび(key・setMode・activate)に覚えてある．入力先でないアプリも，裏で注目が動いたり
        // 組み立てを終えたりすると deactivate を送るので，ここで覚えると，そのアプリの古いモードが，利用者がいま使っているアプリに移る
        let actions = finish(current.input)
        display(of: session)(.hide)
        // 手書きのウィンドウは閉じない．DLL は入力欄の中で注目が動くたび(入力メニューを出す・閉じるときも)に deactivate を送るので，
        // ここで閉じると開いた直後に消える．入れる先はそのままにし，ほかのアプリに移ったら activate で移す
        // 入力欄から外れたら，学んだことと使い方の記録をファイルに書き出す(macOS の入力コントローラの deactivateServer と同じ)
        flushLearning()
        // 来てもらうのは手書きのウィンドウの文字を取りに来るときだけ(入力欄から外れたので，変換の続きのためには来なくてよい)
        return edit(actions, handled: true, session: session, anchor: lastAnchor, wakeOnlyForHandwriting: true)
    }

    /// セッションが無くなったら，そのセッションが出していた候補のウィンドウと予測のウィンドウと読みのウィンドウを消す．DLL は入力欄から外れるときに deactivate を送るが，
    /// 送らずに(または答えを待てずに)セッションを閉じることがあり，消す指示が無いとウィンドウが残る(InputSession ごと無くなるので，あとから消す操作も出ない)
    private func closeWindows(ofSession session: UInt32, presentsInClient: Bool) {
        let display = display(presentsInClient: presentsInClient)
        if shownCandidates == session {
            shownCandidates = nil
            chosen = nil
            display(.hide)
        }
        if shownPrediction == session {
            shownPrediction = nil
            display(.showPrediction(prediction: nil, anchor: nil))
        }
        if shownReading == session {
            shownReading = nil
            display(.showReading(reading: nil, anchor: nil))
        }
    }

    /// 候補の指示の送り先．候補を手元側で出すセッションなら手元側の接続，ほかは候補ウィンドウ．
    /// 手書きのウィンドウとパレットは入力位置に置かなくても使える別のウィンドウなので，どのセッションでも候補ウィンドウに送る(ui を直接呼ぶ)
    private func display(presentsInClient: Bool) -> (WireUiCommand) -> Void {
        presentsInClient ? (clientDisplay?.ui ?? ui) : ui
    }

    private func display(of session: UInt32) -> (WireUiCommand) -> Void {
        // 候補をアプリが描くときは，候補・予測・読み・モードのどのウィンドウも出さない(フルスクリーンのゲームの上に出さない)．
        // パレットは，開いているあいだキーをすべて受けるので，見えないまま開かないよう，いつものウィンドウに出す
        if sessions[session]?.appDrawsCandidates == true { return { [ui] in if $0.isForPalette { ui($0) } } }
        // 手元側で候補を出すセッション(Linux の Wayland の入力欄)でも，パレットは候補ウィンドウのプロセスが出す(手元側は描かずに捨てる)
        let display = display(presentsInClient: sessions[session]?.presentsInClient ?? false)
        return { [ui] in if $0.isForPalette { ui($0) } else { display($0) } }
    }

    /// 入力先のアプリが候補を自分で描くかが変わった．描くようになったら，もう出しているウィンドウを消す
    private func setAppDrawsCandidates(_ draws: Bool, session: UInt32) {
        guard let current = sessions[session], current.appDrawsCandidates != draws else { return }
        if draws {
            closeWindows(ofSession: session, presentsInClient: current.presentsInClient)
            display(of: session)(.hide)
        }
        sessions[session]?.appDrawsCandidates = draws
        sessions[session]?.appCandidates = nil
    }

    /// セッションが無くなったら，そのセッションが出していたパレットを閉じる
    private func closePalette(ofSession session: UInt32) {
        guard shownPalette == session else { return }
        shownPalette = nil
        paletteTargets.removeAll { $0.session == session }
        ui(.hidePalette)
    }

    /// 手書きのウィンドウで選んだ文字を，入れる先が session なら取り出して入れる
    private func takeHandwriting(for session: UInt32, current: Session) -> [ClientAction] {
        guard handwriting?.session == session, let text = handwriting?.chosen else { return [] }
        handwriting = nil
        return current.input.insert(text)
    }

    /// 手書きのウィンドウを開いているあいだに入力先が session(ほかのアプリ)に移ったら，選んだ文字の入れる先をそちらに移す．
    /// もう選んでいれば，移った先に今入れる
    private func retargetHandwriting(to session: UInt32, current: Session) -> [ClientAction] {
        guard handwriting != nil else { return [] }
        handwriting?.session = session
        return takeHandwriting(for: session, current: current)
    }

    private func closeHandwriting(ofSession session: UInt32) {
        guard handwriting?.session == session else { return }
        handwriting = nil
        ui(.hideHandwriting)
    }

    /// 手書きのウィンドウの候補として受け取ってよい文字列か．空・長すぎる・制御文字を含むものは断る
    static func isValidHandwritingText(_ text: String) -> Bool {
        !text.isEmpty && text.count <= DefaultSettings.maximumHandwritingTextLength
            && !text.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Int {
        Int((now - start) / .milliseconds(1))
    }

    private static func milliseconds(_ seconds: Double) -> UInt32 {
        UInt32(clamping: Int((max(seconds, 0) * 1000).rounded()))
    }

    /// application は入力先のアプリ(activate で受け取ったもの)．除外設定で IME を使わないアプリなら，DLL が文字のキーを受け取ると答えない状態を返す
    private func state(of input: InputSession, application: String?, isGame: Bool = false, wakeAfter: UInt32?,
                       candidates: WireAppCandidates? = nil) -> WireSessionState {
        // パレットを開いているあいだは，DLL にすべてのキーを送ってもらう(探す欄に打つ文字・矢印・Esc をアプリに渡さない)
        WireSessionState(mode: input.mode, isComposing: input.wantsAllKeys, keymap: settings.current.keymap, wakeAfterMilliseconds: wakeAfter,
                         keyboardLayout: WireSessionState.keyboardLayout(for: settings.current),
                         undoablePrediction: input.hasUndoablePrediction, undoableCommit: input.hasUndoableCommit,
                         profile: settings.current.profile(forApplication: application), spaceWidth: settings.current.spaceWidth,
                         typesLetters: settings.current.inputStyle.typesLetters, returnsToDirect: isGame && settings.current.returnsToDirectInGames,
                         thumbKeys: settings.current.inputStyle == .thumbShift ? (settings.current.chordLayout?.specialKeys ?? settings.current.thumbShiftKeys.keys) : [],
                         wantsKeyReleases: input.wantsKeyReleases,
                         candidates: candidates, takesToolKeysInDirectMode: input.takesToolKeysInDirectMode, offers: input.offers)
    }

    /// 入力メニューの「学習を一時停止」．設定のファイルには書かず，エンジンを再起動すると学習に戻る(Settings.learningPaused)．
    /// 切り替えたことを入力位置の近くに出す．打った文字や読みは扱わない
    private func toggleLearningPause() {
        try? settings.update { $0.learningPaused.toggle() }
        let paused = settings.current.learningPaused
        display(presentsInClient: lastPresentsInClient)(.showMode(mode: .japanese, anchor: lastAnchor,
                                                                  label: paused ? IndicatorLabels.learningPausedNote : IndicatorLabels.learningResumedNote))
    }

    private func perform(_ action: HostAction) {
        switch action {
        case .selectInputStyle(let style):
            try? settings.update { $0.inputStyle = style }
            // 切り替えたことを入力位置の近くに出す(macOS の ClientActionPresenter と同じ)
            if settings.current.showsModeIndicator {
                display(presentsInClient: lastPresentsInClient)(.showMode(mode: .japanese, anchor: lastAnchor, label: IndicatorLabels.label(for: style)))
            }
        case .toggleLiveConversion:
            try? settings.update { $0.liveConversion.toggle() }
        case .openSettings:
            openSettings([])
        case .openUserDictionary:
            openSettings(Self.settingsDictionaryArguments)
        case .openWordRegistration(let word, let reading):
            pendingRegistration = (word, reading)
            openSettings(Self.settingsDictionaryArguments + [Self.settingsRegistrationArgument])
        case .showHandwriting:
            // セッションが要るので edit で扱う
            break
        case .runCommand(let command):
            // 確定したときの設定にまだあり，使う設定のときだけ動かす(一覧を出してから消したコマンドを動かさない)
            let current = settings.current
            guard current.launcherCommands, current.commands.contains(command), command.isValid else { return }
            runCommand(command)
        }
    }

    public var presentation: WirePresentation {
        let current = settings.current
        return WirePresentation(theme: current.theme.rawValue, fontSize: current.candidateFontSize,
                                modeIndicatorMilliseconds: Self.milliseconds(current.modeIndicatorDuration),
                                customTheme: current.activeCustomTheme.map(WireCustomTheme.init),
                                branchShrinkDelayMilliseconds: Self.milliseconds(current.branchShrinkDelay))
    }
}

extension PointerTarget {
    init(_ wire: WirePointerTarget) {
        switch wire {
        case .segment(let index): self = .segment(Int(index))
        case .alternative(let index): self = .alternative(Int(index))
        case .variant(let index): self = .variant(Int(index))
        case .entry(let index): self = .entry(Int(index))
        case .listVariant(let index): self = .listVariant(Int(index))
        case .comment(let index): self = .comment(Int(index))
        }
    }
}
