import Foundation
import HajimeApplication
import HajimeDomain

/// 使い方の記録(回数だけ)を JSON のファイルに保存する．ファイルは本人だけが読み書きでき，端末の外には出さない
@MainActor
public final class FileUsageStore: UsageRecording, UsageReading {
    private let fileURL: URL
    /// 記録するかは，記録するたびに設定の「使い方を記録する」(recordsUsage)で決める
    private let settings: any SettingsReading
    public private(set) var counts: UsageCounts
    private var unsavedEvents = 0
    private let reader: StoredFile.Reader
    /// 起動したときに開けず，まだ読めていないファイルがあるか．読めるまでは数えず，上書きしない
    private var awaitsFile = false

    public convenience init(fileURL: URL, settings: any SettingsReading) {
        self.init(fileURL: fileURL, settings: settings, reader: { try ProtectedFile.read(from: $0, maximumBytes: $1) })
    }

    init(fileURL: URL, settings: any SettingsReading, reader: @escaping StoredFile.Reader) {
        self.fileURL = fileURL
        self.settings = settings
        self.reader = reader
        self.counts = UsageCounts()
        load()
    }

    public func record(_ event: UsageEvent) {
        guard settings.current.recordsUsage else { return }
        if awaitsFile { load() }
        guard !awaitsFile else { return }
        counts.record(event)
        unsavedEvents += 1
        if unsavedEvents >= DefaultSettings.usageSaveInterval { flush() }
    }

    /// 数えた回数をファイルに書く．入力欄からフォーカスが外れたときなどに呼ぶ
    public func flush() {
        guard unsavedEvents > 0 else { return }
        // 書けなければ，次に書き出すときにもう一度試す
        unsavedEvents = (try? save()) == nil ? 1 : 0
    }

    public func reset() {
        counts = UsageCounts()
        awaitsFile = false
        // 書けないと，消したはずの回数が次に起動したときに戻るので，書けるまで試す
        unsavedEvents = 1
        flush()
    }

    private func save() throws {
        try ProtectedFile.write(JSONEncoder().encode(counts), to: fileURL)
    }

    private func load() {
        let content = StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumUsageFileBytes, using: reader)
        if case .unavailable = content {
            awaitsFile = true
            return
        }
        awaitsFile = false
        if case .data(let data) = content, let saved = try? JSONDecoder().decode(UsageCounts.self, from: data) { counts = saved }
    }
}
