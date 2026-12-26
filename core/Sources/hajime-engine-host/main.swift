#if os(Windows) || os(Linux) || os(macOS)
import Dispatch
import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimeIPC
import HajimePersistence

/// 変換のエンジンのプロセス．Windows は名前付きパイプ，Linux は Unix ドメインソケットで枠組みのフロントエンドとつなぐ(ADR 0003・0012)．
/// macOS では入力メソッドが core を直接使うので，ここは Linux 向けの接続を macOS で試すときだけ使う
enum HostPaths {
    #if os(Windows)
    /// 設定(移動プロファイルで運ぶ)
    static var roaming: URL { directory(environment: "APPDATA", fallback: nil) }
    /// 学習データ・使い方の記録・取り込んだ辞書(この PC だけのもの)
    static var local: URL { directory(environment: "LOCALAPPDATA", fallback: nil) }
    static let versionString = "Hajime for Windows"
    #else
    /// 設定(XDG Base Directory の config)
    static var roaming: URL { directory(environment: "XDG_CONFIG_HOME", fallback: ".config") }
    /// 学習データ・使い方の記録・取り込んだ辞書(XDG Base Directory の data)
    static var local: URL { directory(environment: "XDG_DATA_HOME", fallback: ".local/share") }
    static let versionString = "Hajime for Linux"
    #endif

    /// name の環境変数の場所．無ければホームの fallback(Linux)か一時フォルダ
    private static func directory(environment name: String, fallback: String?) -> URL {
        // XDG の値は絶対パスのときだけ使う(XDG Base Directory の決まり)
        let value = ProcessInfo.processInfo.environment[name].flatMap { !$0.isEmpty && (fallback == nil || $0.hasPrefix("/")) ? $0 : nil }
        let base = value.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? fallback.map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("haji.men", isDirectory: true).appendingPathComponent("IME", isDirectory: true)
    }

    /// 実行ファイルと一緒に置いたもの(Zenzai モデル・かな漢字変換の辞書・連想の辞書・郵便番号のデータ)
    static var installation: URL {
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    }

    /// モデルと辞書のフォルダと，設定の画面の場所(Windows では実行ファイルと別の場所に置く)
    static let layout = InstallationLayout(program: installation)
}

/// 英単語の辞書が無いときの代わり．英単語の綴りの補正だけを止め，入力は続ける(Linux 向けの接続を macOS で試すとき)
final class UnavailableEnglishLexicon: EnglishLexicon {
    func isWord(_ text: String) -> Bool { false }
    func suggestions(for text: String) -> [String] { [] }
}

/// インストール先に置いた Zenzai モデルと Jinen モデル(Zenzai\・Jinen\)とかな漢字変換の辞書(Dictionary\)と言語モデル(LanguageModel\)と探索のデータ(SearchTables\)を，同時に確かめて読む．
/// 無いか，大きさとハッシュが合わないものは使わずに動く(モデルが無ければ Zenzai なし・合議なし，辞書が無ければ azooKey に同梱の辞書，言語モデルが無ければ並べ直しなし)
@MainActor
func loadStartupResources()
    -> (zenzai: ZenzaiModel?, fastZenzai: ZenzaiModel?, jinen: JinenModel?, fastJinen: JinenModel?, nihongoKit: ZenzaiModel?, dictionary: BundledDictionary?,
        dictionaryFailure: BundledDictionary.VerificationError?,
        languageModel: CharacterNGramModel?, searchTables: (directory: URL, records: (any VerificationRecordStoring)?, appVersion: String),
        extraVocabulary: ExtraVocabulary) {
    let models = HostPaths.layout.data("Zenzai")
    let jinen = HostPaths.layout.data("Jinen")
    // 前回確かめて合ったファイルが変わっていなければ，ハッシュを求め直さない(ADR 0017)．記録はこの PC の本人だけの場所に置く．
    // エンジンはアプリのバージョンを持たないので，実行ファイル自身を見分ける値を使う(入れ直せば変わる)．読めなければ記録を使わない
    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let version = StartupResources.executableIdentity(at: executable)
    // 利用者が追加した大きい辞書．使わない版を消すのは，辞書を開く前のここだけ
    let records = version.map { version -> any VerificationRecordStoring in
        let own = FileVerificationRecordStore(fileURL: HostPaths.local.appendingPathComponent(DefaultSettings.verificationRecordFileName))
        #if os(Linux) || os(Windows)
        // 入れるときに確かめた記録があれば，初めての起動でもハッシュを求めない(verifyInstallation)
        let installed = HostPaths.installation.appendingPathComponent(InstalledVerificationRecordStore.fileName)
        return InstalledVerificationRecordStore(own: own, installed: installed, appVersion: version)
        #else
        return own
        #endif
    }
    let vocabulary = ExtraVocabularyStore(root: HostPaths.local.appendingPathComponent(DefaultSettings.extraVocabularyDirectoryName, isDirectory: true),
                                          records: records, appVersion: version ?? "")
    vocabulary.discardUnused()
    let tablesDirectory = HostPaths.layout.data(SearchTables.directoryName)
    let resources = StartupResources.verified(
        zenzai: models.appendingPathComponent(ZenzaiModel.Variant.small.fileName),
        fastZenzai: models.appendingPathComponent(ZenzaiModel.Variant.xsmall.fileName),
        jinen: jinen.appendingPathComponent(JinenModel.Variant.small.fileName),
        fastJinen: jinen.appendingPathComponent(JinenModel.Variant.xsmall.fileName),
        nihongoKit: HostPaths.layout.data(ZenzaiModel.NihongoKit.directoryName).appendingPathComponent(ZenzaiModel.NihongoKit.fileName),
        dictionary: HostPaths.layout.data(BundledDictionary.directoryName),
        languageModel: HostPaths.layout.data(LanguageModelFile.directoryName)
            .appendingPathComponent(LanguageModelFile.fileName),
        extraVocabulary: vocabulary,
        records: records,
        appVersion: version ?? "")
    return (accepted(resources.zenzai, name: "Zenzai(small)"), accepted(resources.fastZenzai, name: "Zenzai(xsmall)"),
            accepted(resources.jinen, name: "jinen(small)"), accepted(resources.fastJinen, name: "jinen(xsmall)"),
            accepted(resources.nihongoKit, name: "nihongoKit"),
            accepted(resources.dictionary, name: "同梱の辞書"), resources.dictionaryFailure,
            accepted(resources.languageModel, name: "言語モデル"),
            // 探索のデータは合わせて約 300 MB あり，初回はハッシュを求めるのに時間がかかる．起動を待たせないよう，ここでは確かめず，
            // エンジンを作ったあとに裏で確かめて読み，読み終えたら切り替える(loadSearchTablesInBackground)
            (tablesDirectory, records, version ?? ""),
            ExtraVocabulary(store: vocabulary, outcome: resources.extraVocabulary, resolve: { LocalFilePath.url($0) }))
}

