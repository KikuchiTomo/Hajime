import AppKit
import os
import HajimeApplication
import HajimeDomain
import HajimePersistence
import SwiftUI

/// 見本に渡す設定の写し．変えてもファイルに書かず，入力にも伝わらない
@MainActor
private final class SampleSettings: SettingsStoring, SettingsObserving {
    private(set) var current: HajimeDomain.Settings
    private var observers: [(HajimeDomain.Settings) -> Void] = []

    init(_ settings: HajimeDomain.Settings) { current = settings }

    func update(_ change: (inout HajimeDomain.Settings) -> Void) {
        change(&current)
        observers.forEach { $0(current) }
    }

    func observe(_ handler: @escaping (HajimeDomain.Settings) -> Void) { observers.append(handler) }
}

/// 設定の画面を出すウィンドウ．入力メニューの「設定を開く」から出す
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private var window: NSWindow?
    private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "settings")

    private let sync: SyncCoordinator
    private let settings: any SettingsReading

    init(settings: any SettingsStoring & SettingsObserving, usage: any UsageReading, sync: SyncCoordinator, files: (any SettingsFileHandling)? = nil,
         associations: AssociationDictionaryStore? = nil, commandBookmarks: CommandBookmarks? = nil,
         resetLearning: @escaping () -> Void, previewLanguage: ((String, String?) -> [WordLanguagePreview.Word])? = nil,
         previewMacros: ((String, String, String?) -> [String])? = nil) {
        model = SettingsModel(store: settings, usage: usage, files: files, associations: associations, resetLearning: resetLearning,
                              previewLanguage: previewLanguage, previewMacros: previewMacros)
        self.sync = sync
        self.settings = settings
        super.init()
        model.commandBookmarks = commandBookmarks
    }

    func windowWillClose(_ notification: Notification) {
        model.windowIsOpen = false
    }

    /// 「初期設定をやり直す」と「機能の紹介を表示」で，ウィザードを開く処理を渡す
    func setOpenOnboarding(_ open: @escaping (OnboardingWindowController.Start) -> Void) {
        model.openOnboarding = open
    }

    /// 「更新を確認」で更新用のアプリを起動する処理を渡す
    func setCheckForUpdates(_ check: @escaping () -> Void) {
        model.checkForUpdates = check
    }

    /// パレットの「使った文字の記録を消去」で記録を消す処理を渡す(R-26)
    func setClearPaletteHistory(_ clear: @escaping () -> Void) {
        model.clearPaletteHistory = clear
    }

    /// 学習した内容の一覧と削除を渡す．渡さなければ一覧は空になる
    func setLearned(_ learned: LearnedContents) {
        model.learned = learned
    }

    /// 2 つの AI モデルの状態を読む処理を渡す(「情報」のページ)
    func setModelStatuses(_ read: @escaping () -> LanguageModelStatuses) {
        model.modelStatuses = read
    }

    /// Jinen モデルを「自動」にしたときに，エンジンが起動のあとに決めた結果の名前(small・xsmall・使わない)を読む処理を渡す
    func setAutomaticJinenModel(_ read: @escaping () -> String?) {
        model.automaticJinenModel = read
    }

    /// リンクした辞書と，そのファイルのブックマークを渡す．渡さなければ辞書のページに「リンクしたファイル」を出さない
    func setLinkedDictionaries(_ dictionaries: LinkedDictionaries, bookmarks: LinkedDictionaryBookmarks) {
        model.linkedDictionaries = dictionaries
        model.linkedDictionaryBookmarks = bookmarks
    }

    /// 追加の語彙の操作を渡す．渡さなければ辞書のページに「追加の語彙」を出さない
    func setExtraVocabulary(_ vocabulary: any ExtraVocabularyManaging) {
        model.extraVocabulary = vocabulary
        model.extraVocabularyStatus = vocabulary.status
    }

    /// 起動したときに読めず脇に置いた設定のファイルがあれば，最初に画面を開いたときに一度だけ知らせる
    func noteSetAsideFile(_ url: URL?) {
        guard let url else { return }
        model.message = UIStrings.Settings.setAside(url.lastPathComponent)
    }

    /// 設定の画面を前に出して，キーボードの入力を受けられるようにする(ForegroundWindow)
    func show() {
        model.refreshUsage()
        model.windowIsOpen = true
        let window = window ?? makeWindow()
        self.window = window
        window.delegate = self
        ForegroundWindow.present(window)
        // 前に出たかは，切り替えが済んだあとに記録する
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [logger] in
            logger.notice("設定の画面: visible=\(window.isVisible, privacy: .public) key=\(window.isKeyWindow, privacy: .public) active=\(NSApp.isActive, privacy: .public)")
        }
    }

    /// 設定の画面の page の見本．初期設定ウィザードの舞台に出す
    /// 今の設定の写しにつなぐので，見本の中で何が起きても，利用者の設定・学習・辞書は変わらない
    func preview(of page: SettingsView.Page) -> NSView {
        let copy = SettingsModel(store: SampleSettings(settings.current), usage: nil, resetLearning: {})
        return NSHostingView(rootView: SettingsPreview(model: copy, sync: sync, page: page))
    }

    /// 設定の画面を page を選んだ状態で開く(初期設定ウィザードの「設定の…で編集」)
    func show(_ page: SettingsView.Page) {
        navigation.page = page
        show()
    }

    private func makeWindow() -> NSWindow {
        Self.makeWindow(model: model, sync: sync, navigation: navigation)
    }

    /// 開いているページ．ユーザー辞書を開くときに切り替える
    private let navigation = SettingsNavigation()

    /// ユーザー辞書の登録した単語のページを開く．word か reading があれば登録の欄に入れる(単語の登録)
    func showUserDictionary(word: String, reading: String) {
        navigation.page = .dictionary
        if !word.isEmpty || !reading.isEmpty { model.userWordDraft = RuleDraft(key: reading, value: word) }
        model.showsUserWords = true
        show()
    }

    /// 設定の画面のウィンドウを作る．計測と書き出し(デバッグビルド)でも同じウィンドウを使う
    static func makeWindow(model: SettingsModel, sync: SyncCoordinator, navigation: SettingsNavigation) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsView.size),
            // 左の一覧をタイトルバーの下まで伸ばす(システム設定と同じ見た目)
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = UIStrings.Settings.windowTitle
        // タイトルバーを透明にすると，スクロールした中身が見出しの下に透けて重なる．
        // ウィンドウにツールバーを持たせ，SwiftUI の見出しと検索欄をそこに出して，OS にタイトルバーの背景を塗らせる
        window.toolbar = NSToolbar(identifier: "settings")
        window.toolbarStyle = .unified
        let hosting = NSHostingView(rootView: SettingsView(model: model, sync: sync, navigation: navigation))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        window.contentView = hosting
        // いつも最前面に出す(実機の記録で visible=true key=false active=false だった．ForegroundWindow)
        ForegroundWindow.configure(window)
        window.center()
        return window
    }
}

