import Foundation
import HajimeApplication
import HajimeDomain

/// 利用者が選んだフォルダに同期のファイルを置く(TODO 43)．
/// 0.4.4 までのバージョンは hajime-sync.json だけを読み書きする．新しい設定の値を失わないよう，新しいバージョンどうしは hajime-sync-2.json で受け渡す(LegacySync)．
/// Dropbox・Google Drive・iCloud Drive のフォルダを選べば，それぞれのアプリが Mac のあいだで運ぶ．このアプリは通信しない
public struct FolderSyncBackend: SyncBackend {
    public static let fileName = "hajime-sync-2.json"
    public static let legacyFileName = "hajime-sync.json"
    private let fileURL: URL
    private let legacyFileURL: URL

    public init(folder: URL) {
        self.fileURL = folder.appendingPathComponent(Self.fileName)
        self.legacyFileURL = folder.appendingPathComponent(Self.legacyFileName)
    }

    public func read() throws -> SyncFiles {
        SyncFiles(current: try read(fileURL), legacy: try read(legacyFileURL))
    }

    public func write(_ files: SyncFiles) throws {
        if let data = files.current { try write(data, to: fileURL) }
        if let data = files.legacy { try write(data, to: legacyFileURL) }
    }

    private func read(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumSyncFileBytes)
    }

    private func write(_ data: Data, to url: URL) throws {
        guard data.count <= DefaultSettings.maximumSyncFileBytes else { throw ProtectedFile.TooLarge(maximumBytes: DefaultSettings.maximumSyncFileBytes) }
        try ProtectedFile.write(data, to: url)
    }
}

/// この Mac の同期の設定(フォルダ・範囲・記録)を sync-state.json に保存する．同期のファイルには入れない
@MainActor
public final class FileSyncStateStore: SyncStateStoring {
    private let fileURL: URL
    public private(set) var state: SyncState

    /// 読めないときは同期しない状態で始める(記録を失っても，次の同期で同期のファイルから取り込み直せる)
    public init(fileURL: URL) {
        self.fileURL = fileURL
        let data = try? ProtectedFile.read(from: fileURL, maximumBytes: DefaultSettings.maximumSyncFileBytes)
        self.state = data.flatMap { try? SyncCoding.decoder.decode(SyncState.self, from: $0) } ?? SyncState()
    }

    public func save(_ state: SyncState) throws {
        try ProtectedFile.write(SyncCoding.encoder.encode(state), to: fileURL)
        self.state = state
    }
}
