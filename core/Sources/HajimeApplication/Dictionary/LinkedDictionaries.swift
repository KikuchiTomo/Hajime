import Foundation
import HajimeDomain

/// リンクした辞書(LinkedDictionary)の一覧を持ち，ファイルが更新されたら読み直す．
///
/// 更新の確認(refresh)は，ファイルの更新時刻とサイズを前回と比べるだけで，変わったファイルだけを読む．
/// 呼ぶ間隔(DefaultSettings.linkedDictionaryCheckInterval)は composition root のタイマーが決める．
/// 読めなかったときは理由を状態に記録し，単語は LinkedDictionaryFailure.keepsPreviousEntries のとおりに残すか空にする．
///
/// ファイルの確認と読み込みは，つながらないネットワークドライブなどで返らないことがある．入力の処理(メインスレッド)を止めないよう
/// メインスレッドの外で行い，時間の上限(DefaultSettings.linkedDictionaryFileTimeout)を過ぎたら待つのをやめて，読めない扱いにする．
/// 結果はメインスレッドで反映する．待っているあいだに一覧が変わることがあるので，反映の前に，辞書がまだ一覧にあって有効かを確認する
@MainActor
public final class LinkedDictionaries: LinkedDictionaryReading {
    /// 一覧を編集できなかった理由
    public enum EditFailure: Error, Equatable {
        /// ローカルの絶対パスでない，または長すぎる
        case invalidPath
        /// 同じパスをすでにリンクしている
        case alreadyLinked
        /// リンクの数が上限に達している
        case tooMany
        case unknownDictionary
        case writeFailed
    }

    /// 辞書 1 つの読み込みの状態
    private struct Loaded {
        var entries: [UserDictionaryEntry] = []
        var status = LinkedDictionaryStatus()
        /// 最後に読もうとしたときのファイルの値．まだ読んでいなければ nil
        var attempt: Attempt?
    }

    private struct Attempt: Equatable, Sendable {
        /// ファイルが無かったときは nil
        var stamp: LinkedDictionaryFileStamp?
    }

    /// メインスレッドの外でファイルを確認した結果
    private enum Checked: Sendable {
        /// 前に読もうとしたときから更新されていないので，読まなかった
        case unchanged
        /// 読もうとした．attempt はそのときのファイルの値
        case read(Attempt, Result<LinkedDictionaryContent, LinkedDictionaryFailure>)
    }

    private let store: any LinkedDictionaryListStoring
    private let files: any LinkedDictionaryFileReading
    private let now: () -> Date
    private let fileTimeout: Double
    private var loaded: [String: Loaded] = [:]
    private var handlers: [([UserDictionaryEntry]) -> Void] = []
    /// 有効な辞書を順に確認している仕事．終わるまで次の確認を始めない
    private var checkTask: Task<Void, Never>?
    /// まだ返っていないファイルの確認(パスごと)．待つのをやめても，止められない読み込みは返るまで動き続ける(Deadline)ので，
    /// 返るまで同じパスの確認を始めない
    private var pendingFiles: [String: Task<Checked, Never>] = [:]

    public private(set) var dictionaries: [LinkedDictionary]
    public private(set) var entries: [UserDictionaryEntry] = []

    /// 保存した一覧を読む．ファイルはここでは読まずに単語を空で始め，最初の確認を始めるだけにする(起動を待たせないため)．
    /// 読めた単語は observe の処理に届く．fileTimeout はファイルの確認と読み込みを待つ上限(秒)
    public init(store: any LinkedDictionaryListStoring, files: any LinkedDictionaryFileReading, now: @escaping () -> Date,
                fileTimeout: Double = DefaultSettings.linkedDictionaryFileTimeout) {
        self.store = store
        self.files = files
        self.now = now
        self.fileTimeout = fileTimeout
        dictionaries = LinkedDictionary.sanitized(store.load())
        refresh()
    }

    /// 辞書を最後に読んだ時刻と結果．一覧に無い id は nil
    public func status(of id: String) -> LinkedDictionaryStatus? {
        dictionaries.contains { $0.id == id } ? loaded[id, default: Loaded()].status : nil
    }

    /// 単語が変わったときに呼ぶ処理を登録する．変換エンジンに渡す単語を入れ替えるのに使う
    public func observe(_ handler: @escaping ([UserDictionaryEntry]) -> Void) {
        handlers.append(handler)
    }

