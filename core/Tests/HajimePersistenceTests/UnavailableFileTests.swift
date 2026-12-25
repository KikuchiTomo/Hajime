import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimePersistence
import Testing

/// 中身は正しいのに今だけ開けないファイル(Windows で，ほかのプログラムが開いているなど)で，設定や学習を失わないことを確かめる
@MainActor
@Suite("今だけ開けないファイル")
struct UnavailableFileTests {
    /// isOpen が true のあいだは開けないことにする
    private final class Gate {
        var isOpen = true

        func read(_ url: URL, _ maximumBytes: Int) throws -> Data {
            if isOpen { throw CocoaError(.fileReadUnknown) }
            return try ProtectedFile.read(from: url, maximumBytes: maximumBytes)
        }
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-unavailable-\(UUID().uuidString)", isDirectory: true)

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path) }

    @Test("設定: 脇に置かず，既定値で上書きもしない．読めるようになったら元の設定に戻る", arguments: [true, false])
    func settings(reloads: Bool) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("settings.json")
        try FileSettingsStore(fileURL: url).update { $0.englishTerms = ["Hajime"] }
        let gate = Gate()
        let store = FileSettingsStore(fileURL: url, reader: gate.read)
        #expect(store.current == DefaultSettings.settings && store.awaitsFile && store.setAsideFile == nil)
        #expect(throws: FileSettingsStore.StoreError.fileUnavailable) { try store.update { $0.liveConversion.toggle() } }
        #expect(FileSettingsStore(fileURL: url).current.englishTerms == ["Hajime"])
        gate.isOpen = false
        if reloads { store.reload() }
        try store.update { $0.yenKey = .alwaysYen }
        #expect(!store.awaitsFile)
        let saved = FileSettingsStore(fileURL: url).current
        #expect(saved.englishTerms == ["Hajime"] && saved.yenKey == .alwaysYen)
        #expect(try names() == ["settings.json"])
    }

    @Test("設定: あとで読めても壊れていたら，脇に置いてから書く")
    func brokenSettings() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("settings.json")
        try Data("壊れた設定".utf8).write(to: url)
        let gate = Gate()
        let store = FileSettingsStore(fileURL: url, reader: gate.read)
        gate.isOpen = false
        try store.update { $0.yenKey = .alwaysYen }
        #expect(store.setAsideFile != nil)
        #expect(try names().count == 2)
    }

    @Test("直した変換の記録: 開けないあいだに直しても，前の記録を消さない")
    func corrections() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = FileSettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        try settings.update { $0.learning = .enabled }
        let url = root.appendingPathComponent("corrections.tsv")
        func record(_ chosen: String) -> CorrectionRecord {
            CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: chosen)
        }
        let first = FileCorrectionLedgerStore(fileURL: url, settings: settings)
        first.update { $0.record(record("講演"), day: 1) }
        first.flush()
        let gate = Gate()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings, reader: gate.read)
        store.update { $0.record(record("公演"), day: 2) }
        store.flush()
        #expect(store.ledger.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("講演"))
        gate.isOpen = false
        store.update { $0.record(record("公演"), day: 2) }
        store.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("講演") && text.contains("公演"))
    }

    @Test("使い方の記録とパレットの使い方: 読めるまで上書きしない")
    func usage() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = FileSettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        try settings.update { $0.recordsUsage = true }
        let countsURL = root.appendingPathComponent("usage.json"), paletteURL = root.appendingPathComponent("palette-usage.json")
        let counts = FileUsageStore(fileURL: countsURL, settings: settings)
        counts.record(.conversionOpened)
        counts.flush()
        FilePaletteUsageStore(fileURL: paletteURL).update { $0.record("😀", at: Date(timeIntervalSince1970: 0)) }
        let gate = Gate()
        let laterCounts = FileUsageStore(fileURL: countsURL, settings: settings, reader: gate.read)
        let laterPalette = FilePaletteUsageStore(fileURL: paletteURL, reader: gate.read)
        laterCounts.record(.conversionOpened)
        laterCounts.flush()
        laterPalette.update { $0.record("🍣", at: Date(timeIntervalSince1970: 1)) }
        #expect(FileUsageStore(fileURL: countsURL, settings: settings).counts.conversionsOpened == 1)
        let before = FilePaletteUsageStore(fileURL: paletteURL).usage
        gate.isOpen = false
        laterCounts.record(.conversionOpened)
        laterCounts.flush()
        laterPalette.update { $0.record("🍣", at: Date(timeIntervalSince1970: 1)) }
        #expect(FileUsageStore(fileURL: countsURL, settings: settings).counts.conversionsOpened == 2)
        var expected = before
        expected.record("🍣", at: Date(timeIntervalSince1970: 1))
        #expect(FilePaletteUsageStore(fileURL: paletteURL).usage == expected)
    }

    @Test("消す操作で書けなかったら，学習の設定によらず，次に書き出すときにもう一度消す")
    func retriesRemoval() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = FileSettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        try settings.update { $0.learning = .enabled }
        let folder = root.appendingPathComponent("data", isDirectory: true), url = folder.appendingPathComponent("corrections.tsv")
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings)
        for chosen in ["講演", "公演"] {
            store.update { $0.record(CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: chosen), day: 1) }
        }
        store.flush()
        // フォルダの代わりにファイルを置いて，書けなくする
        let aside = root.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: folder, to: aside)
        try Data().write(to: folder)
        store.remove { $0.chosen == "講演" }
        try settings.update { $0.learning = .disabled }
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: aside, to: folder)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("講演"))
        store.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("講演") && text.contains("公演"))
    }

    @Test("リンクした辞書の一覧: 開けないあいだにリンクしても前の一覧を消さず，開けたら読み直す")
    func linkedDictionaries() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("linked.json")
        let words = root.appendingPathComponent("words.tsv")
        try FileLinkedDictionaryListStore(fileURL: url).save([LinkedDictionary(id: "a", path: words.path)])
        try Data("はじめ\tHajime IME\n".utf8).write(to: words)
        let gate = Gate()
        let store = FileLinkedDictionaryListStore(fileURL: url, reader: gate.read)
        let dictionaries = LinkedDictionaries(store: store, files: LinkedDictionaryFile(), now: { Date() })
        #expect(dictionaries.dictionaries.isEmpty && store.awaitsFile)
        await #expect(throws: LinkedDictionaries.EditFailure.writeFailed) {
            try await dictionaries.add(path: root.appendingPathComponent("other.tsv").path)
        }
        #expect(FileLinkedDictionaryListStore(fileURL: url).load().map(\.id) == ["a"])
        gate.isOpen = false
        await dictionaries.reload()
        #expect(dictionaries.dictionaries.map(\.id) == ["a"])
        #expect(dictionaries.entries.map(\.word) == ["Hajime IME"])
    }
}
