import Foundation
import HajimeApplication
import HajimeDomain

/// リンクした辞書(LinkedDictionary)のファイルのブックマーク．サンドボックスの外のファイルは，利用者がファイルを選んだときにしか
/// 読めないので，設定の画面で選んだときに読み取り専用のブックマークを作り，パスごとにこの Mac の UserDefaults に覚える(同期しない)
@MainActor
final class LinkedDictionaryBookmarks {
    private let defaults: UserDefaults
    private static let key = "linkedDictionaryBookmarks"

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// 選んだファイルのブックマークを覚える．リンクする(LinkedDictionaries.add)前に呼ぶ
    func store(_ url: URL) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        var all = bookmarks()
        all[url.path] = data
        defaults.set(all, forKey: Self.key)
    }

    /// パスを選んだときのブックマークから，読む権限の付いた URL を作る．ブックマークが無い・使えないときは nil
    func resolve(path: String) -> URL? {
        guard let data = bookmarks()[path] else { return nil }
        var isStale = false
        return try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    /// 一覧に無いパスのブックマークを捨てる
    func prune(keeping paths: Set<String>) {
        let all = bookmarks()
        let kept = all.filter { paths.contains($0.key) }
        if kept.count != all.count { defaults.set(kept, forKey: Self.key) }
    }

    private func bookmarks() -> [String: Data] {
        defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:]
    }
}

/// リンクした辞書のファイルを，サンドボックスの中から読む．読むあいだだけ，ブックマークで得た権限を使う．
///
/// 読むのはリンクしたときのパスで，ブックマークがファイルの移動を追っても移動先は読まない
/// (ゴミ箱に入れたファイルを使い続けないため)．ほかの OS と同じく，パスにファイルが無ければ「見つからない」になる．
/// ブックマークが無いパス(サンドボックスの中のファイルなど)は，そのまま読む
@MainActor
final class BookmarkedLinkedDictionaryFile: LinkedDictionaryFileReading {
    private let files: any LinkedDictionaryFileReading
    private let bookmarks: LinkedDictionaryBookmarks

    init(files: any LinkedDictionaryFileReading, bookmarks: LinkedDictionaryBookmarks) {
        self.files = files
        self.bookmarks = bookmarks
    }

    func stamp(ofPath path: String) -> LinkedDictionaryFileStamp? {
        let url = bookmarks.resolve(path: path)
        let isAccessing = url?.startAccessingSecurityScopedResource() ?? false
        defer { if isAccessing { url?.stopAccessingSecurityScopedResource() } }
        return files.stamp(ofPath: path)
    }

    func read(path: String) throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        let url = bookmarks.resolve(path: path)
        let isAccessing = url?.startAccessingSecurityScopedResource() ?? false
        defer { if isAccessing { url?.stopAccessingSecurityScopedResource() } }
        return try files.read(path: path)
    }
}
