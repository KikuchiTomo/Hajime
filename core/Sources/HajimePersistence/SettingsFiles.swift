import Foundation
import HajimeApplication
import HajimeDomain

/// 設定の画面から頼まれたファイルの読み書き(R-16，設定のバックアップ，除外設定の CSV，決まりの一覧)．
/// Windows の設定の画面は別のプロセスなので，エンジンがここを呼んで macOS の設定の画面と同じ読み書きをする．
///
/// 外から来るファイルは，それぞれの読み込みの決まり(大きさの上限・形の確かめ)で読む．
/// 読むのと書くのはメインスレッドの外で行い，入力の処理を止めない．設定に反映するのはメインスレッドで行う
@MainActor
public final class SettingsFiles: SettingsFileHandling {
    private let settings: any SettingsStoring
    private let dictionaries: ImportedDictionaryStore
    /// 連想の辞書の索引．無ければ連想の辞書は取り込めない
    private let associations: AssociationDictionaryStore?

    public init(settings: any SettingsStoring, dictionaries: ImportedDictionaryStore, associations: AssociationDictionaryStore? = nil) {
        self.settings = settings
        self.dictionaries = dictionaries
        self.associations = associations
    }

    // MARK: 取り込んだ辞書

    public func importDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> ImportedDictionary {
        let source = try Self.url(path)
        let list = settings.current.importedDictionaries
        let existing = id.flatMap { id in list.first { $0.id == id } }
        if id != nil, existing == nil { throw .unknownDictionary }
        guard existing != nil || list.count < DefaultSettings.maximumImportedDictionaries else { throw .tooMany }
        let dictionary = existing ?? ImportedDictionary(id: UUID().uuidString, name: source.deletingPathExtension().lastPathComponent, wordCount: 0)
        let imported = try await Self.importFile(source, as: dictionary, into: dictionaries)
        dictionaries.reload(imported)
        if existing != nil, !settings.current.importedDictionaries.contains(where: { $0.id == imported.id }) {
            // 読んでいるあいだに一覧から消した辞書は戻さない．書き直した索引も，どこからも使われないので消す
            dictionaries.remove(imported)
            throw .unknownDictionary
        }
        do {
            try settings.update { _ = ImportedDictionary.record(imported, isNew: existing == nil, in: &$0.importedDictionaries) }
        } catch {
            // 設定に残せなかった新しい辞書の索引は，どこからも使われないので消す
            if existing == nil { dictionaries.remove(imported) }
            throw .writeFailed
        }
        return settings.current.importedDictionaries.first { $0.id == imported.id } ?? imported
    }

    public func removeDictionary(id: String) throws(SettingsFileFailure) {
        guard let dictionary = settings.current.importedDictionaries.first(where: { $0.id == id }) else { throw .unknownDictionary }
        do {
            try settings.update { $0.importedDictionaries.removeAll { $0.id == id } }
        } catch {
            throw .writeFailed
        }
        dictionaries.remove(dictionary)
    }

    // MARK: 連想の辞書

    public func importAssociationDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> AssociationDictionary {
        guard let associations else { throw .unreadable }
        let source = try Self.url(path)
        let list = settings.current.associationDictionaries
        let existing = id.flatMap { id in list.first { $0.id == id && !$0.isBundled } }
        if id != nil, existing == nil { throw .unknownDictionary }
        guard existing != nil || list.count < DefaultSettings.maximumAssociationDictionaries else { throw .tooMany }
        var dictionary = existing ?? AssociationDictionary(id: UUID().uuidString, name: source.deletingPathExtension().lastPathComponent, groupCount: 0)
        let destination = associations.url(for: dictionary)
        // 大きな辞書は読むのに数秒かかるので，メインスレッドの外で読んで索引を書く
        dictionary.groupCount = try await Self.read {
            let groups = try AssociationFileReader.read(from: source)
            try AssociationDictionaryStore.write(groups, to: destination)
            return groups.count
        }
        associations.reload(dictionary)
        let imported = dictionary
        if existing != nil, !settings.current.associationDictionaries.contains(where: { $0.id == imported.id }) {
            // 読んでいるあいだに一覧から消した辞書は戻さない(importDictionary と同じ)
            associations.remove(imported)
            throw .unknownDictionary
        }
        do {
            try settings.update { settings in
                if let index = settings.associationDictionaries.firstIndex(where: { $0.id == imported.id }) {
                    settings.associationDictionaries[index].groupCount = imported.groupCount
                } else {
                    settings.associationDictionaries.append(imported)
                }
            }
        } catch {
            // 設定に残せなかった新しい辞書の索引は，どこからも使われないので消す
            if existing == nil { associations.remove(imported) }
            throw .writeFailed
        }
        return imported
    }