/// 確かめた結果を使うものにする．合わなければ理由を書いて使わない(中身は書かない．ファイルの種類と理由だけ)
private func accepted<Value, Failure: Error>(_ result: Result<Value, Failure>?, name: String) -> Value? {
    switch result {
    case .success(let value):
        return value
    case .failure(let error):
        FileHandle.standardError.write(Data("\(name)を使いません: \(error)\n".utf8))
        return nil
    case nil:
        return nil
    }
}

/// 終わるように頼まれたら，学習と記録を書き出してから終わる．頼み方は，Linux と macOS では signal(SIGTERM・SIGINT・SIGHUP)，Windows では ExitRequest．
///
/// 終わるときは exit を使わない．exit は静的な変数を片づけるので，まだ動いている裏の推論が，片づけた後のデータを読んで落ちることがある．
/// メインスレッドが塞がっていても，頼まれてから exitLimit で必ず終わる(設定・記録・学習はどれも，書き終えるまで前のファイルを残すので，途中で終わっても前の内容で始められる)
@MainActor
final class TerminationHandler {
    #if !os(Windows)
    private var sources: [any DispatchSourceSignal] = []
    #endif

    init(flush: @escaping @MainActor @Sendable () -> Void) {
        // 裏のキューやスレッドで動くので，MainActor の処理と見なされないよう @Sendable を付ける(付けないと，動いたところで落ちる)
        let requested: @Sendable () -> Void = {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + DefaultSettings.exitLimit) { @Sendable in Self.exitNow() }
            DispatchQueue.main.async { @Sendable in
                MainActor.assumeIsolated { flush() }
                Self.exitNow()
            }
        }
        #if os(Windows)
        ExitRequest.listen(requested)
        #else
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler(handler: requested)
            source.resume()
            sources.append(source)
        }
        #endif
    }

    private nonisolated static func exitNow() {
        #if os(Windows)
        ExitRequest.exitNow()
        #else
        _exit(0)
        #endif
    }
}

@MainActor
final class SettingsWatcher {
    private static let interval = DispatchTimeInterval.milliseconds(Int(DefaultSettings.settingsFileWatchInterval * 1000))
    private let settings: FileSettingsStore
    private let url: URL
    private var last: Date?
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    init(settings: FileSettingsStore, url: URL) {
        self.settings = settings
        self.url = url
        self.last = Self.modificationDate(of: url)
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.resume()
    }

    private func check() {
        let date = Self.modificationDate(of: url)
        // 起動したときに開けなかったファイルは，日時が変わらなくても読み直す
        guard date != last || settings.awaitsFile else { return }
        last = date
        settings.reload()
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}

/// リンクした辞書のファイルが更新されたかを，決まった間隔で確認する．
/// 確認はメインスレッドの外で進み(LinkedDictionaries.refresh)，前の確認が終わっていなければ何もしない
@MainActor
final class LinkedDictionaryWatcher {
    private static let interval = DispatchTimeInterval.milliseconds(Int(DefaultSettings.linkedDictionaryCheckInterval * 1000))
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    init(dictionaries: LinkedDictionaries) {
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval)
        timer.setEventHandler { [weak dictionaries] in
            MainActor.assumeIsolated { dictionaries?.refresh() }
        }
        timer.resume()
    }
}

