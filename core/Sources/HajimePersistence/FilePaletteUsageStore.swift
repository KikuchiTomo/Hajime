import Foundation
import HajimeApplication
import HajimeDomain

/// パレットで選んだ文字の使い方を JSON のファイルに保存する．ファイルは本人だけが読み書きでき，端末の外には出さない．
/// 読めないファイル(壊れた・大きすぎる)は使わずに空の使い方で始め，次に選んだときに書き直す(パレットを開けなくしない)．
/// 今は開けないだけのファイルは，読めるまで書き直さない
@MainActor
public final class FilePaletteUsageStore: PaletteUsageStoring {
    private let fileURL: URL
    private let reader: StoredFile.Reader
    /// 起動したときに開けず，まだ読めていないファイルがあるか．読めるまでは上書きしない
    private var awaitsFile = false
    public private(set) var usage: PaletteUsage

    public convenience init(fileURL: URL) {
        self.init(fileURL: fileURL, reader: { try ProtectedFile.read(from: $0, maximumBytes: $1) })
    }

    init(fileURL: URL, reader: @escaping StoredFile.Reader) {
        self.fileURL = fileURL
        self.reader = reader
        self.usage = PaletteUsage()
        load()
    }

    public func update(_ change: (inout PaletteUsage) -> Void) {
        if awaitsFile { load() }
        let before = usage
        change(&usage)
        guard usage != before, !awaitsFile else { return }
        try? ProtectedFile.write(JSONEncoder().encode(usage), to: fileURL)
    }

    private func load() {
        let content = StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumPaletteUsageFileBytes, using: reader)
        if case .unavailable = content {
            awaitsFile = true
            return
        }
        awaitsFile = false
        if case .data(let data) = content, let saved = try? JSONDecoder().decode(PaletteUsage.self, from: data) { usage = saved }
    }
}
