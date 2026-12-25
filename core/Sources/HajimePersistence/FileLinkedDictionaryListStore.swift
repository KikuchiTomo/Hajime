import Foundation
import HajimeApplication
import HajimeDomain

/// リンクした辞書の一覧を JSON のファイルに保存する．ファイルは本人だけが読み書きでき，同期しない．
/// パスは端末ごとに違うので，同期する設定(settings.json)には入れない．
/// 読めないファイル(壊れた・大きすぎる)は使わずに空の一覧で始める．
/// 今は開けないだけのファイルは，読めるまで書き直さない(リンクの一覧を消さないため)
@MainActor
public final class FileLinkedDictionaryListStore: LinkedDictionaryListStoring {
    /// 保存するファイルの形式．あとから項目を追加できるようにオブジェクトで包む
    private struct Document: Codable {
        var dictionaries: [LinkedDictionary]
    }

    enum StoreError: Error, Equatable {
        /// 一覧のファイルを今は開けない
        case fileUnavailable
    }

    private let fileURL: URL
    private let reader: StoredFile.Reader
    public private(set) var awaitsFile = false

    public convenience init(fileURL: URL) {
        self.init(fileURL: fileURL, reader: { try ProtectedFile.read(from: $0, maximumBytes: $1) })
    }

    init(fileURL: URL, reader: @escaping StoredFile.Reader) {
        self.fileURL = fileURL
        self.reader = reader
    }

    public func load() -> [LinkedDictionary] {
        let content = StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumLinkedDictionariesFileBytes, using: reader)
        if case .unavailable = content { awaitsFile = true } else { awaitsFile = false }
        guard case .data(let data) = content, let document = try? JSONDecoder().decode(Document.self, from: data) else { return [] }
        return LinkedDictionary.sanitized(document.dictionaries)
    }

    public func save(_ list: [LinkedDictionary]) throws {
        guard !awaitsFile else { throw StoreError.fileUnavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try ProtectedFile.write(encoder.encode(Document(dictionaries: list)), to: fileURL)
    }
}