    /// 有効な辞書のファイルが更新されたかを確認し，更新されたファイルを読み直す．終わるのを待たずに返り，結果はあとで反映する．
    /// 前の確認が終わっていなければ何もしない(次の間隔でまた確認する)
    public func refresh() {
        reloadListIfAwaited()
        guard checkTask == nil, dictionaries.contains(where: \.isEnabled) else { return }
        startCheck(rereads: false)
    }

    /// 有効な辞書のファイルを，更新されていなくても読み直す(設定の画面の「今すぐ読み直す」)．読み終えるか，時間の上限まで待つ．
    /// 読めなかったときの扱いは refresh と同じで，前回の内容を残すかは失敗の理由で決まる
    public func reload() async {
        // 動いている確認と重ねて読まないよう，終わるのを待ってから始める
        while let running = checkTask { await running.value }
        reloadListIfAwaited()
        await startCheck(rereads: true).value
    }

    /// ファイルをリンクする．ファイルをまだ読めなくてもリンクし，読めない理由は状態に記録する
    @discardableResult
    public func add(path: String) async throws(EditFailure) -> LinkedDictionary {
        try checkLinkable(path)
        let dictionary = LinkedDictionary(id: UUID().uuidString, path: path)
        let checked = await check(dictionary, rereads: true)
        if case .read(_, .failure(.invalidPath)) = checked { throw .invalidPath }
        // 読んでいるあいだに一覧が変わったかもしれないので，確認し直してから保存する
        try checkLinkable(path)
        try save(dictionaries + [dictionary])
        apply(checked, to: dictionary)
        return dictionary
    }

    /// リンクを外す．ファイルは削除しない
    public func remove(id: String) throws(EditFailure) {
        guard dictionaries.contains(where: { $0.id == id }) else { throw .unknownDictionary }
        try save(dictionaries.filter { $0.id != id })
        loaded[id] = nil
        rebuildEntries()
    }

    /// 有効と無効を切り替える．有効にしたときはファイルを読み，読み終えるか，時間の上限まで待つ
    public func setEnabled(_ isEnabled: Bool, id: String) async throws(EditFailure) {
        guard let index = dictionaries.firstIndex(where: { $0.id == id }) else { throw .unknownDictionary }
        guard dictionaries[index].isEnabled != isEnabled else { return }
        var list = dictionaries
        list[index].isEnabled = isEnabled
        try save(list)
        if isEnabled {
            await update(list[index], rereads: true)
        } else {
            // 無効にした辞書の単語は使わない．有効に戻したら読み直す
            loaded[id] = nil
            rebuildEntries()
        }
    }

    /// 動いている確認が終わるまで待つ(テスト用)
    func waitForCheck() async {
        await checkTask?.value
    }

    /// 時間の上限を過ぎても返っていなかったファイルの確認が返り，同じファイルをまた確認できるようになるまで待つ(テスト用)
    func waitForPendingFiles() async {
        while let work = pendingFiles.values.first {
            _ = await work.value
            await Task.yield()
        }
    }

    /// 起動したときに今だけ開けなかった一覧を読み直す．開けるまでは一覧を空として扱い，書き換えない
    private func reloadListIfAwaited() {
        guard store.awaitsFile else { return }
        let list = LinkedDictionary.sanitized(store.load())
        if !store.awaitsFile { dictionaries = list }
    }

    private func checkLinkable(_ path: String) throws(EditFailure) {
        reloadListIfAwaited()
        guard LinkedDictionary.isLinkable(path: path) else { throw .invalidPath }
        guard !dictionaries.contains(where: { $0.path == path }) else { throw .alreadyLinked }
        guard dictionaries.count < DefaultSettings.maximumLinkedDictionaries else { throw .tooMany }
    }

    private func save(_ list: [LinkedDictionary]) throws(EditFailure) {
        do {
            try store.save(list)
        } catch {
            throw .writeFailed
        }
        dictionaries = list
    }

    /// 有効な辞書を一覧の順に確認する仕事を始める
    @discardableResult
    private func startCheck(rereads: Bool) -> Task<Void, Never> {
        let task = Task { [weak self] in
            await self?.checkAll(rereads: rereads)
            self?.checkTask = nil
        }
        checkTask = task
        return task
    }

    private func checkAll(rereads: Bool) async {
        for dictionary in dictionaries where dictionary.isEnabled {
            await update(dictionary, rereads: rereads)
        }
    }

    /// 辞書 1 つのファイルを確認し，更新されていれば(rereads なら更新されていなくても)読み直して反映する
    private func update(_ dictionary: LinkedDictionary, rereads: Bool) async {
        guard isActive(dictionary) else { return }
        let checked = await check(dictionary, rereads: rereads)
        // 確認しているあいだにリンクを外した・無効にした辞書には反映しない
        guard isActive(dictionary) else { return }
        apply(checked, to: dictionary)
    }