/// 設定の画面と保存先のあいだを取り持つ．画面で変えた値はすぐに保存する
@MainActor
final class SettingsModel: ObservableObject {
    /// 画面に出す設定．読んだ項目が変わったときだけ，読んだ画面を描き直す(ObservedSettings)
    let settings: ObservedSettings
    @Published var message: String?
    @Published private(set) var usageCounts: UsageCounts
    /// 単語の登録で，ユーザー辞書の登録の欄に入れる読みと語．入れたら消す
    @Published var userWordDraft: RuleDraft?
    /// ユーザー辞書のページで登録した単語を出すよう求められたら true にする(取り込んだ辞書を出していても切り替える)．切り替えたら false に戻す
    @Published var showsUserWords = false
    private let store: any SettingsStoring & SettingsObserving
    private let usage: (any UsageReading)?
    private let resetLearningAction: () -> Void
    /// 「初期設定をやり直す」で初期設定のウィンドウを開く．無ければ情報のページにボタンを出さない
    var openOnboarding: ((OnboardingWindowController.Start) -> Void)?
    /// 「更新を確認」で更新用のアプリを起動する(R-19)．無ければ情報のページにボタンを出さない
    var checkForUpdates: (() -> Void)?
    /// パレットで使った文字の記録を消す(R-26)．無ければボタンを出さない
    var clearPaletteHistory: (() -> Void)?
    /// 学習した内容の一覧と削除
    var learned: LearnedContents?
    /// 「学習した内容」のページに出している一覧(ページを開いているあいだだけ持つ)
    @Published private(set) var learnedEntries: [LearnedEntry] = []
    /// 「学習した内容」のページを選んでいるか
    var showsLearned = false { didSet { if showsLearned != oldValue { refreshLearned() } } }
    /// 設定の画面のウィンドウが開いているか
    var windowIsOpen = false { didSet { refreshLearned() } }
    /// Jinen モデルを「自動」にしたときに決めた大きさ．設定の画面の選択肢に添える
    var automaticJinenModel: (() -> String?)?
    /// 2 つの AI モデルの状態(「情報」のページ)
    var modelStatuses: (() -> LanguageModelStatuses)?
    let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "settings")
    /// 辞書の取り込み・バックアップ・CSV・決まりの一覧の読み書き(Windows のエンジンと同じもの)．無ければ辞書を取り込めない
    let files: (any SettingsFileHandling)?
    /// 辞書を取り込んでいるあいだ true(取り込みは数秒かかることがある)
    @Published var isImportingDictionary = false
    /// 取り込む前に中身を見せているファイル．「取り込む」を押すまで何も登録しない(SettingsView のシート)
    @Published var pendingImport: PendingImport?
    /// 連想の辞書の索引(R-18)．無ければ連想の辞書を取り込めない
    let associations: AssociationDictionaryStore?
    /// 「ファイルを開く」コマンドのファイルのブックマーク(R-22)．無ければファイルのコマンドを足せない
    var commandBookmarks: CommandBookmarks?
    /// リンクした辞書．無ければ辞書のページに「リンクしたファイル」を出さない
    var linkedDictionaries: LinkedDictionaries?
    /// リンクした辞書のファイルのブックマーク．サンドボックスの外のファイルを次の起動からも読むのに使う
    var linkedDictionaryBookmarks: LinkedDictionaryBookmarks?
    /// リンクした辞書の一覧と状態の写し(showLinkedDictionaries で写す)
    @Published var linkedDictionaryRows: [LinkedDictionaryRow] = []
    /// リンクした辞書のファイルを読む操作(リンクする・有効にする・読み直す)が終わるのを待っているあいだ true
    @Published var isReadingLinkedDictionaries = false
    /// 追加の語彙(大きい辞書)と，画面に出す状態の写し．無ければ「追加の語彙」を出さない
    var extraVocabulary: (any ExtraVocabularyManaging)?
    @Published var extraVocabularyStatus: ExtraVocabularyStatus?
    /// 追加の語彙のファイルを確認して展開しているあいだ true
    @Published var isInstallingExtraVocabulary = false
    /// 英字入力(自動)で打った文を語ごとに見分けた結果(「試す」)．無ければ「試す」を出さない
    let previewLanguage: ((String, String?) -> [WordLanguagePreview.Word])?
    /// 見本の語(語・読み・書いている途中の形)に変換マクロを当てた結果(「変換マクロを試す」．ConversionMacroPreview)．無ければ出さない
    let previewMacros: ((String, String, String?) -> [String])?

    init(store: any SettingsStoring & SettingsObserving, usage: (any UsageReading)?, files: (any SettingsFileHandling)? = nil,
         associations: AssociationDictionaryStore? = nil,
         resetLearning: @escaping () -> Void, previewLanguage: ((String, String?) -> [WordLanguagePreview.Word])? = nil,
         previewMacros: ((String, String, String?) -> [String])? = nil) {
        self.previewLanguage = previewLanguage
        self.previewMacros = previewMacros
        self.store = store
        self.usage = usage
        self.files = files
        self.associations = associations
        self.settings = ObservedSettings(store.current)
        self.usageCounts = usage?.counts ?? UsageCounts()
        self.resetLearningAction = resetLearning
        // 入力メニューから変えたときも画面に映す
        store.observe { [weak self] in self?.settings.replace(with: $0) }
    }

    func binding<Value: Equatable>(_ keyPath: WritableKeyPath<HajimeDomain.Settings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath] }, set: { value in self.update { $0[keyPath: keyPath] = value } })
    }

    /// 設定を変えて保存する．保存できなければ知らせて false を返す
    @discardableResult
    func update(_ change: (inout HajimeDomain.Settings) -> Void) -> Bool {
        do {
            try store.update(change)
            return true
        } catch {
            logger.error("設定を保存できませんでした: \(String(describing: error), privacy: .public)")
            message = UIStrings.Settings.saveFailed
            return false
        }
    }

    /// 画面を開いたときに，使い方の記録を読み直す
    func refreshUsage() {
        usageCounts = usage?.counts ?? UsageCounts()
    }

    func resetUsage() {
        usage?.reset()
        refreshUsage()
    }

    func resetLearning() {
        resetLearningAction()
        // 学習のページに出している一覧も空にする
        refreshLearned()
        message = UIStrings.Settings.learningReset
    }

    /// 見せているあいだだけ一覧を持つ．ほかのページに移るかウィンドウを閉じたら捨てる
    func refreshLearned() {
        learnedEntries = showsLearned && windowIsOpen ? learned?.entries() ?? [] : []
    }

    func removeLearned(_ entries: [LearnedEntry]) {
        learned?.remove(entries)
        refreshLearned()
    }

    func restoreDefaults() {
        // ユーザー辞書は既定に戻さない．登録した語を消すのは辞書の画面で行う
        update { current in
            let dictionary = current.userDictionary
            let imported = current.importedDictionaries
            let associations = current.associationDictionaries
            current = HajimeDomain.Settings()
            current.userDictionary = dictionary
            current.importedDictionaries = imported
            current.associationDictionaries = associations
        }
    }

    // MARK: 決まりの一覧

    /// 一覧を変える．change が false を返したら(形が誤っているか上限を超える)failure を知らせる．保存して変えられたら true
    func editRules(failure: String, _ change: (inout HajimeDomain.Settings) -> Bool) -> Bool {
        var changed = false
        guard update({ changed = change(&$0) }) else { return false }
        if !changed { message = failure }
        return changed
    }

    /// 決まりの一覧をファイル(「左<タブ>右」の行)から読み込む．一覧の決まりで設定に足し，足した数を知らせる．
    /// ローマ字テーブルは置き換えるので，読み込んだ行と飛ばした行の数を知らせ，読み込めなかった理由も分けて知らせる
    func importRuleList(_ list: RuleList) {
        let panel = NSOpenPanel()
        // 配列の表のファイルは拡張子がさまざま(.txt・.tsv・.yab など)なので，ローマ字テーブルでは種類を絞らない
        if list != .romajiTable { panel.allowedContentTypes = [.plainText, .tabSeparatedText] }
        panel.allowsMultipleSelection = false
        FilePanel.chooseOne(panel) { [self] url in
            let isTable = list == .romajiTable
            let reasons: [SettingsFileFailure: String] = isTable
                ? [.empty: UIStrings.Settings.romajiTableImportEmpty, .tooLarge: UIStrings.Settings.ruleListTooLarge] : [:]
            runFileTask(failure: UIStrings.Settings.importFailed, importsIntoSettings: true, reasons: reasons) { files throws(SettingsFileFailure) in
                let counts = try await files.importRuleList(list, from: url.path)
                return isTable ? UIStrings.Settings.romajiTableImported(counts.added, skipped: counts.skipped, note: counts.note) : UIStrings.More.importedRules(counts.added)
            }
        }
    }

    func exportRuleList(_ list: RuleList) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = list.exportFileName
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.Settings.exportFailed) { files throws(SettingsFileFailure) in
                try await files.exportRuleList(list, to: url.path)
                return nil
            }
        }
    }

    /// ファイルの読み書きを頼み，終わったら結果を知らせる．
    /// 読み込み(importsIntoSettings)で，読めたのに設定を保存できなかったときは，保存の失敗として知らせる．
    /// reasons にある理由は，failure の代わりにその文で知らせる
    func runFileTask(failure: String, importsIntoSettings: Bool = false, reasons: [SettingsFileFailure: String] = [:],
                     _ work: @escaping @MainActor (any SettingsFileHandling) async throws(SettingsFileFailure) -> String?) {
        guard let files else { return }
        Task {
            do throws(SettingsFileFailure) {
                if let done = try await work(files) { message = done }
            } catch {
                logger.error("ファイルを読み書きできませんでした: \(String(describing: error), privacy: .public)")
                message = importsIntoSettings && error == .writeFailed ? UIStrings.Settings.saveFailed : reasons[error] ?? failure
            }
        }
    }

    // MARK: ユーザー辞書

    /// 語を登録する．replacing を渡すとその語を書き換える(同じ位置に置く)．保存できなければ false を返し，打った語を入力欄に残す．
    /// 同じ読みと語がもうあれば，その語の品詞とコメントを書き換える
    func saveEntry(replacing old: UserDictionaryEntry?, reading: String, word: String, wordClass: WordClass, comment: String) -> Bool {
        var entries = settings.userDictionary
        let index = old.flatMap { old in entries.firstIndex { $0.isSameWord(as: old) } }
        if let index { entries.remove(at: index) }
        let count = entries.count
        switch UserDictionaryEditing.add(reading: reading, word: word, wordClass: wordClass, comment: comment, to: &entries) {
        case .added:
            // 足した語(末尾)を元の位置に戻す．ほかの語の品詞やコメントを書き換えただけなら動かさない
            if let index, entries.count > count { entries.insert(entries.removeLast(), at: index) }
            return update { $0.userDictionary = entries }
        case .alreadyRegistered:
            return true
        case .invalid:
            message = UIStrings.Settings.invalidEntry
        case .full:
            message = UIStrings.Settings.dictionaryFull
        }
        return false
    }

    /// 読みと語が同じ語を消す(品詞は問わない)
    func removeEntries(_ entries: [UserDictionaryEntry]) {
        update { UserDictionaryEditing.remove(entries, from: &$0.userDictionary) }
    }

    /// 「読み<タブ>語<タブ>品詞」の行が並んだテキストのファイルを選び，取り込む前に中身を見せる
    func importDictionary() {
        chooseImport(.userDictionary)
    }

    /// 中身を見せたファイルを登録した単語に取り込む
    func importUserDictionary(path: String) {
        runFileTask(failure: UIStrings.Settings.importFailed, importsIntoSettings: true) { files throws(SettingsFileFailure) in
            UIStrings.Settings.imported(try await files.importUserDictionary(from: path).added)
        }
    }

    func exportDictionary() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UIStrings.Settings.exportFileName
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.Settings.exportFailed) { files throws(SettingsFileFailure) in
                try await files.exportUserDictionary(to: url.path)
                return nil
            }
        }
    }

    // MARK: 除外設定

    /// アプリを /Applications から選んで足す．バンドル ID を手で打たなくてよいように
    func addApplications(profile: AppProfile) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        FilePanel.chooseMany(panel) { [self] urls in
            let identifiers = urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter(ProfileRuleCSV.isValidIdentifier)
            guard !identifiers.isEmpty else {
                message = UIStrings.More.noBundleID
                return
            }
            // 同じアプリの同じ種類の扱い(入力の扱いとモードの扱い)は置き換える．種類が違えば両方を残す
            let added = identifiers.map { ProfileRule(applicationPrefix: $0, profile: profile) }
            update { current in
                ProfileRuleCSV.merge(added, into: &current)
            }
        }
    }

    func importProfileRules() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.More.csvFailed, importsIntoSettings: true) { files throws(SettingsFileFailure) in
                UIStrings.More.importedRules(try await files.importProfileRules(from: url.path).added)
            }
        }
    }

    func exportProfileRules() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UIStrings.More.exportCSVFileName
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.Settings.exportFailed) { files throws(SettingsFileFailure) in
                try await files.exportProfileRules(to: url.path)
                return nil
            }
        }
    }

    // MARK: バックアップ

    func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = UIStrings.More.exportSettingsFileName
        panel.allowedContentTypes = [.json]
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.More.settingsExportFailed) { files throws(SettingsFileFailure) in
                try await files.exportSettings(to: url.path)
                return UIStrings.More.settingsExported
            }
        }
    }

    /// 読み込んだ設定ですべてを置き換える．読めない項目と範囲の外の値は既定値になる(SettingsTransfer)
    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        FilePanel.chooseOne(panel) { [self] url in
            runFileTask(failure: UIStrings.More.settingsImportFailed, importsIntoSettings: true) { files throws(SettingsFileFailure) in
                try await files.importSettings(from: url.path)
                return UIStrings.More.settingsImported
            }
        }
    }

    // MARK: カスタムテーマ

    /// 新しいカスタムテーマの下書き．今使っているテーマ(既成のテーマかカスタムテーマ)の色を写す．保存はしない
    func draftCustomTheme() -> CustomTheme {
        var theme = settings.activeCustomTheme ?? Self.customTheme(from: settings.theme)
        theme.id = UUID().uuidString
        theme.name = UIStrings.More.newThemeName
        return theme
    }

    /// 今使っているテーマを複製して，新しいカスタムテーマにし，それを使う
    func duplicateCurrentTheme() {
        let source = settings.activeCustomTheme ?? Self.customTheme(from: settings.theme)
        duplicate(source)
    }

    /// カスタムテーマを複製して使う
    func duplicateCustomTheme(id: String) {
        guard let source = settings.customThemes.first(where: { $0.id == id }) else { return }
        duplicate(source)
    }

    private func duplicate(_ source: CustomTheme) {
        var theme = source
        theme.id = UUID().uuidString
        theme.name = String(UIStrings.More.copyName(source.name).prefix(DefaultSettings.maximumThemeNameLength))
        _ = saveCustomTheme(theme)
    }

    /// カスタムテーマを保存して使う．同じ id のテーマがあれば置き換え，無ければ足す．保存できたら true
    func saveCustomTheme(_ theme: CustomTheme) -> Bool {
        var checked = settings.all
        do throws(HajimeDomain.Settings.CustomThemeRejection) {
            try checked.saveCustomTheme(theme)
        } catch {
            message = error == .invalid ? UIStrings.More.invalidTheme : UIStrings.More.themesFull
            return false
        }
        return update { current in _ = try? current.saveCustomTheme(theme) }
    }

    func deleteCustomTheme(id: String) {
        update { current in
            current.customThemes.removeAll { $0.id == id }
            if current.customThemeID == id { current.customThemeID = nil }
        }
    }

    /// 既成のテーマを選ぶ(カスタムテーマは使わない)
    func selectTheme(_ theme: ThemePreference) {
        update { current in
            current.theme = theme
            current.customThemeID = nil
        }
    }

    func selectCustomTheme(id: String) {
        update { $0.customThemeID = id }
    }

    /// 既成のテーマの色を写したカスタムテーマ．標準(glass)の色は OS の色なので，今の外観での色にする
    private static func customTheme(from preference: ThemePreference) -> CustomTheme {
        var resolved = ResolvedTheme.resolve(preference)
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = ResolvedTheme.resolve(preference)
        }
        func hex(_ color: NSColor) -> HexColor {
            var value = HexColor(red: 0, green: 0, blue: 0)
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                value = HexColor(color) ?? value
            }
            return value
        }
        return CustomTheme(
            id: UUID().uuidString, name: UIStrings.Choice.label(for: preference), base: preference,
            surface: hex(resolved.surface), text: hex(resolved.text), textDetail: hex(resolved.textDetail),
            textMuted: hex(resolved.textMuted),
            selection: hex(resolved.selection), selectionText: hex(resolved.selectionText),
            correction: hex(resolved.correction), line: hex(resolved.line),
            cornerRadius: resolved.isRounded ? Double(resolved.cornerRadius) : 0
        )
    }

    // MARK: 情報

    /// 情報のページに出す名前(入力メニューに出す名前と同じ．開発版は「Hajime IME Dev」)
    var appName: String {
        (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] ?? Bundle.main.infoDictionary?["CFBundleDisplayName"]) as? String
            ?? UIStrings.Settings.appName
    }

    /// 情報のページに出す Hajime IME のアイコン(Resources/Hajime.icns．tools/icons/make_app_icon.sh)
    var appIcon: NSImage {
        NSImage(named: "Hajime") ?? NSApp.applicationIconImage
    }

    var versionString: String {
        // リリース候補は印まで出す(0.5.0-rc1)．CFBundleShortVersionString は数字だけ
        let info = Bundle.main.infoDictionary
        let version = ReleaseVersion(bundleInfo: info)?.description ?? info?["CFBundleShortVersionString"] as? String
        return version.map(UIStrings.More.versionValue) ?? "-"
    }

    /// アプリに入れた利用表記(THIRD_PARTY_NOTICES.md)を項目に分けたもの．無ければ nil．
    /// 画面を描き直すたびにファイルを読み直さないよう，初めて使うときに一度だけ読む
    private(set) lazy var acknowledgements: [Acknowledgement]? = {
        guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Acknowledgement.parse(text)
    }()
}
