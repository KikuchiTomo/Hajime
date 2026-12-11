import Foundation
import HajimeDomain

/// リンクした辞書(LinkedDictionary)の一覧を持ち，ファイルが更新されたら読み直す．
///
/// 更新の確認(refresh)は，ファイルの更新時刻とサイズを前回と比べるだけで，変わったファイルだけを読む．
/// 呼ぶ間隔(DefaultSettings.linkedDictionaryCheckInterval)は composition root のタイマーが決める．
/// 読めなかったときは理由を状態に記録し，単語は LinkedDictionaryFailure.keepsPreviousEntries のとおりに残すか空にする
@MainActor
public final class LinkedDictionaries: LinkedDictionaryReading {
    /// 一覧を編集できなかった理由
    public enum EditFailure: Error, Equatable {
        /// ローカルの絶対パスでない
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

    private struct Attempt: Equatable {
        /// ファイルが無かったときは nil
        var stamp: LinkedDictionaryFileStamp?
    }

    private let store: any LinkedDictionaryListStoring
    private let files: any LinkedDictionaryFileReading
    private let now: () -> Date
    private var loaded: [String: Loaded] = [:]
    private var handlers: [([UserDictionaryEntry]) -> Void] = []

    public private(set) var dictionaries: [LinkedDictionary]
    public private(set) var entries: [UserDictionaryEntry] = []

    /// 保存した一覧を読み，有効な辞書のファイルを読む
    public init(store: any LinkedDictionaryListStoring, files: any LinkedDictionaryFileReading, now: @escaping () -> Date) {
        self.store = store
        self.files = files
        self.now = now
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

    /// 有効な辞書のファイルが更新されたかを確認し，更新されたファイルを読み直す
    public func refresh() {
        for dictionary in dictionaries {
            guard dictionary.isEnabled else {
                // 無効にした辞書の単語は使わない．有効に戻したら読み直す
                loaded[dictionary.id] = nil
                continue
            }
            let attempt = Attempt(stamp: files.stamp(ofPath: dictionary.path))
            let previous = loaded[dictionary.id, default: Loaded()]
            // 開けなかったファイルは，権限を直しても更新時刻が変わらないので，毎回読み直す
            guard previous.attempt != attempt || previous.status.failure == .unreadable else { continue }
            loaded[dictionary.id] = load(dictionary, attempt: attempt, previous: previous)
        }
        rebuildEntries()
    }

    /// 有効な辞書のファイルを，更新されていなくても読み直す(設定の画面の「今すぐ読み直す」)．
    /// 読めなかったときの扱いは refresh と同じで，前回の内容を残すかは失敗の理由で決まる
    public func reload() {
        for dictionary in dictionaries where dictionary.isEnabled {
            loaded[dictionary.id]?.attempt = nil
        }
        refresh()
    }

    /// ファイルをリンクする．ファイルをまだ読めなくてもリンクし，読めない理由は状態に記録する
    @discardableResult
    public func add(path: String) throws(EditFailure) -> LinkedDictionary {
        guard !dictionaries.contains(where: { $0.path == path }) else { throw .alreadyLinked }
        guard dictionaries.count < DefaultSettings.maximumLinkedDictionaries else { throw .tooMany }
        let dictionary = LinkedDictionary(id: UUID().uuidString, path: path)
        let attempt = Attempt(stamp: files.stamp(ofPath: path))
        let first = load(dictionary, attempt: attempt, previous: Loaded())
        guard first.status.failure != .invalidPath else { throw .invalidPath }
        try save(dictionaries + [dictionary])
        loaded[dictionary.id] = first
        rebuildEntries()
        return dictionary
    }

    /// リンクを外す．ファイルは削除しない
    public func remove(id: String) throws(EditFailure) {
        guard dictionaries.contains(where: { $0.id == id }) else { throw .unknownDictionary }
        try save(dictionaries.filter { $0.id != id })
        loaded[id] = nil
        rebuildEntries()
    }

    public func setEnabled(_ isEnabled: Bool, id: String) throws(EditFailure) {
        guard let index = dictionaries.firstIndex(where: { $0.id == id }) else { throw .unknownDictionary }
        guard dictionaries[index].isEnabled != isEnabled else { return }
        var list = dictionaries
        list[index].isEnabled = isEnabled
        try save(list)
        refresh()
    }

    private func save(_ list: [LinkedDictionary]) throws(EditFailure) {
        do {
            try store.save(list)
        } catch {
            throw .writeFailed
        }
        dictionaries = list
    }

    private func load(_ dictionary: LinkedDictionary, attempt: Attempt, previous: Loaded) -> Loaded {
        var result = Loaded(attempt: attempt)
        result.status.lastReadAt = now()
        do {
            let content = try read(dictionary)
            result.entries = content.entries
            result.status.skippedLineCount = content.skippedLineCount
        } catch {
            result.status.failure = error
            if error.keepsPreviousEntries {
                result.entries = previous.entries
                result.status.skippedLineCount = previous.status.skippedLineCount
            }
        }
        result.status.entryCount = result.entries.count
        return result
    }

    private func read(_ dictionary: LinkedDictionary) throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        let content = try files.read(path: dictionary.path)
        guard content.entries.count <= DefaultSettings.maximumLinkedDictionaryEntries else { throw .tooManyEntries }
        return content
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
