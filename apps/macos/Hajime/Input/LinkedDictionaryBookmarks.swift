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

    /// パスを選んだときに覚えたブックマーク．無ければ nil
    func data(forPath path: String) -> Data? {
        bookmarks()[path]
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
/// ブックマークが無いパス(サンドボックスの中のファイルなど)は，そのまま読む．
///
/// メインスレッドではブックマークのデータを取り出すだけにする．ブックマークの解決とファイルの確認・読み込みは，
/// 外れたボリュームなどで返るまで時間がかかることがあるので，メインスレッドの外で行う(入力の処理を止めないため)
@MainActor
final class BookmarkedLinkedDictionaryFile: LinkedDictionaryFileReading {
    private let files: any LinkedDictionaryFileReading
    private let bookmarks: LinkedDictionaryBookmarks

    init(files: any LinkedDictionaryFileReading, bookmarks: LinkedDictionaryBookmarks) {
        self.files = files
        self.bookmarks = bookmarks
    }

    func stamp(ofPath path: String) async -> LinkedDictionaryFileStamp? {
        await Self.withAccess(bookmarks.data(forPath: path)) { [files] in
            await files.stamp(ofPath: path)
        }
    }

    func read(path: String) async throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        let read = await Self.withAccess(bookmarks.data(forPath: path)) { [files] () async -> Result<LinkedDictionaryContent, LinkedDictionaryFailure> in
            do throws(LinkedDictionaryFailure) {
                return .success(try await files.read(path: path))
            } catch {
                return .failure(error)
            }
        }
        return try read.get()
    }

    /// ブックマークから読む権限を得て body を動かす．メインスレッドの外で動く
    @concurrent
    private static func withAccess<Value: Sendable>(_ bookmark: Data?, _ body: @Sendable () async -> Value) async -> Value {
        guard let bookmark else { return await body() }
        var isStale = false
        let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
        let isAccessing = url?.startAccessingSecurityScopedResource() ?? false
        defer { if isAccessing { url?.stopAccessingSecurityScopedResource() } }
        return await body()
    }
}
