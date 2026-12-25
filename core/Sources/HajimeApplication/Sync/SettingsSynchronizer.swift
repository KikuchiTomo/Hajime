import Foundation
import HajimeDomain

/// 設定とユーザー辞書を同期のファイルと突き合わせる(R-15)．
///
/// この Mac で設定を変えたら記録をつけ(SyncMerge.noteChange)，`sync` で同期のファイルと突き合わせて両方を同じ中身にする．
/// 同期のファイルから取り込んだ変更は，この Mac で変えたことにしない(取り込んだ値で時刻を上書きしないため)
@MainActor
public final class SettingsSynchronizer {
    public enum SyncError: Error, Equatable {
        /// 同期のファイルが壊れている．上書きせずに止める(ほかの Mac の設定を消さないため)
        case unreadableDocument
    }

    private let settings: any SettingsStoring & SettingsObserving
    private let stateStore: any SyncStateStoring
    private let clock: () -> Date
    /// 同期のファイルは時刻を秒の単位で書くので，記録も秒にそろえる(書き戻すたびに違うと見なさないように)
    private var now: Date { Date(timeIntervalSince1970: clock().timeIntervalSince1970.rounded(.down)) }
    private var applyingRemote = false
    private var previous: [String: JSONValue]?

    public init(settings: any SettingsStoring & SettingsObserving, stateStore: any SyncStateStoring, clock: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.stateStore = stateStore
        self.clock = clock
        previous = try? SettingsCoding.object(of: settings.current)
        settings.observe { [weak self] in self?.settingsDidChange($0) }
    }

    public var state: SyncState { stateStore.state }

    /// 同期のファイルと突き合わせる．取り込んだか，書き出したかを返す
    @discardableResult
    public func sync(with backend: any SyncBackend) throws -> SyncMerge.Result {
        let merged = try merge(remote: try backend.read())
        if !merged.written.isEmpty { try backend.write(merged.written) }
        try commit(merged)
        return merged.result
    }

    /// 突き合わせた結果．同期のファイルに書けたら commit で記録を進める
    public struct Merged: Sendable {
        public let result: SyncMerge.Result
        /// 同期のファイルに書く中身．変わらないファイルは nil
        public let written: SyncFiles
        /// 突き合わせる前の記録．書いているあいだに付いた記録を見分けるのに使う(commit)
        let previousLedger: SyncLedger
    }

    /// 読んでおいた同期のファイルの中身と突き合わせ，この PC の設定に取り込む．
    /// 同期のファイルへの書き込みと記録(commit)は呼ぶ側が行う．ファイルの読み書きをメインスレッドの外で行うときに使う
    /// (クラウドのフォルダは読み書きに時間がかかることがあり，入力を止めないため)
    public func merge(remote files: SyncFiles) throws -> Merged {
        let state = stateStore.state
        let remote = try Self.document(files.current)
        let legacy = try Self.document(files.legacy)
        let local = try SettingsCoding.object(of: settings.current)
        let result = SyncMerge.merge(local: local, ledger: state.ledger, remote: remote, legacy: legacy, scopes: state.scopes, localFields: state.localFields, now: now)
        if result.changedLocal {
            let merged = try SettingsCoding.settings(from: result.settings)
            applyingRemote = true
            defer { applyingRemote = false }
            try settings.update { $0 = merged }
            previous = try? SettingsCoding.object(of: settings.current)
        }
        return Merged(result: result, written: SyncFiles(
            current: result.changedRemote ? try SyncCoding.encoder.encode(result.document) : nil,
            legacy: result.changedLegacy ? try SyncCoding.encoder.encode(result.legacyDocument) : nil
        ), previousLedger: state.ledger)
    }

    private static func document(_ data: Data?) throws -> SyncDocument? {
        guard let data else { return nil }
        guard let document = try? SyncCoding.decoder.decode(SyncDocument.self, from: data) else { throw SyncError.unreadableDocument }
        return document
    }

    /// 同期のファイルに書けたあとで，記録を進める．
    /// 書いているあいだに設定を変えていれば，その記録を残す(残さないと，変えたことが次の同期で届かない)
    public func commit(_ merged: Merged) throws {
        var state = stateStore.state
        let noted = state.ledger
        state.ledger = merged.result.ledger
        SyncMerge.keepChanges(from: merged.previousLedger, to: noted, in: &state.ledger)
        try stateStore.save(state)
    }

    /// 項目をこの Mac だけで持つか(まとまりを同期していても)を変える
    public func setLocal(_ isLocal: Bool, field: String) throws {
        var state = stateStore.state
        if isLocal { state.localFields.insert(field) } else { state.localFields.remove(field) }
        try stateStore.save(state)
    }

    /// まとまりの範囲を変える
    public func setScope(_ scope: SyncScope, for group: SyncGroup) throws {
        var state = stateStore.state
        state.scopes[group] = scope
        try stateStore.save(state)
    }

    public func setEnabled(_ enabled: Bool, folderBookmark: Data?, folderName: String?) throws {
        var state = stateStore.state
        state.isEnabled = enabled
        state.folderBookmark = folderBookmark
        state.folderName = folderName
        try stateStore.save(state)
    }

    /// フォルダをパスで選んで同期を始める(Windows)
    public func setFolder(path: String, name: String) throws {
        var state = stateStore.state
        state.isEnabled = true
        state.folderPath = path
        state.folderName = name
        try stateStore.save(state)
    }

    /// 同期するかだけを変える(フォルダはそのまま)
    public func setEnabled(_ enabled: Bool) throws {
        var state = stateStore.state
        state.isEnabled = enabled
        try stateStore.save(state)
    }

    private func settingsDidChange(_ new: Settings) {
        guard let object = try? SettingsCoding.object(of: new) else { return }
        defer { previous = object }
        guard !applyingRemote, let old = previous else { return }
        var state = stateStore.state
        SyncMerge.noteChange(from: old, to: object, ledger: &state.ledger, localFields: state.localFields, now: now)
        try? stateStore.save(state)
    }
}

/// 同期のファイルと同期の状態の JSON の形(時刻は ISO 8601)
public enum SyncCoding {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
