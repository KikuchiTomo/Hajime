import AppKit
import Darwin
import os
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 具象を組み立てる唯一の場所(docs/dev/GUIDELINES.md)．
///
/// InputMethodKit は入力コントローラを Info.plist のクラス名から自分で作るので，
/// イニシャライザで依存を渡せない．そのため組み立てた結果を `installed` に一度だけ置き，
/// コントローラはそこから受け取る．これ以外の場所でこの値を読まない．
@MainActor
final class CompositionRoot {
    private(set) static var installed: CompositionRoot?

    let settings: FileSettingsStore
    let engine: AzooKeyConverterEngine
    let usage: FileUsageStore
    /// 直した変換の記録(文脈学習．R-33)．学習データと同じフォルダに置く
    let corrections: FileCorrectionLedgerStore
    /// 英語の語の辞書(R-24)．同梱の辞書と設定で足した語をまとめて引く．変換の候補と英単語の補正で共有する
    let englishTerms: EnglishTerms
    /// 英単語の辞書．macOS のスペルチェッカーに英語の語の辞書を重ねる
    let lexicon: EnglishTermLexicon
    let candidatePanel: CandidatePanelController
    let modeIndicator: ModeIndicatorController
    let note: NoteController
    let prediction: PredictionController
    let reading: ReadingController
    let contextProvider: InputContextProvider
    let calendar = SystemCalendar(clock: { Date() })
    let sync: SyncCoordinator
    /// 取り込んだ辞書の索引(Application Support の dictionaries/)．入力欄ごとの変換と設定の画面で共有する
    let dictionaries: ImportedDictionaryStore
    /// 同梱の辞書の中の専門用語の辞書(R-29)．同梱の辞書が無いか古ければ nil．入力欄ごとの変換で共有する
    let terms: TermDictionaryStore?
    /// 連想の辞書の索引(Application Support の associations/．R-18)．入力欄ごとの変換と設定の画面で共有する
    let associations: AssociationDictionaryStore

    /// リンクした辞書(利用者が管理する辞書のファイル)．入力欄ごとの変換と設定の画面で共有する
    let linkedDictionaries: LinkedDictionaries
    /// リンクした辞書のファイルのブックマーク(この Mac だけ)．設定の画面でファイルを選んだときに作る
    let linkedDictionaryBookmarks: LinkedDictionaryBookmarks
    /// 追加の語彙(利用者が設定の画面から追加する大きい辞書)
    let extraVocabulary: ExtraVocabulary
    /// リンクした辞書のファイルが更新されたかを，決まった間隔で確認する(hajime-engine-host の LinkedDictionaryWatcher と同じ)．
    /// 確認はメインスレッドの外で進み(LinkedDictionaries.refresh)，前の確認が終わっていなければ何もしない
    private let linkedDictionaryTimer: Timer
    /// 「更新を自動で確認」(R-19)を更新用のアプリに頼む時刻を決める．オンのときだけ，決まった間隔で頼む(ここでは通信しない)．
    /// 前の確認から 1 日が経っていなければ，更新用のアプリは通信せずに終わる
    private let updateAutoCheck: UpdateAutoCheckScheduler
    private let updateAutoCheckTimer: Timer

    /// 打ち間違いの訂正を別に求めるもの．Zenzai が無ければ nil
    let typoService: ZenzaiTypoService?
    /// 再変換で確定済みの文字の読みを求める(OS の日本語の解析)
    let transcriber = SystemReadingTranscriber()
    /// アプリごとに最後に使ったモード(除外設定の「IME のオンオフを記憶」)．入力欄ごとのコントローラーで共有する
    var modeMemory = AppModeMemory()
    /// 日本語のモードで英字のキーをアプリに渡した理由の記録．入力欄ごとのコントローラーで共有し，同じ理由を続けて記録しない
    let passThroughDiagnostics = PassThroughDiagnostics()
    /// 入力ソースから外れたときに登録し直す．入力欄ごとのコントローラーで共有し，確かめる間隔を空ける
    let inputSourceRegistration = InputSourceRegistration()

