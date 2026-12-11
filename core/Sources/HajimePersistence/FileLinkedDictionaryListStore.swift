import Foundation
import HajimeApplication
import HajimeDomain

/// リンクした辞書の一覧を JSON のファイルに保存する．ファイルは本人だけが読み書きでき，同期しない．
/// パスは端末ごとに違うので，同期する設定(settings.json)には入れない．
/// 読めないファイル(壊れた・大きすぎる)は使わずに空の一覧で始める
@MainActor
public final class FileLinkedDictionaryListStore: LinkedDictionaryListStoring {
    /// 保存するファイルの形式．あとから項目を追加できるようにオブジェクトで包む
    private struct Document: Codable {
        var dictionaries: [LinkedDictionary]
    }

    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> [LinkedDictionary] {
        guard let data = try? ProtectedFile.read(from: fileURL, maximumBytes: DefaultSettings.maximumLinkedDictionariesFileBytes),
              let document = try? JSONDecoder().decode(Document.self, from: data) else { return [] }
        return LinkedDictionary.sanitized(document.dictionaries)
    }

    public func save(_ list: [LinkedDictionary]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try ProtectedFile.write(encoder.encode(Document(dictionaries: list)), to: fileURL)
    }
}