    /// 辞書がまだ一覧にあって有効で，パスも同じか
    private func isActive(_ dictionary: LinkedDictionary) -> Bool {
        dictionaries.contains { $0.id == dictionary.id && $0.path == dictionary.path && $0.isEnabled }
    }

    /// ファイルをメインスレッドの外で確認する．時間の上限まで待っても返らないときと，同じパスの前の確認がまだ返っていないときは nil
    private func check(_ dictionary: LinkedDictionary, rereads: Bool) async -> Checked? {
        let path = dictionary.path
        // 返らない確認を積み上げない．数の上限は，リンクできる辞書の数と同じ
        guard pendingFiles.count < DefaultSettings.maximumLinkedDictionaries, pendingFiles[path] == nil else { return nil }
        let previous = loaded[dictionary.id]
        // 更新されていなくても読むのは，読み直しを頼まれたときと，前に開けなかったとき(権限を直しても更新時刻は変わらない)
        let known = rereads || previous?.status.failure == .unreadable ? nil : previous?.attempt
        let work = Self.startCheck(files, path: path, known: known)
        pendingFiles[path] = work
        guard let checked = await Deadline.run(seconds: fileTimeout, { await work.value }) else {
            // 待つのをやめても読み込みは返るまで動き続ける．返ったら，同じパスをまた確認できるようにする
            Task { [weak self] in
                _ = await work.value
                self?.pendingFiles[path] = nil
            }
            return nil
        }
        pendingFiles[path] = nil
        return checked
    }

    /// ファイルを確認する仕事をメインスレッドの外で始める．仕事はメインスレッドを使わずに終わるので，
    /// メインスレッドが忙しくても，待つ時間の上限にはファイルの確認と読み込みにかかった時間だけが響く
    private nonisolated static func startCheck(_ files: any LinkedDictionaryFileReading, path: String, known: Attempt?) -> Task<Checked, Never> {
        Task { await check(files, path: path, known: known) }
    }

    /// ファイルの値を known と比べ，違っていれば読む
    @concurrent
    private static func check(_ files: any LinkedDictionaryFileReading, path: String, known: Attempt?) async -> Checked {
        let attempt = Attempt(stamp: await files.stamp(ofPath: path))
        guard attempt != known else { return .unchanged }
        do throws(LinkedDictionaryFailure) {
            let content = try await files.read(path: path)
            guard content.entries.count <= DefaultSettings.maximumLinkedDictionaryEntries else { throw .tooManyEntries }
            return .read(attempt, .success(content))
        } catch {
            return .read(attempt, .failure(error))
        }
    }

    /// 確認の結果を辞書の状態に反映する．呼ぶ前に，辞書が一覧にあることを確認しておく
    private func apply(_ checked: Checked?, to dictionary: LinkedDictionary) {
        let previous = loaded[dictionary.id, default: Loaded()]
        var result: Loaded
        switch checked {
        case .unchanged:
            return
        case .read(let attempt, .success(let content)):
            result = Loaded(entries: content.entries, attempt: attempt)
            result.status.skippedLineCount = content.skippedLineCount
        case .read(let attempt, .failure(let failure)):
            result = Loaded(attempt: attempt)
            result.status.failure = failure
            if failure.keepsPreviousEntries {
                result.entries = previous.entries
                result.status.skippedLineCount = previous.status.skippedLineCount
            }
        case nil:
            // 返らないファイルは読めない扱いにして，前回の内容を残す．開けなかったファイルと同じく，次の確認でまた読む
            result = Loaded(entries: previous.entries, attempt: previous.attempt)
            result.status.failure = .unreadable
            result.status.skippedLineCount = previous.status.skippedLineCount
        }
        result.status.lastReadAt = now()
        result.status.entryCount = result.entries.count
        loaded[dictionary.id] = result
        rebuildEntries()
    }

    /// 一覧の順に単語を並べ直し，変わっていれば知らせる．同じ読みと単語は，一覧で上にある辞書のものを使う
    private func rebuildEntries() {
        let all = dictionaries.filter(\.isEnabled).flatMap { loaded[$0.id]?.entries ?? [] }
        let merged = LinkedDictionaryMerging.merged(user: [], linked: all)
        guard merged != entries else { return }
        entries = merged
        for handler in handlers { handler(merged) }
    }
}