    /// 要求(キー)が長く来なくなったら，合議の相手のモデル(jinen)を手放して常駐メモリーを減らす．
    /// 手放しても変換の結果は変わらず，次の合議で読み直す(Windows・Linux のエンジンと同じ．DefaultSettings.jinenReleaseDelay)
    private let jinenRelease: IdleAction

    /// 入力欄へのキーが届いたことを知らせる(jinen を手放す待ち時間を数え直す)
    func noteInputActivity() { jinenRelease.noteActivity() }

    private init(settings: FileSettingsStore, engine: AzooKeyConverterEngine, usage: FileUsageStore, corrections: FileCorrectionLedgerStore,
                 typoService: ZenzaiTypoService?, sync: SyncCoordinator,
                 dictionaries: ImportedDictionaryStore, terms: TermDictionaryStore?, associations: AssociationDictionaryStore,
                 linkedDictionaries: LinkedDictionaries, linkedDictionaryBookmarks: LinkedDictionaryBookmarks,
                 extraVocabulary: ExtraVocabulary) {
        self.extraVocabulary = extraVocabulary
        self.linkedDictionaries = linkedDictionaries
        self.linkedDictionaryBookmarks = linkedDictionaryBookmarks
        self.linkedDictionaryTimer = Timer.scheduledTimer(withTimeInterval: DefaultSettings.linkedDictionaryCheckInterval, repeats: true) { [weak linkedDictionaries] _ in
            MainActor.assumeIsolated { linkedDictionaries?.refresh() }
        }
        let updateAutoCheck = UpdateAutoCheckScheduler(isEnabled: { settings.current.checksForUpdates }, now: { Date() }, launch: Self.autoCheckForUpdates)
        self.updateAutoCheck = updateAutoCheck
        // 起動した直後は重くしないよう，最初に頼むのは待ってから
        let updateTimer = Timer(fire: Date(timeIntervalSinceNow: DefaultSettings.updateAutoCheckStartDelay), interval: DefaultSettings.updateAutoCheckPollInterval,
                                repeats: true) { [weak updateAutoCheck] _ in
            MainActor.assumeIsolated { _ = updateAutoCheck?.poll() }
        }
        RunLoop.main.add(updateTimer, forMode: .common)
        self.updateAutoCheckTimer = updateTimer
        self.typoService = typoService
        self.terms = terms
        self.settings = settings
        self.engine = engine
        let jinenRelease = IdleAction(delay: DefaultSettings.jinenReleaseDelay, schedule: { seconds, body in
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { body() } }
        }, action: { [weak engine] in
            _ = engine?.releaseIdleOtherModel(after: .seconds(DefaultSettings.jinenReleaseDelay))
        })
        self.jinenRelease = jinenRelease
        // 要求のあとに裏で合議が進んでも，そこから数え直す(数え直さないと，手放さないまま残ることがある)
        engine.onFusionActivity = { jinenRelease.noteActivity() }
        self.usage = usage
        self.corrections = corrections
        self.sync = sync
        self.dictionaries = dictionaries
        self.associations = associations
        let englishTerms = EnglishTerms(bundled: Bundle.main.resourceURL.map { EnglishTermFile(url: $0.appendingPathComponent(DefaultSettings.bundledEnglishTermFileName)) },
                                        settings: settings)
        self.englishTerms = englishTerms
        // 英単語かどうかは，同梱の英単語のデータでも答える(OS や入っている辞書によらず同じ語を英単語にする)
        let spellChecker: any EnglishLexicon = Bundle.main.resourceURL.map {
            EnglishWordListLexicon(SpellCheckerLexicon(), words: EnglishWordFile(url: $0.appendingPathComponent(DefaultSettings.bundledEnglishWordFileName)),
                                   frequencies: EnglishWordFrequencyFile(url: $0.appendingPathComponent(DefaultSettings.bundledEnglishWordFrequencyFileName)))
        } ?? SpellCheckerLexicon()
        self.lexicon = EnglishTermLexicon(spellChecker, terms: englishTerms)
        self.candidatePanel = CandidatePanelController()
        self.modeIndicator = ModeIndicatorController()
        self.note = NoteController()
        self.prediction = PredictionController()
        self.reading = ReadingController()
        self.contextProvider = InputContextProvider(settings: settings)
    }

    static func install() throws {
        precondition(installed == nil, "CompositionRoot は起動時に一度だけ組み立てる")
        let support = try AppIdentity.supportDirectory()
        let settings = FileSettingsStore(fileURL: support.appendingPathComponent("settings.json"))
        let memory = support.appendingPathComponent("memory", isDirectory: true)
        // 学習のデータの場所は変換エンジンを用意するときに必ず作るので，もうあれば前から使っている人
        settings.prepareFirstUse(hasUsedBefore: FileManager.default.fileExists(atPath: memory.path))
        // 利用者が追加した大きい辞書．使わない版を消すのは，辞書を開く前のここだけ
        let records = FileVerificationRecordStore(fileURL: support.appendingPathComponent(DefaultSettings.verificationRecordFileName))
        let vocabularyStore = ExtraVocabularyStore(root: support.appendingPathComponent(DefaultSettings.extraVocabularyDirectoryName, isDirectory: true),
                                                   records: records, appVersion: recordVersion)
        vocabularyStore.discardUnused()
        let resources = loadStartupResources(records: records, vocabulary: vocabularyStore)
        let zenzai = resources.zenzai
        let engine = try AzooKeyConverterEngine(memoryDirectory: memory, versionString: AppIdentity.versionString, zenzai: zenzai,
                                                fastZenzai: resources.fastZenzai, jinen: resources.jinen, fastJinen: resources.fastJinen,
                                                dictionaryDirectory: resources.dictionary?.url, languageModel: resources.languageModel,
                                                searchModel: nil, readingIndexFile: resources.dictionary?.readingIndexURL,
                                                readingShares: resources.dictionary?.readingShares)
        // 探索のデータは合わせて約 300 MB あり，初回はハッシュを求めるのに時間がかかる．起動を待たせないよう，裏で確かめて読み，
        // 読み終えたらその場で探索のデータを使う変換に切り替える(それまでは同梱の言語モデルだけで変換する)
        if let tables = Bundle.main.resourceURL?.appendingPathComponent(SearchTables.directoryName, isDirectory: true) {
            let dictionaryLog = Logger(subsystem: AppIdentity.bundleIdentifier, category: "dictionary")
            engine.loadSearchTablesInBackground(at: tables, records: records, appVersion: recordVersion) { error in
                dictionaryLog.notice("探索のデータを使いません: \(String(describing: error), privacy: .public)")
            }
        }
        // 同梱の辞書が合わずに起動したら，しばらくして確かめ直し，合えば切り替える(更新の途中で起動したとき)
        if let dictionary = Bundle.main.resourceURL?.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true) {
            let dictionaryLog = Logger(subsystem: AppIdentity.bundleIdentifier, category: "dictionary")
            engine.retryDictionaryInBackground(at: dictionary, after: resources.dictionaryFailure, records: records, appVersion: recordVersion) { result in
                dictionaryLog.notice("同梱の辞書を確かめ直しました: \(String(describing: result), privacy: .public)")
            }
        }
        // 打ち間違いの訂正は時間がかかるので，別の変換器でメインスレッドの外で求める(Zenzai があるときだけ)
        let typoService = zenzai.map { ZenzaiTypoService(zenzai: $0, memoryDirectory: memory, versionString: AppIdentity.versionString) }
        engine.apply(settings.current)
        settings.observe { [weak engine] in engine?.apply($0) }
        // 最初の変換はモデルの準備で時間がかかるので，打ち始める前に一度変換しておく
        engine.warmUp()
        // リンクした辞書．一覧はこの Mac だけのもの(パスは端末ごとに違う)なので，同期する設定とは別のファイルに置く．
        // サンドボックスの外のファイルなので，選んだときに作ったブックマークで読む．
        // ファイルは起動を待たせないようメインスレッドの外で読み，読めた単語が届いたら変換エンジンに渡す
        let linkedDictionaryBookmarks = LinkedDictionaryBookmarks(defaults: .standard)
        let linkedDictionaries = LinkedDictionaries(
            store: FileLinkedDictionaryListStore(fileURL: support.appendingPathComponent(DefaultSettings.linkedDictionariesFileName)),
            files: BookmarkedLinkedDictionaryFile(files: LinkedDictionaryFile(), bookmarks: linkedDictionaryBookmarks), now: { Date() })
        linkedDictionaries.observe { [weak engine] in engine?.setLinkedDictionaryEntries($0) }
        let usage = FileUsageStore(fileURL: support.appendingPathComponent("usage.json"), settings: settings)
        let corrections = FileCorrectionLedgerStore(fileURL: memory.appendingPathComponent(DefaultSettings.correctionLedgerFileName), settings: settings)
        // 同期(R-15)．この Mac の同期の設定は settings.json と別のファイルに置く
        let synchronizer = SettingsSynchronizer(settings: settings, stateStore: FileSyncStateStore(fileURL: support.appendingPathComponent("sync-state.json")))
        let dictionaries = ImportedDictionaryStore(directory: support.appendingPathComponent("dictionaries", isDirectory: true))
        let sync = SyncCoordinator(synchronizer: synchronizer, runner: FolderSyncRunner(synchronizer: synchronizer, settings: settings, dictionaries: dictionaries),
                                   settings: settings)
        sync.start()
        // 同梱の連想の辞書(日本語 WordNet)は，起動したら裏で読み始め，初めて連想変換を使うときに待たせない
        let associations = AssociationDictionaryStore(
            directory: support.appendingPathComponent("associations", isDirectory: true),
            bundledSource: Bundle.main.resourceURL?.appendingPathComponent(DefaultSettings.bundledAssociationFileName), settings: settings)
        associations.preloadBundled()
        let terms = resources.dictionary?.termDictionaryURL.map { TermDictionaryStore(url: $0) }
        let root = CompositionRoot(settings: settings, engine: engine, usage: usage, corrections: corrections, typoService: typoService, sync: sync,
                                   dictionaries: dictionaries,
                                   terms: terms, associations: associations,
                                   linkedDictionaries: linkedDictionaries, linkedDictionaryBookmarks: linkedDictionaryBookmarks,
                                   extraVocabulary: ExtraVocabulary(store: vocabularyStore, outcome: resources.extraVocabulary, resolve: { LocalFilePath.url($0) }))
        // 語の意味の辞書も，注釈を出す設定なら起動したら裏で読み始める(初めての変換で意味が出ないことを減らす)
        if settings.current.homophoneNotes { root.usageDictionary?.preload() }
        // パレットのデータも，使う設定なら起動したら裏で読み始める(初めて開いたときに待たせない．絵文字に変換するときも同じデータから引く)
        if settings.current.palette || settings.current.emojiConversion { root.paletteCatalog?.preload() }
        installed = root
        root.commandRequests = root.receiveCommandRequests(in: support)
        writeBeforeExit(engine: engine, usage: usage, corrections: corrections)
    }

    /// コマンド(hajime-ime)の頼みを受けるもの(R-40)．受けられなければ nil
    private var commandRequests: CommandRequests?

    private func receiveCommandRequests(in support: URL) -> CommandRequests? {
        let screens = CommandScreens(openSettings: { [unowned self] in settingsWindow.show() }, openSetup: { [unowned self] in onboarding.show() })
        let handler = ControlRequestHandler(store: StoredControl(settings: settings), screens: screens, version: AppIdentity.version)
        do {
            return try CommandRequests(folder: CommandRelay.folder(in: support), handler: handler)
        } catch {
            // コマンドが使えないだけで，入力はできるので続ける
            Logger(subsystem: AppIdentity.bundleIdentifier, category: "command")
                .error("コマンドの頼みを受けられません: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// アプリが終わるとき(サインアウト・更新・終了)に，学習と記録を書き出してから終わる．
    /// 続けて呼ばれる exit は静的な変数を片づけるので，まだ動いている裏の推論が片づけた後のデータを読んで落ちることがある．書き出したら _exit で終える
    private static func writeBeforeExit(engine: AzooKeyConverterEngine, usage: FileUsageStore, corrections: FileCorrectionLedgerStore) {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                _ = engine.flushLearningBeforeExit(within: .seconds(DefaultSettings.exitFlushLimit))
                corrections.flush()
                usage.flush()
            }
            _exit(0)
        }
    }

    /// 確かめた結果の記録(ADR 0017)に使うアプリのバージョン
    private static var recordVersion: String {
        let info = Bundle.main.infoDictionary
        return [info?["CFBundleShortVersionString"], info?["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: " ")
    }

    /// アプリに入れた Zenzai モデルと Jinen モデルとかな漢字変換の辞書と言語モデルと探索のデータを，同時に確かめて読む．
    /// 無いか，ハッシュが合わないものは使わずに動く(small が無ければ Zenzai なし，jinen が無ければ合議なし，辞書が無ければ azooKey に同梱の辞書，言語モデルが無ければ並べ直しなし)．
    /// 前回確かめて合ったファイルが，アプリのバージョンも含めて変わっていなければ，ハッシュを求め直さない(ADR 0017)
    private static func loadStartupResources(records: any VerificationRecordStoring, vocabulary: ExtraVocabularyStore)
        -> (zenzai: ZenzaiModel?, fastZenzai: ZenzaiModel?, jinen: JinenModel?, fastJinen: JinenModel?, dictionary: BundledDictionary?,
            dictionaryFailure: BundledDictionary.VerificationError?, languageModel: CharacterNGramModel?, extraVocabulary: StartupResources.ExtraVocabularyOutcome) {
        let resources = Bundle.main.resourceURL.map { url in
            StartupResources.verified(
                zenzai: url.appendingPathComponent("Zenzai", isDirectory: true).appendingPathComponent(ZenzaiModel.Variant.small.fileName),
                fastZenzai: url.appendingPathComponent("Zenzai", isDirectory: true).appendingPathComponent(ZenzaiModel.Variant.xsmall.fileName),
                jinen: url.appendingPathComponent("Jinen", isDirectory: true).appendingPathComponent(JinenModel.Variant.small.fileName),
                fastJinen: url.appendingPathComponent("Jinen", isDirectory: true).appendingPathComponent(JinenModel.Variant.xsmall.fileName),
                dictionary: url.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true),
                languageModel: url.appendingPathComponent(LanguageModelFile.directoryName, isDirectory: true).appendingPathComponent(LanguageModelFile.fileName),
                extraVocabulary: vocabulary, records: records, appVersion: recordVersion)
        }
        let zenzaiLog = Logger(subsystem: AppIdentity.bundleIdentifier, category: "zenzai")
        let dictionaryLog = Logger(subsystem: AppIdentity.bundleIdentifier, category: "dictionary")
        return (accepted(resources?.zenzai, log: zenzaiLog, name: "Zenzai(small)"),
                accepted(resources?.fastZenzai, log: zenzaiLog, name: "Zenzai(xsmall)"),
                accepted(resources?.jinen, log: zenzaiLog, name: "jinen(small)"),
                accepted(resources?.fastJinen, log: zenzaiLog, name: "jinen(xsmall)"),
                accepted(resources?.dictionary, log: dictionaryLog, name: "同梱の辞書"), resources?.dictionaryFailure,
                accepted(resources?.languageModel, log: dictionaryLog, name: "言語モデル"),
                resources?.extraVocabulary ?? .notInstalled)
    }

    /// 確かめた結果を使うものにする．合わなければ理由を記録して使わない
    private static func accepted<Value, Failure: Error>(_ result: Result<Value, Failure>?, log: Logger, name: String) -> Value? {
        switch result {
        case .success(let value):
            return value
        case .failure(let error):
            log.notice("\(name, privacy: .public)を使いません: \(String(describing: error), privacy: .public)")
            return nil
        case nil:
            return nil
        }
    }

    func makeSession() -> InputSession {
        // エンジンのセッションは，候補を文脈で並べ替える採点(検証木)も受け持つ
        let engineSession = engine.makeSession()
        return InputSession(converter: SupplementedConverter(engineSession, settings: settings, calendar: calendar, postalCodes: postalCodes, dictionaries: dictionaries,
                                                             terms: terms, emoji: emojiLookup, lexicon: lexicon, englishTerms: englishTerms,
                                                             linkedDictionaries: linkedDictionaries, corrections: corrections),
                            lexicon: lexicon, settings: settings, usage: usage, typoService: typoService, associations: associations, branchStations: true, groupsBranchSegments: true,
                            rejections: correctionRejections, predictionHiding: predictionHiding, usageDictionary: usageDictionary, palette: paletteServices,
                            calendar: calendar, scorer: engineSession, fusing: engineSession, corrections: corrections)
    }

    /// 戻した補正を設定の「直さない語句」に覚える(入力欄ごとのセッションで共有する)
    private lazy var correctionRejections = SettingsCorrectionRejections(settings: settings)
    /// 予測に出した語句を設定の「予測に表示しない語句」に入れる(入力欄ごとのセッションで共有する)
    private lazy var predictionHiding = SettingsPredictionHiding(settings: settings)

    /// 設定の画面．開くたびに作らず使い回す
    private(set) lazy var settingsWindow: SettingsWindowController = {
        // 設定の画面の「試す」は，入力と同じ変換器と英単語の辞書で英語と日本語を見分ける
        let preview = WordLanguagePreview(converter: SupplementedConverter(engine.makeSession(), settings: settings, calendar: calendar, englishTerms: englishTerms),
                                          lexicon: lexicon, settings: settings)
        // 変換マクロの「試す」は，入力と同じ日時と乱数で見本の語に当てる
        let macroPreview = ConversionMacroPreview(settings: settings, calendar: calendar)
        let controller = SettingsWindowController(settings: settings, usage: usage, sync: sync, files: SettingsFiles(settings: settings, dictionaries: dictionaries, associations: associations), associations: associations,
                                                  commandBookmarks: commandBookmarks,
                                                  resetLearning: { [engine, corrections] in
                                                      engine.resetLearning()
                                                      corrections.removeAll()
                                                  },
                                                  previewLanguage: { preview.preview($0, precedingText: $1) },
                                                  previewMacros: { macroPreview.preview(text: $0, reading: $1, pattern: $2) })
        controller.noteSetAsideFile(settings.setAsideFile)
        controller.setOpenOnboarding { [unowned self] in self.onboarding.show(from: $0) }
        controller.setCheckForUpdates(Self.checkForUpdates)
        controller.setLinkedDictionaries(linkedDictionaries, bookmarks: linkedDictionaryBookmarks)
        controller.setExtraVocabulary(extraVocabulary)
        controller.setClearPaletteHistory { [weak self] in self?.paletteUsage?.update { $0.clearHistory() } }
        controller.setLearned(LearnedContents(phrases: engine, corrections: corrections))
        controller.setModelStatuses { [engine] in engine.modelStatuses }
        controller.setAutomaticJinenModel { [engine] in engine.automaticJinenModel.map { UIStrings.Settings.label(for: $0, automaticResult: nil) } }
        return controller
    }()

    /// 初期設定のウィンドウ．開くたびに作らず使い回す
    private(set) lazy var onboarding = OnboardingWindowController(settings: settings, input: .system(), openSettings: { [unowned self] in self.settingsWindow.show($0) },
                                                                     settingsPreview: { [unowned self] in self.settingsWindow.preview(of: $0) })

    /// 入力メニュー．入力欄ごとのコントローラで 1 つを共有する(InputMenuBuilder の説明)
    private(set) lazy var inputMenu = InputMenuBuilder(settings: settings, openSettings: { [unowned self] in self.settingsWindow.show() },
                                                       checkForUpdates: Self.checkForUpdates,
                                                       openWordRegistration: { [unowned self] in self.settingsWindow.showUserDictionary(word: $0, reading: $1) })

    /// 「更新を確認」(R-19)．Contents/Helpers の更新用のアプリを起動し，確認・ダウンロード・インストールはそちらに任せる．
    /// この IME はサンドボックスの中で通信の権限を持たないまま(SECURITY-MODEL.md の通信)．
    /// 更新用のアプリが無いか起動できなければ，最新のリリースのページをブラウザで開く
    private static func checkForUpdates() {
        let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "update")
        guard let updater = updaterURL(), ask(updater, .check, activates: true, failed: { error in
            logger.error("更新用のアプリを起動できませんでした: \(String(describing: error), privacy: .public)")
            Task { @MainActor in openLatestRelease() }
        }) else {
            logger.notice("更新用のアプリが無いので，最新のリリースのページを開きます")
            openLatestRelease()
            return
        }
    }

    /// 更新用のアプリに URL で頼む．サンドボックスの中からの起動の引数は，OS が捨てるため(UpdaterRequest)．頼む URL を作れなければ false
    private static func ask(_ updater: URL, _ request: UpdaterRequest, activates: Bool, failed: @escaping @Sendable (any Error) -> Void) -> Bool {
        guard let scheme = UpdaterRequest.scheme(in: Bundle(url: updater)?.infoDictionary), let url = request.url(scheme: scheme) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        configuration.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: updater, configuration: configuration) { _, error in
            if let error { failed(error) }
        }
        return true
    }

    /// 「更新を自動で確認」(R-19)．設定がオンのときだけ呼ばれる．更新用のアプリに自動の確認を頼み，前に出さずに起動する．
    /// 更新用のアプリは前の確認から 1 日が経っていなければ通信せずに終わり，新しいバージョンがあるときだけ通知で 1 度知らせる．
    /// 起動できなくても何も出さない(手動の「更新を確認」と違い，利用者が操作したのではない)
    private static func autoCheckForUpdates() {
        guard let updater = updaterURL() else { return }
        _ = ask(updater, .autoCheck, activates: false, failed: { error in
            Logger(subsystem: AppIdentity.bundleIdentifier, category: "update")
                .error("更新用のアプリを自動の確認で起動できませんでした: \(String(describing: error), privacy: .public)")
        })
    }

    private static func updaterURL() -> URL? {
        let updater = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(AppIdentity.updaterName).app", isDirectory: true)
        return FileManager.default.fileExists(atPath: updater.path) ? updater : nil
    }

    private static func openLatestRelease() {
        guard let url = URL(string: DefaultSettings.latestReleaseURL) else { return }
        NSWorkspace.shared.open(url)
    }

    func makePresenter(session: InputSession) -> ClientActionPresenter {
        ClientActionPresenter(session: session, candidatePanel: candidatePanel, modeIndicator: modeIndicator, note: note, prediction: prediction,
                              reading: reading, windows: windowOwnership, settings: settings,
                              openSettings: { [unowned self] in self.settingsWindow.show() },
                              openWordRegistration: { [unowned self] in self.settingsWindow.showUserDictionary(word: $0, reading: $1) },
                              readingOf: { [transcriber] in transcriber.reading(of: $0) }, handwriting: handwriting, palette: palette,
                              runCommand: { [unowned self] in self.commandLauncher.run($0) })
    }

    /// 候補・予測・案内のウィンドウを今使っている入力先(入力先ごとの ClientActionPresenter で共有する)
    private let windowOwnership = WindowOwnership()

    /// 「ファイルを開く」コマンドのファイルのブックマーク(この Mac だけ)
    private(set) lazy var commandBookmarks = CommandBookmarks(defaults: .standard)
    /// 読みで呼び出すコマンドを動かすもの(R-22)
    private(set) lazy var commandLauncher = CommandLauncher(bookmarks: commandBookmarks)

    /// 郵便番号のデータ(R-13)．入力欄ごとのセッションで共有し，初めて引くときに読み込む
    private(set) lazy var postalCodes: PostalCodeFile? = Bundle.main.url(forResource: "postal-codes", withExtension: "tsv").map(PostalCodeFile.init(url:))
    /// 語の意味と同音異義語の使い分けの辞書(R-08)．data/usage/usage_dict.txt と，Mozc の辞書から作った
    /// usage_dict_extra.tsv(同音異義語)と usage_dict_words.tsv(同音異義語の無い語)を同梱する
    private(set) lazy var usageDictionary: UsageDictionaryFile? = {
        let urls = [Bundle.main.url(forResource: "usage_dict", withExtension: "txt"),
                    Bundle.main.url(forResource: "usage_dict_extra", withExtension: "tsv"),
                    Bundle.main.url(forResource: "usage_dict_words", withExtension: "tsv")].compactMap { $0 }
        return urls.isEmpty ? nil : UsageDictionaryFile(urls: urls)
    }()

    /// 手書きのウィンドウ(R-14)．開くたびに作らず使い回す
    private(set) lazy var handwriting = HandwritingController(recognizer: VisionHandwritingRecognizer(), settings: settings)

    /// 絵文字と記号のパレットのデータ(R-26)．同梱のデータを裏で読み，OS の絵文字の書体で描けない新しい絵文字を除く
    private(set) lazy var paletteCatalog: PaletteCatalogFile? = Bundle.main.resourceURL
        .map { PaletteCatalogFile(url: $0.appendingPathComponent(DefaultSettings.bundledPaletteFileName), canRender: EmojiRendering.canRender) }
    /// パレットで使った文字(よく使う文字・ピン留め・肌の色)．使い方の記録と同じフォルダに置き，同期しない
    private lazy var paletteUsage: FilePaletteUsageStore? = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                                                            appropriateFor: nil, create: true))
        .map { FilePaletteUsageStore(fileURL: $0.appendingPathComponent(AppIdentity.supportDirectoryName, isDirectory: true)
            .appendingPathComponent(DefaultSettings.paletteUsageFileName)) }
    /// 入力欄ごとのセッションで共有する，パレットに使うもの．データか使い方の置き場所が無ければパレットを開かない
    private lazy var paletteServices: PaletteServices? = {
        guard let paletteCatalog, let paletteUsage else { return nil }
        return PaletteServices(catalog: paletteCatalog, usage: paletteUsage, now: Date.init, showsSelectionInClient: true)
    }()
    /// パレットのウィンドウ．開くたびに作らず使い回す
    private(set) lazy var palette = PaletteController()
    /// 変換の候補に足す絵文字を引くもの．パレットと同じデータから引き，OS が描けない絵文字を除き，選んだ肌の色と選んだ記録を使う．
    /// データか使い方の置き場所が無ければ azooKey の絵文字の辞書から引く
    private lazy var emojiLookup: any EmojiLooking = {
        guard let paletteCatalog, let paletteUsage else { return engine }
        return PaletteEmojiLookup(catalog: paletteCatalog, usage: paletteUsage, settings: settings, now: Date.init)
    }()
}