/// 「更新を自動で確認」(R-19)を頼む時刻かを，決まった間隔で見る．見るだけでは通信しない．
/// 設定がオンのときだけ，設定の画面のアプリ(hajime-settings)を自動の確認だけの引数で起動する(通信するのはそのアプリで，手動の「更新を確認」と同じ通信先・同じ内容)
@MainActor
final class UpdateAutoCheckWatcher {
    private static let startDelay = DispatchTimeInterval.milliseconds(Int(DefaultSettings.updateAutoCheckStartDelay * 1000))
    private static let pollInterval = DispatchTimeInterval.milliseconds(Int(DefaultSettings.updateAutoCheckPollInterval * 1000))
    private let scheduler: UpdateAutoCheckScheduler
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    init(scheduler: UpdateAutoCheckScheduler) {
        self.scheduler = scheduler
        // 起動した直後は重くしないよう，最初に見るのは待ってから
        timer.schedule(deadline: .now() + Self.startDelay, repeating: Self.pollInterval)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { _ = self?.scheduler.poll() }
        }
        timer.resume()
    }
}

/// エンジンへの要求が短く途切れるたびに，使い終わったメモリーを OS に返すもの．打鍵を待たせないよう，メインスレッドの外で返す
@MainActor
private func makeMemoryReturn() -> IdleAction {
    let schedule: IdleAction.Schedule = { seconds, body in
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { body() } }
    }
    return IdleAction(delay: DefaultSettings.freedMemoryReturnDelay, schedule: schedule) {
        DispatchQueue.global(qos: .utility).async { FreedMemory.returnToSystem() }
    }
}

/// エンジンへの要求が長く来なくなったら，合議の相手のモデル(jinen)を手放して常駐メモリーを減らすもの．
/// 手放しても変換の結果は変わらない(次の合議で読み直す)．空いたメモリーは，Linux では OS にも返す
@MainActor
private func makeJinenRelease(_ engine: any ConversionEngine) -> IdleAction {
    let schedule: IdleAction.Schedule = { seconds, body in
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { body() } }
    }
    return IdleAction(delay: DefaultSettings.jinenReleaseDelay, schedule: schedule) { [weak engine] in
        guard engine?.releaseIdleOtherModel(after: .seconds(DefaultSettings.jinenReleaseDelay)) == true, FreedMemory.isSupported else { return }
        DispatchQueue.global(qos: .utility).async { FreedMemory.returnToSystem() }
    }
}

#if os(Linux) || os(Windows)
/// 入れる処理(Linux のパッケージは root，Windows のインストーラーは SYSTEM)から呼ぶ引数．同梱のモデルと辞書と探索のデータを確かめ，結果をインストール先に書いて終わる．
/// 利用者の初めての起動が，数百 MB を確かめ終えるまで待たされないようにする．書けなくても，起動のときに確かめるだけで入力はできる
private let verifyInstallationArgument = "--verify-installation"

private func verifyInstallation() -> Int32 {
    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    guard let version = StartupResources.executableIdentity(at: executable) else { return 1 }
    let installation = HostPaths.installation
    let models = HostPaths.layout.data("Zenzai")
    let jinen = HostPaths.layout.data("Jinen")
    let collected = CollectedVerificationRecord()
    _ = StartupResources.verified(
        zenzai: models.appendingPathComponent(ZenzaiModel.Variant.small.fileName),
        fastZenzai: models.appendingPathComponent(ZenzaiModel.Variant.xsmall.fileName),
        jinen: jinen.appendingPathComponent(JinenModel.Variant.small.fileName),
        fastJinen: jinen.appendingPathComponent(JinenModel.Variant.xsmall.fileName),
        nihongoKit: HostPaths.layout.data(ZenzaiModel.NihongoKit.directoryName).appendingPathComponent(ZenzaiModel.NihongoKit.fileName),
        dictionary: HostPaths.layout.data(BundledDictionary.directoryName),
        languageModel: HostPaths.layout.data(LanguageModelFile.directoryName)
            .appendingPathComponent(LanguageModelFile.fileName),
        searchTables: HostPaths.layout.data(SearchTables.directoryName),
        records: collected, appVersion: version)
    guard let record = collected.load(), !record.entries.isEmpty else { return 1 }
    do {
        try InstalledVerificationRecordStore.write(record, to: installation.appendingPathComponent(InstalledVerificationRecordStore.fileName))
        return 0
    } catch {
        FileHandle.standardError.write(Data("確かめた記録を書けません: \(error)\n".utf8))
        return 1
    }
}

/// 確かめた記録を受け取るだけの入れ物
private final class CollectedVerificationRecord: VerificationRecordStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var record: VerificationRecord?

    func load() -> VerificationRecord? { lock.withLock { record } }
    func save(_ record: VerificationRecord) { lock.withLock { self.record = record } }
}
#endif

#if os(Windows)
private let stopRunningArgument = "--stop-running"
/// インストーラーが，古い版のエンジンを止めてすぐに起動するときの引数(apps/windows/installer/hajime.wxs の SwitchStart)
private let waitForPreviousArgument = "--wait-for-previous"
/// 古い版のパイプが空くのを待つ上限．止まったプロセスのパイプは，ふつうはすぐに空く
private let previousEngineWait = Duration.seconds(15)
private let previousEnginePoll = 0.05

