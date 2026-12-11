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

    /// 古くなったブックマークを，作り直したものに入れ替える．読んでいるあいだにリンクを外したパスには覚え直さない
    func renew(_ data: Data, forPath path: String) {
        var all = bookmarks()
        guard all[path] != nil else { return }
        all[path] = data
        defaults.set(all, forKey: Self.key)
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
        let access = await Self.withAccess(bookmarks.data(forPath: path), path: path) { [files] in
            await files.stamp(ofPath: path)
        }
        if let renewed = access.renewed { bookmarks.renew(renewed, forPath: path) }
        return access.value
    }

    func read(path: String) async throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        let access = await Self.withAccess(bookmarks.data(forPath: path), path: path) { [files] () async -> Result<LinkedDictionaryContent, LinkedDictionaryFailure> in
            do throws(LinkedDictionaryFailure) {
                return .success(try await files.read(path: path))
            } catch {
                return .failure(error)
            }
        }
        if let renewed = access.renewed { bookmarks.renew(renewed, forPath: path) }
        return try access.value.get()
    }

    /// ブックマークから読む権限を得て body を動かす．メインスレッドの外で動く．
    /// ブックマークが古くなっていたら作り直したものを renewed で返す(覚え直すのは呼んだ側．SyncCoordinator.syncNow と同じ)
    @concurrent
    private static func withAccess<Value: Sendable>(_ bookmark: Data?, path: String,
                                                    _ body: @Sendable () async -> Value) async -> (value: Value, renewed: Data?) {
        guard let bookmark else { return (await body(), nil) }
        var isStale = false
        // 外れているボリュームをマウントしようとして待ったり，接続や認証のウィンドウを出したりしない．
        // マウントされていなければ解決できず，パスにファイルが無いのと同じく「見つからない」になる(つなぎ直せば次の確認で読む)
        let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil,
                           bookmarkDataIsStale: &isStale)
        let isAccessing = url?.startAccessingSecurityScopedResource() ?? false
        defer { if isAccessing { url?.stopAccessingSecurityScopedResource() } }
        var renewed: Data?
        // ファイルを作り直したなどでブックマークが古くなったら作り直す．移動先を追ったブックマークは，リンクしたパスのものとして覚え直さない
        if isStale, isAccessing, let url, url.path == path {
            renewed = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return (await body(), renewed)
    }
}