/// 本番と開発版(Debug)で変わる値．どちらも Info.plist から読む(apps/macos/project.yml の configs)
enum AppIdentity {
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "men.haji.inputmethod.Hajime"
    static let supportDirectoryName = Bundle.main.infoDictionary?["HajimeSupportDirectoryName"] as? String ?? "men.haji.inputmethod"
    static let japaneseModeID = InputModeID.japanese(of: bundleIdentifier)
    static let directModeID = InputModeID.direct(of: bundleIdentifier)
    /// Info.plist の ComponentInputModeDict のキー．OS は setValue でこの値を渡してくる
    static let japaneseModeKey = "com.apple.inputmethod.Japanese"
    static let directModeKey = "com.apple.inputmethod.Roman"
    /// Contents/Helpers に入れた更新用のアプリの名前(apps/macos/project.yml の HajimeUpdater の PRODUCT_NAME)
    static let updaterName = "Hajime IME Updater"
    /// Contents/Helpers に入れた，入力ソースの登録を直す補助のアプリの名前(apps/macos/project.yml の HajimeInputSourceHelper の PRODUCT_NAME)
    static let inputSourceHelperName = "Hajime IME Input Source Helper"

    /// リリース候補の印まで含むバージョン(0.5.0-rc1)
    static let version = ReleaseVersion(bundleInfo: Bundle.main.infoDictionary)?.description
    static var versionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        return "Hajime (\(version))"
    }

    /// 設定と学習のデータを置くフォルダ(コンテナの中の Application Support)
    static func supportDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(supportDirectoryName, isDirectory: true)
    }
}