/// 名前付きパイプで待ち受ける．古い版を止めた直後に起動したときは，古い版のパイプが空くまで少し待つ．
/// 学習と設定のファイルは，パイプを取ったあとで開くので，古い版と新しい版が同時に書くことはない
@MainActor
private func listen(_ name: String) throws(NamedPipeError) -> NamedPipeListener {
    let waits = CommandLine.arguments.dropFirst().first == waitForPreviousArgument
    let deadline = ContinuousClock.now + previousEngineWait
    while true {
        do {
            return try NamedPipeListener(name: name)
        } catch {
            guard waits, error.isAlreadyRunning, ContinuousClock.now < deadline else { throw error }
        }
        Thread.sleep(forTimeInterval: previousEnginePoll)
    }
}
#endif

@MainActor
func run() -> Int32 {
    #if os(Linux) || os(Windows)
    if CommandLine.arguments.dropFirst().first == verifyInstallationArgument { return verifyInstallation() }
    #endif
    #if os(Windows)
    // 動いているエンジンに，書き出してから終わるように頼む(インストーラーが，古い版を止める前に使う)．終わりの値は ExitRequest.Outcome
    if CommandLine.arguments.dropFirst().first == stopRunningArgument {
        return ExitRequest.send(waiting: DefaultSettings.exitLimit + DefaultSettings.exitFlushLimit).rawValue
    }
    let engineListener: NamedPipeListener
    let windowListener: NamedPipeListener
    do {
        engineListener = try listen(NamedPipeName.engine())
        windowListener = try listen(NamedPipeName.candidateWindow())
    } catch where error.isAlreadyRunning {
        return 0
    } catch {
        FileHandle.standardError.write(Data("名前付きパイプを作れません: \(error)\n".utf8))
        return 1
    }
    EngineProcess.requestFullExecutionSpeed()
    let candidateWindow = HostPaths.installation.appendingPathComponent("hajime-candidates.exe")
    #else
    let engineListener: UnixSocketListener
    let windowListener: UnixSocketListener
    let panelListener: UnixSocketListener
    do {
        engineListener = try UnixSocketListener(path: UnixSocketPath.engine())
        windowListener = try UnixSocketListener(path: UnixSocketPath.candidateWindow())
        panelListener = try UnixSocketListener(path: UnixSocketPath.candidatePanel())
    } catch where error.isAlreadyRunning {
        return 0
    } catch {
        FileHandle.standardError.write(Data("ソケットを作れません: \(error)\n".utf8))
        return 1
    }
    let candidateWindow = HostPaths.installation.appendingPathComponent("hajime-candidate-ui")
    #endif
    // 候補ウィンドウは，辞書とモデルを読み込むあいだに起動しておく(起動してすぐの候補を早く出すため)．
    // 待ち受けのソケットはもうあるので候補ウィンドウはすぐにつなぎ，エンジンが受け付けて挨拶を送るまで待つ．
    // Linux では，ウィンドウを出せる画面(X11．Wayland のセッションでは XWayland)が無ければ候補ウィンドウはすぐ終わり，
    // 候補は Fcitx 5 のアドオンが Fcitx 5 の候補の一覧に出す
    #if os(Windows)
    let candidateProcess = FileManager.default.fileExists(atPath: candidateWindow.path) ? try? ChildProcess(candidateWindow) : nil
    #else
    var candidateProcess: Process?
    if FileManager.default.fileExists(atPath: candidateWindow.path) {
        let process = Process()
        process.executableURL = candidateWindow
        if (try? process.run()) != nil { candidateProcess = process }
    }
    #endif

    let settings = FileSettingsStore(fileURL: HostPaths.roaming.appendingPathComponent("settings.json"))
    let memory = HostPaths.local.appendingPathComponent("memory", isDirectory: true)
    // 学習のデータの場所は変換エンジンを用意するときに必ず作るので，もうあれば前から使っている人
    settings.prepareFirstUse(hasUsedBefore: FileManager.default.fileExists(atPath: memory.path))
    var resources = loadStartupResources()
    let zenzai = resources.zenzai
    let engine: any ConversionEngine
    do {
        #if AzooKey
        engine = try AzooKeyConverterEngine(memoryDirectory: memory, versionString: HostPaths.versionString, zenzai: zenzai,
                                            fastZenzai: resources.fastZenzai, jinen: resources.jinen, fastJinen: resources.fastJinen,
                                            nihongoKit: resources.nihongoKit,
                                            dictionaryDirectory: resources.dictionary?.url, languageModel: resources.languageModel,
                                            searchModel: nil, readingIndexFile: resources.dictionary?.readingIndexURL,
                                            readingShares: resources.dictionary?.readingShares)
        #else
        // 自作のかな漢字変換のエンジン(azooKey の fork を組み込まない形)．辞書は同梱の辞書のディレクトリの HJCD を読む
        let dictionaryDirectory = resources.dictionary?.url ?? HostPaths.installation.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true)
        engine = try HajimeConverterEngine(dictionaryFile: dictionaryDirectory.appendingPathComponent(DefaultSettings.converterDictionaryFileName),
                                           readingShares: resources.dictionary?.readingShares, memoryDirectory: memory,
                                           readingIndexFile: resources.dictionary?.readingIndexURL, versionString: HostPaths.versionString)
        #endif
    } catch {
        FileHandle.standardError.write(Data("変換エンジンを用意できません: \(error)\n".utf8))
        // 先に起動した候補ウィンドウは，つなぐ相手が無いまま残らないよう終える
        candidateProcess?.terminate()
        return 1
    }
    // エンジンに渡したので，ここでは持たない．探索のデータに切り替わったときに，使わなくなった言語モデルを手放せるようにする
    resources.languageModel = nil
    engine.onModelLoadFailure = { model, reason in
        FileHandle.standardError.write(Data("\(model)を読み込めません: \(reason)\n".utf8))
    }
    engine.apply(settings.current)
    // 探索のデータは裏で確かめて読み，読み終えたらその場で探索のデータを使う変換に切り替える
    engine.loadSearchTablesInBackground(at: resources.searchTables.directory, records: resources.searchTables.records,
                                        appVersion: resources.searchTables.appVersion) { error in
        FileHandle.standardError.write(Data("探索のデータを使いません: \(error)\n".utf8))
    }
    // 同梱の辞書が合わずに起動したら，しばらくして確かめ直し，合えば切り替える(更新の途中で起動したとき)
    #if AzooKey
    (engine as? AzooKeyConverterEngine)?.retryDictionaryInBackground(at: HostPaths.installation.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true),
                                       after: resources.dictionaryFailure, records: resources.searchTables.records,
                                       appVersion: resources.searchTables.appVersion) { result in
        FileHandle.standardError.write(Data("同梱の辞書を確かめ直しました: \(result)\n".utf8))
    }
    #endif
    // リンクした辞書．一覧はこの端末だけのもの(パスは端末ごとに違う)なので Local に置く．
    // ファイルは起動を待たせないようメインスレッドの外で読み，読めた単語が届いたら変換エンジンに渡す
    let linkedDictionaries = LinkedDictionaries(
        store: FileLinkedDictionaryListStore(fileURL: HostPaths.local.appendingPathComponent(DefaultSettings.linkedDictionariesFileName)),
        files: LinkedDictionaryFile(), now: { Date() })
    linkedDictionaries.observe { [weak engine] in engine?.setLinkedDictionaryEntries($0) }
    let usage = FileUsageStore(fileURL: HostPaths.local.appendingPathComponent("usage.json"), settings: settings)
    let calendar = SystemCalendar(clock: { Date() })
    let dictionaries = ImportedDictionaryStore(directory: HostPaths.local.appendingPathComponent("dictionaries", isDirectory: true))
    // 同梱の辞書の中の専門用語の辞書(R-29)．同梱の辞書が無いか古ければ使わない
    let terms = resources.dictionary?.termDictionaryURL.map { TermDictionaryStore(url: $0) }
    let associations = AssociationDictionaryStore(
        directory: HostPaths.local.appendingPathComponent("associations", isDirectory: true),
        bundledSource: HostPaths.installation.appendingPathComponent(DefaultSettings.bundledAssociationFileName), settings: settings)
    associations.preloadBundled()
    let postalTable = HostPaths.installation.appendingPathComponent("postal-codes.tsv")
    let postalCodes = FileManager.default.fileExists(atPath: postalTable.path) ? PostalCodeFile(url: postalTable) : nil
    let usageTables = ["usage_dict.txt", "usage_dict_extra.tsv", "usage_dict_words.tsv"].map { HostPaths.installation.appendingPathComponent($0) }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
    let usageDictionary = usageTables.isEmpty ? nil : UsageDictionaryFile(urls: usageTables)
    // 語の意味の辞書は数 MB あるので，注釈を出す設定なら起動したら裏で読み始める
    if settings.current.homophoneNotes { usageDictionary?.preload() }
    // 英語の語の辞書(R-24)．インストール先の english-terms.txt と設定で足した語をまとめて引き，変換の候補と英単語の補正で共有する
    let englishTerms = EnglishTerms(bundled: EnglishTermFile(url: HostPaths.installation.appendingPathComponent(DefaultSettings.bundledEnglishTermFileName)),
                                    settings: settings)
    // 英単語の辞書は Windows のスペルチェッカー(macOS の NSSpellChecker と同じ役)
    #if os(Windows)
    let spellChecker = WindowsSpellCheckerLexicon()
    if !spellChecker.isAvailable {
        // 英単語の綴りの補正だけを止めて，入力は続ける(英語の語の辞書の語は補正する)
        FileHandle.standardError.write(Data("英語のスペルチェッカーを使えません(\(spellChecker.openStatus))．英単語の綴りの補正をしません\n".utf8))
    }
    #elseif os(Linux)
    // Linux は Hunspell と英語の辞書(distro のパッケージ)を使う
    let spellChecker = HunspellLexicon()
    if !spellChecker.isAvailable {
        FileHandle.standardError.write(Data("Hunspell か英語の辞書(en_US)を使えません．英単語の綴りの補正をしません\n".utf8))
    }
    #else
    let spellChecker = UnavailableEnglishLexicon()
    #endif
    // 英単語かどうかは，同梱の英単語のデータでも答える(OS や入っている辞書によらず同じ語を英単語にする)
    let englishWords = EnglishWordFile(url: HostPaths.installation.appendingPathComponent(DefaultSettings.bundledEnglishWordFileName))
    let englishFrequencies = EnglishWordFrequencyFile(url: HostPaths.installation.appendingPathComponent(DefaultSettings.bundledEnglishWordFrequencyFileName))
    let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: englishWords, frequencies: englishFrequencies), terms: englishTerms)
    // 打ち間違いの訂正は時間がかかるので，別の変換器で裏で求める(nihongoKit か Zenzai があるときだけ．nihongoKit を先に使う．macOS の CompositionRoot と同じ)
    #if AzooKey
    let typoService: (any TypoCorrecting)? = (resources.nihongoKit ?? zenzai).map { ZenzaiTypoService(zenzai: $0, memoryDirectory: memory, versionString: HostPaths.versionString) }
    #else
    // 自作のエンジンの打ち間違いの訂正(自作の推論)はまだ無い
    let typoService: (any TypoCorrecting)? = nil
    #endif
    // 直した変換の記録(文脈学習．R-33)．学習データと同じフォルダに置く
    let corrections = FileCorrectionLedgerStore(fileURL: memory.appendingPathComponent(DefaultSettings.correctionLedgerFileName), settings: settings)
    // 候補の指示は候補ウィンドウ(hajime-candidate-ui)が受け取る．Linux では，候補のウィンドウを入力位置に置けない入力欄(Wayland)の
    // セッションの指示を，Fcitx 5 のアドオン(panel)が受け取って，入力位置のウィンドウに自分で描くか，Fcitx 5 の候補の一覧に出す
    let window = CandidateWindowLink()
    let sendToWindow: (WireUiCommand) -> Void = { window.send($0) }
    #if !os(Windows)
    let panel = CandidateWindowLink()
    #endif
    #if os(Windows)
    let settingsApp = HostPaths.layout.root.appendingPathComponent("hajime-settings.exe")
    #else
    let settingsApp = HostPaths.installation.appendingPathComponent("hajime-settings")
    #endif

    // 設定の同期(R-15)．同期の記録とフォルダはこの PC だけのもの(移動プロファイルで運ばない)なので Local に置く
    let synchronizer = SettingsSynchronizer(settings: settings,
                                            stateStore: FileSyncStateStore(fileURL: HostPaths.local.appendingPathComponent("sync-state.json")))
    let sync = PathSyncCoordinator(synchronizer: synchronizer,
                                   runner: FolderSyncRunner(synchronizer: synchronizer, settings: settings, dictionaries: dictionaries),
                                   settings: settings)
    let files = SettingsFiles(settings: settings, dictionaries: dictionaries, associations: associations)

    // 設定の画面の「試す」は，入力と同じ変換器と英単語の辞書で英語と日本語を見分ける(macOS と同じ)
    let preview = WordLanguagePreview(converter: SupplementedConverter(engine.makeSession(), settings: settings, calendar: calendar, englishTerms: englishTerms),
                                      lexicon: lexicon, settings: settings)
    // 変換マクロの「試す」は，入力と同じ日時と乱数で見本の語に当てる(macOS と同じ)
    let macroPreview = ConversionMacroPreview(settings: settings, calendar: calendar)
    // 戻した補正を設定の「直さない語句」に覚える(macOS の CompositionRoot と同じ)
    let rejections = SettingsCorrectionRejections(settings: settings)
    // 予測に出した語句を設定の「予測に表示しない語句」に入れる(macOS の CompositionRoot と同じ)
    let predictionHiding = SettingsPredictionHiding(settings: settings)
    // 絵文字と記号のパレット(R-26)．描くのは候補ウィンドウ．エンジンのプロセスは書体を確かめられないので，
    // 描ける絵文字のバージョンは，Windows はビルド番号から，Linux は決めた値(DefaultSettings.linuxEmojiVersion)にする
    #if os(Windows)
    let emojiVersion = EmojiVersion.supportedOnWindows(build: ProcessInfo.processInfo.operatingSystemVersion.patchVersion)
    #else
    let emojiVersion = DefaultSettings.linuxEmojiVersion
    #endif
    let paletteCatalog = PaletteCatalogFile(url: HostPaths.installation.appendingPathComponent(DefaultSettings.bundledPaletteFileName), maximumVersion: emojiVersion)
    // 絵文字に変換するときも同じデータから引く(描ける絵文字だけを出すため)
    if settings.current.palette || settings.current.emojiConversion { paletteCatalog.preload() }
    let paletteUsage = FilePaletteUsageStore(fileURL: HostPaths.local.appendingPathComponent(DefaultSettings.paletteUsageFileName))
    let palette: PaletteServices? = PaletteServices(catalog: paletteCatalog, usage: paletteUsage, now: { Date() }, showsSelectionInClient: false)
    let resetPaletteHistory: () -> Void = { paletteUsage.update { $0.clearHistory() } }
    let emoji = PaletteEmojiLookup(catalog: paletteCatalog, usage: paletteUsage, settings: settings, now: { Date() })
    // 長い文のまとまりと先の枝の丸を描けるのは，候補ウィンドウと，候補ウィンドウと同じ画像を描く Fcitx 5 のアドオンのウィンドウ(Wayland の入力位置のウィンドウ)だけ．
    // Fcitx 5 の候補の一覧に出すセッション(drawsBranches が false)では
    // どちらも描けないので使わない(区切ると文節へ移るキーが見えている並びとずれ，丸を出すと見えない丸に入る)．パレットも候補ウィンドウのウィンドウなので渡さない
    // 再変換で，OS が読みを教えない文字の読みを求めるもの．表記の索引の無い古い辞書では使わない
    #if AzooKey
    let surfaceReadings: (any SurfaceReadingLookup)? = resources.dictionary.flatMap { dictionary in
        dictionary.surfaceIndexURL.flatMap { SurfaceReader(indexFile: $0, dictionaryDirectory: dictionary.url) }
    }
    #else
    // 再変換で読みを求めるもの(表記の索引)は，自作のエンジンではまだ無い
    let surfaceReadings: (any SurfaceReadingLookup)? = nil
    #endif
    let makeInputSession: (_ drawsBranches: Bool) -> InputSession = { drawsBranches in
        // エンジンのセッションは，候補を文脈で並べ替える採点(検証木)も受け持つ．合議はこのプロセスの中で行う(ADR 0016)
        let engineSession = engine.makeSession()
        return InputSession(converter: SupplementedConverter(engineSession, settings: settings, calendar: calendar, postalCodes: postalCodes, dictionaries: dictionaries,
                                                             terms: terms, emoji: emoji, lexicon: lexicon, englishTerms: englishTerms,
                                                             linkedDictionaries: linkedDictionaries, corrections: corrections),
                            lexicon: lexicon, settings: settings, usage: usage, typoService: typoService, associations: associations,
                            keyNames: .windows, branchStations: drawsBranches, groupsBranchSegments: drawsBranches, rejections: rejections, predictionHiding: predictionHiding, usageDictionary: usageDictionary,
                            palette: drawsBranches ? palette : nil, calendar: calendar, scorer: engineSession, fusing: engineSession, corrections: corrections,
                            surfaceReadings: surfaceReadings)
    }
    #if os(Windows)
    let clientDisplay: EngineService.ClientDisplay? = nil
    #else
    // アドオンが候補ウィンドウと同じ画像を描くセッション(drawsWindow)は，候補ウィンドウに出すセッションと同じ中身にする．
    // パレットと手書きのウィンドウは，このセッションでも候補ウィンドウのプロセスが別のウィンドウに出す
    let clientDisplay: EngineService.ClientDisplay? = EngineService.ClientDisplay(makeSession: { makeInputSession(false) },
                                                                                  makeWindowSession: { makeInputSession(true) }, ui: { panel.send($0) })
    #endif
    let service = EngineService(
        makeSession: { makeInputSession(true) },
        settings: settings,
        ui: sendToWindow,
        openSettings: { arguments in
            guard FileManager.default.fileExists(atPath: settingsApp.path) else { return }
            // 開くページなどの指示だけを渡す．登録する語は引数に入れず，設定の画面が takeWordRegistration で受け取る
            #if os(Windows)
            // 前に出る許しを，起動した設定の画面に渡す(許しを受けているのは入力先のアプリから許されたこのプロセスだけ)
            _ = try? ChildProcess(settingsApp, arguments: arguments).allowForeground()
            #else
            let process = Process()
            process.executableURL = settingsApp
            process.arguments = arguments
            try? process.run()
            #endif
        },
        hints: { FooterHints.make(for: $0, settings: $1) },
        listHints: { FooterHints.make(for: $0, settings: $1) },
        placedHints: { FooterHints.placed(for: $0, settings: $1) },
        typoService: typoService,
        sync: sync,
        files: files,
        services: SettingsServices(
            resetLearning: { [engine, corrections] in
                engine.resetLearning()
                corrections.removeAll()
            },
            usage: usage,
            resetPaletteHistory: resetPaletteHistory,
            previewLanguage: { preview.preview($0, precedingText: $1) },
            previewMacros: { macroPreview.preview(text: $0, reading: $1, pattern: $2) },
            automaticJinenModel: { [engine] in engine.automaticJinenModel?.rawValue },
            setAsideSettingsFile: settings.setAsideFile?.lastPathComponent,
            learned: LearnedContents(phrases: engine, corrections: corrections),
            modelStatuses: { [engine] in engine.modelStatuses },
            version: HostPaths.layout.version
        ),
        runCommand: { command in
            // 読みで呼び出すコマンド(R-22)．エンジンのプロセスで動かす
            #if os(Windows)
            WindowsCommandLauncher.run(command)
            #elseif os(Linux)
            LinuxCommandLauncher.run(command)
            #else
            _ = command
            #endif
        },
        // 入力欄から外れたら，学んだことと使い方の記録を書き出す(macOS の入力コントローラの deactivateServer と同じ．
        // 使い方の記録は 20 回ごとにしか保存しないので，書き出さないとエンジンが終わるときに残りを失う)
        flushLearning: { [engine, usage, corrections] in
            engine.flushLearning()
            corrections.flush()
            usage.flush()
        },
        log: { message in
            #if os(Windows)
            EngineProcess.debugLog(message)
            #endif
        },
        // 打っているあいだの変換は裏で求め，キーへの応答では待たない(届いた変換は DLL の次の wake で渡す)
        defersConversion: true,
        clientDisplay: clientDisplay,
        linkedDictionaries: linkedDictionaries,
        extraVocabulary: resources.extraVocabulary
    )
    settings.observe { [weak engine] in
        engine?.apply($0)
        sendToWindow(.setPresentation(presentation: service.presentation))
        #if !os(Windows)
        panel.send(.setPresentation(presentation: service.presentation))
        #endif
    }
    engine.warmUp()
    // サインアウト・シャットダウン・更新で終わるように頼まれたら，学習と記録を書き出してから終わる
    let termination = TerminationHandler { [engine, usage, corrections] in
        _ = engine.flushLearningBeforeExit(within: .seconds(DefaultSettings.exitFlushLimit))
        corrections.flush()
        usage.flush()
    }
    sync.start()
    let watcher = SettingsWatcher(settings: settings, url: HostPaths.roaming.appendingPathComponent("settings.json"))
    let linkedDictionaryWatcher = LinkedDictionaryWatcher(dictionaries: linkedDictionaries)
    // 「更新を自動で確認」(R-19)．既定ではオフ．オンのときだけ，1 時間ごとに設定の画面のアプリの自動の確認を起動する．
    // 前の確認から 1 日が経っていなければ，そのアプリは通信せずに終わる
    let updateAutoCheck = UpdateAutoCheckWatcher(scheduler: UpdateAutoCheckScheduler(
        isEnabled: { settings.current.checksForUpdates }, now: { Date() },
        launch: {
            guard FileManager.default.fileExists(atPath: settingsApp.path) else { return }
            #if os(Windows)
            _ = try? ChildProcess(settingsApp, arguments: [DefaultSettings.updateAutoCheckArgument])
            #else
            let process = Process()
            process.executableURL = settingsApp
            process.arguments = [DefaultSettings.updateAutoCheckArgument]
            try? process.run()
            #endif
        }))

    #if os(Windows)
    let presentation = service.presentation
    window.start(listener: windowListener, expectedImagePath: candidateWindow.path) {
        [.hello(protocolVersion: WireProtocol.version), .setPresentation(presentation: presentation)]
    }
    let jinenRelease = makeJinenRelease(engine)
    // 要求のあとに裏で合議が進んでも，そこから数え直す(数え直さないと，手放さないまま残ることがある)
    engine.onFusionActivity = { jinenRelease.noteActivity() }
    jinenRelease.noteActivity()
    EnginePipeServer.start(listener: engineListener, service: service, candidateWindowPath: candidateWindow.path, settingsAppPath: settingsApp.path,
                           commandPath: HostPaths.installation.appendingPathComponent("hajime-ime.exe").path,
                           noteActivity: { jinenRelease.noteActivity() })
    #else
    let presentation = service.presentation
    window.start(listener: windowListener, expectedExecutable: candidateWindow.path) {
        [.hello(protocolVersion: WireProtocol.version), .setPresentation(presentation: presentation)]
    }
    panel.start(listener: panelListener) {
        [.hello(protocolVersion: WireProtocol.version), .setPresentation(presentation: presentation)]
    }
    // 打鍵が短く止まるたびに，使い終わったメモリーを OS に返す(Linux)．起動のときに辞書やモデルを読み込んだあとの空きも返す
    let memoryReturn = FreedMemory.isSupported ? makeMemoryReturn() : nil
    memoryReturn?.noteActivity()
    let jinenRelease = makeJinenRelease(engine)
    // 要求のあとに裏で合議が進んでも，そこから数え直す(数え直さないと，手放さないまま残ることがある)
    engine.onFusionActivity = { jinenRelease.noteActivity() }
    jinenRelease.noteActivity()
    EngineSocketServer.start(listener: engineListener, service: service, candidateWindowPath: candidateWindow.path, settingsAppPath: settingsApp.path,
                             commandPath: HostPaths.installation.appendingPathComponent("hajime-ime").path,
                             noteActivity: { memoryReturn?.noteActivity(); jinenRelease.noteActivity() })
    #endif
    #if os(Windows)
    withExtendedLifetime((watcher, linkedDictionaryWatcher, updateAutoCheck, engineListener, windowListener, termination)) { dispatchMain() }
    #else
    withExtendedLifetime((watcher, linkedDictionaryWatcher, updateAutoCheck, engineListener, windowListener, panelListener, termination)) { dispatchMain() }
    #endif
}

exit(MainActor.assumeIsolated { run() })
#else
import Foundation

FileHandle.standardError.write(Data("hajime-engine-host は Windows・Linux・macOS で動きます\n".utf8))
exit(1)
#endif
