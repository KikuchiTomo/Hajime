import Foundation
import HajimeApplication
import HajimeDomain

/// 直した変換の記録(文脈学習．R-33)を，学習データと同じフォルダの TSV のファイルに保存する．
/// ファイルは本人だけが読み書きでき，端末の外には出さない(同期のフォルダにも置かない)．
/// 追記はせず，変わったときだけ全体を書き直す(消した行をファイルに残さないため)．
/// 設定の「学習」が無効なら読まず，読むだけなら書かない．中身はログに出さない
@MainActor
public final class FileCorrectionLedgerStore: CorrectionLedgerStoring {
    private let fileURL: URL
    /// 読むか・書くかは，使うたびに設定の「学習」(learning)で決める
    private let settings: any SettingsReading
    /// 読んだ記録．まだ読んでいなければ nil
    private var loaded: CorrectionLedger?
    private var hasUnsavedChanges = false

    public init(fileURL: URL, settings: any SettingsReading) {
        self.fileURL = fileURL
        self.settings = settings
    }

    public var ledger: CorrectionLedger {
        guard settings.current.learning != .disabled else { return CorrectionLedger() }
        if let loaded { return loaded }
        let ledger = Self.load(from: fileURL)
        loaded = ledger
        return ledger
    }

    public func update(_ change: (inout CorrectionLedger) -> Void) {
        guard settings.current.learning == .enabled else { return }
        var changed = ledger
        change(&changed)
        guard changed != loaded else { return }
        loaded = changed
        hasUnsavedChanges = true
    }

    public func flush() {
        guard hasUnsavedChanges, settings.current.learning == .enabled, let loaded else { return }
        hasUnsavedChanges = !save(loaded)
    }

    /// ファイルに書く．書けなければ false(次に書き出すときにもう一度試す．エラーの中身にはパスが入るので出さない)
    private func save(_ ledger: CorrectionLedger) -> Bool {
        do {
            if ledger.isEmpty {
                // 行が無くなったらファイルごと消す
                if FileManager.default.fileExists(atPath: fileURL.path) { try FileManager.default.removeItem(at: fileURL) }
            } else {
                try ProtectedFile.write(Data(ledger.encoded().utf8), to: fileURL)
            }
            return true
        } catch {
            return false
        }
    }

    public func removeAll() {
        loaded = CorrectionLedger()
        hasUnsavedChanges = false
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func remove(where matches: (CorrectionRecord) -> Bool) {
        var changed = loaded ?? Self.load(from: fileURL)
        guard changed.remove(where: matches) > 0 else { return }
        loaded = changed
        hasUnsavedChanges = !save(changed)
    }

    /// 読めないファイル(無い・大きすぎる・UTF-8 でない)は空の記録として始める．合わない行は CorrectionLedger が捨てる
    private static func load(from url: URL) -> CorrectionLedger {
        guard let data = try? ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumCorrectionLedgerFileBytes),
            let text = String(data: data, encoding: .utf8)
        else { return CorrectionLedger() }
        return CorrectionLedger(decoding: text)
    }
}