    public func removeAssociationDictionary(id: String) throws(SettingsFileFailure) {
        guard let dictionary = settings.current.associationDictionaries.first(where: { $0.id == id && !$0.isBundled }) else {
            throw .unknownDictionary
        }
        do {
            try settings.update { $0.associationDictionaries.removeAll { $0.id == id } }
        } catch {
            throw .writeFailed
        }
        associations?.remove(dictionary)
    }

    // MARK: 取り込む前に見せる

    /// 取り込む前に，ファイルの中身の読み方を返す(何も登録しない)．大きさの上限は取り込むときと同じ
    public func previewImport(_ kind: ImportPreview.Kind, from path: String) async throws(SettingsFileFailure) -> ImportPreview {
        let source = try Self.url(path)
        let limit = switch kind {
        case .userDictionary: DefaultSettings.maximumUserDictionaryFileBytes
        case .dictionary: DefaultSettings.maximumImportedDictionaryBytes
        case .association: DefaultSettings.maximumAssociationFileBytes
        }
        let preview = try await Self.read {
            try ImportPreviewReader.preview(kind, data: try ProtectedFile.read(from: source, maximumBytes: limit))
        }
        guard preview.importable + preview.unreadable > 0 else { throw .empty }
        return preview
    }

    // MARK: ユーザー辞書

    public func importUserDictionary(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int) {
        let source = try Self.url(path)
        let file = try await Self.read { try UserDictionaryFile.readCounting(from: source) }
        var added = 0
        try apply { added = UserDictionaryEditing.merge(file.entries, into: &$0.userDictionary) }
        return (added, file.skipped)
    }

    public func exportUserDictionary(to path: String) async throws(SettingsFileFailure) {
        let destination = try Self.url(path)
        let entries = settings.current.userDictionary
        try await Self.write { try UserDictionaryFile.write(entries, to: destination) }
    }

    // MARK: バックアップ

    public func exportSettings(to path: String) async throws(SettingsFileFailure) {
        let destination = try Self.url(path)
        let current = settings.current
        try await Self.write { try SettingsTransfer.write(current, to: destination) }
    }

    /// 読み込んだ設定ですべてを置き換える(コマンドは除く)．読めない項目と範囲の外の値は既定値になる(SettingsTransfer)
    public func importSettings(from path: String) async throws(SettingsFileFailure) {
        let source = try Self.url(path)
        let imported = try await Self.read { try SettingsTransfer.read(from: source) }
        // コマンドは読み込んだファイルで置き換えない(アプリやファイルを開く指示を，人から受け取ったファイルで差し込まれないように)
        try apply { $0 = imported.keepingCommands(of: $0) }
    }

    // MARK: 除外設定

    public func importProfileRules(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int) {
        let source = try Self.url(path)
        let file = try await Self.read { try ProfileRuleFile.readCounting(from: source) }
        try apply { ProfileRuleCSV.merge(file.rules, into: &$0) }
        return (file.rules.count, file.skipped)
    }

    public func exportProfileRules(to path: String) async throws(SettingsFileFailure) {
        let destination = try Self.url(path)
        let rules = settings.current.profileRules
        try await Self.write { try ProfileRuleFile.write(rules, to: destination) }
    }

    // MARK: 決まりの一覧

    public func importRuleList(_ list: RuleList, from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int, note: String) {
        let source = try Self.url(path)
        if list == .romajiTable { return try await importLayout(from: source) }
        let rows = try await Self.read { try RuleListFile.read(from: source, readsNext: list.hasNextColumn) }
        var added = 0
        try apply { added = list.merge(rows, into: &$0) }
        return (added, rows.count - added, "")
    }

    /// 配列の表のファイルを読み込む．形式はファイルの中身から見分ける(LayoutFileReader)．
    /// ローマ字の表は，カスタムの表を置き換える．同時打鍵の配列(DvorakJ・やまぶき R・同時打鍵の表)は，同時打鍵の配列を置き換え，
    /// 親指シフト入力とカスタムのローマ字の表を選ぶ．使える行が 1 つも無いファイルでは，今の設定を残して断る
    private func importLayout(from source: URL) async throws(SettingsFileFailure) -> (added: Int, skipped: Int, note: String) {
        var layout = try await Self.read { try LayoutFileReader.read(from: source) }
        if layout.format == .romajiTable {
            let rows = layout.romajiRows
            let table = RuleList.romajiTableRows(from: rows)
            if table.isEmpty { throw .empty }
            let shaped = rows.map { RuleListEditing.romajiRule(keys: $0.key, kana: $0.value, next: $0.next) }.filter(\.isValidRow)
            let unique = Set(shaped.map(\.keys)).count
            layout.skip(.malformedRow, rows.count - shaped.count)
            layout.skip(.duplicateRow, shaped.count - unique)
            layout.skip(.overLimit, max(unique - DefaultSettings.maximumRomajiTableRows, 0))
            layout.skip(.loopingRow, min(unique, DefaultSettings.maximumRomajiTableRows) - table.count)
            try apply {
                _ = RuleList.romajiTable.merge(rows, into: &$0)
                // ローマ字の表を取り込んだら，前に取り込んだ同時打鍵の配列は使わない
                $0.chordLayoutRows = []
            }
            return (table.count, layout.skippedCount, layout.note)
        }
        var rules: [ChordRule] = []
        var seen = Set<String>()
        for rule in layout.chordRules.reversed() where rule.isValid {
            if seen.insert("\(rule.kind.rawValue):\(rule.kind == .simultaneous ? rule.keys.sorted() : rule.keys)").inserted { rules.append(rule) }
        }
        rules.reverse()
        layout.skip(.duplicateRow, layout.chordRules.count - rules.count)
        layout.skip(.overLimit, max(rules.count - DefaultSettings.maximumChordRows, 0))
        rules = Array(rules.prefix(DefaultSettings.maximumChordRows))
        guard !rules.isEmpty else { throw .empty }
        try apply {
            $0.chordLayoutRows = rules
            $0.inputStyle = .thumbShift
            $0.romajiTable = .custom
        }
        return (rules.count, layout.skippedCount, layout.note)
    }

    public func exportRuleList(_ list: RuleList, to path: String) async throws(SettingsFileFailure) {
        let destination = try Self.url(path)
        // 同時打鍵の配列を使っているときは，ローマ字の表の書き出しで同時打鍵の表(# hajime-chord)を書く(読み込みで同じ配列に戻る)
        if list == .romajiTable, settings.current.usesChordLayout {
            let text = LayoutFileReader.chordText(for: settings.current.chordRules ?? [])
            try await Self.write { try Data(text.utf8).write(to: destination, options: .atomic) }
            return
        }
        let rows = list.rows(in: settings.current)
        try await Self.write { try RuleListFile.write(rows, to: destination) }
    }

    // MARK: キー設定の表

    public func readKeymapFile(from path: String) async throws(SettingsFileFailure) -> KeymapFile {
        let source = try Self.url(path)
        let file = try await Self.read { try KeymapFileReader.read(from: source) }
        guard !file.entries.isEmpty else { throw .empty }
        return file
    }

    public func exportKeymap(to path: String) async throws(SettingsFileFailure) {
        let destination = try Self.url(path)
        let keymap = settings.current.keymap
        try await Self.write { try KeymapFileReader.write(keymap, to: destination) }
    }

    // MARK: -

    private func apply(_ change: (inout Settings) -> Void) throws(SettingsFileFailure) {
        do {
            try settings.update(change)
        } catch {
            throw .writeFailed
        }
    }

    private static func url(_ path: String) throws(SettingsFileFailure) -> URL {
        guard let url = LocalFilePath.url(path) else { throw .invalidPath }
        return url
    }

    @concurrent
    private static func importFile(_ source: URL, as dictionary: ImportedDictionary,
                                   into store: ImportedDictionaryStore) async throws(SettingsFileFailure) -> ImportedDictionary {
        do {
            return try store.importFile(from: source, as: dictionary)
        } catch {
            throw failure(reading: error)
        }
    }

    @concurrent
    private static func read<Value: Sendable>(_ body: @Sendable () throws -> Value) async throws(SettingsFileFailure) -> Value {
        do {
            return try body()
        } catch {
            throw failure(reading: error)
        }
    }

    @concurrent
    private static func write(_ body: @Sendable () throws -> Void) async throws(SettingsFileFailure) {
        do {
            try body()
        } catch {
            throw .writeFailed
        }
    }

    /// 読み込みのエラーを，設定の画面に出す理由に分ける(エラーの中身はファイルの中身を含みうるので，種類だけを使う)
    nonisolated static func failure(reading error: any Error) -> SettingsFileFailure {
        switch error {
        case is ProtectedFile.TooLarge,
             DictionaryFileReader.FileError.fileTooLarge, SettingsTransfer.TransferError.fileTooLarge,
             ProfileRuleFile.FileError.fileTooLarge, RuleListFile.FileError.fileTooLarge, UserDictionaryFile.FileError.fileTooLarge:
            return .tooLarge
        case DictionaryFileReader.FileError.empty:
            return .empty
        case SettingsTransfer.TransferError.notSettings:
            return .notSettings
        case let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile:
            return .notFound
        case let error as POSIXError where error.code == .ENOENT:
            return .notFound
        default:
            return .unreadable
        }
    }
}
