import Foundation
import HajimeDomain
@testable import HajimePersistence
import Testing

@Suite("直した変換の記録のファイル(R-33)", .serialized)
@MainActor
struct FileCorrectionLedgerStoreTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hajime-corrections-\(UUID().uuidString)/\(DefaultSettings.correctionLedgerFileName)")
    }

    private func settings(_ learning: LearningMode) -> FileSettingsStore {
        let store = FileSettingsStore(fileURL: temporaryURL().deletingLastPathComponent().appendingPathComponent("settings.json"))
        try? store.update { $0.learning = learning }
        return store
    }

    private let sample = CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: "講演", previous: .word("明日の"))

    @Test("書き出すと本人だけが読み書きできるファイルになり，読み直せる")
    func savesWithPermission() throws {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        store.update { $0.record(sample, day: 20_000) }
        // 書き出すまではファイルに書かない
        #expect(!FileManager.default.fileExists(atPath: url.path))
        store.flush()
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        #endif
        let reloaded = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled)).ledger
        #expect(reloaded.records.count == 1)
        #expect(reloaded.records.first?.chosen == "講演")
        #expect(reloaded.records.first?.lastDay == 20_000)
    }

    @Test("一覧から消した行は，学習を読むだけ・無効にしていても，すぐにファイルから消える", arguments: [LearningMode.enabled, .readOnly, .disabled])
    func removesRows(learning: LearningMode) throws {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        store.update {
            $0.record(sample, day: 20_000)
            $0.record(CorrectionRecord(source: .reselected, reading: "あめ", rejected: "雨", chosen: "飴", previous: .edge), day: 20_000)
        }
        store.flush()
        let opened = FileCorrectionLedgerStore(fileURL: url, settings: settings(learning))
        opened.remove { $0.chosen == "講演" }
        let left = try String(contentsOf: url, encoding: .utf8)
        #expect(!left.contains("講演"))
        #expect(left.contains("飴"))
        opened.remove { _ in true }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("案内を出したことは空の印のファイルに覚え，再起動しても，記録を消しても戻らない．学習が読むだけでも覚える")
    func remembersLearningNotice() throws {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.readOnly))
        #expect(!store.learningNoticeShown)
        store.markLearningNoticeShown()
        #expect(store.learningNoticeShown)
        let mark = url.deletingLastPathComponent().appendingPathComponent(DefaultSettings.learningNoticeFileName)
        #expect(try Data(contentsOf: mark).isEmpty)
        let reopened = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        #expect(reopened.learningNoticeShown)
        reopened.removeAll()
        #expect(reopened.learningNoticeShown)
    }

    @Test("設定の変更の提案を出したことは，種類ごとに空の印のファイルに覚え，開き直しても戻らない")
    func remembersProposals() throws {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.readOnly))
        #expect(!store.proposalShown(.okuriganaAllowed))
        store.markProposalShown(.okuriganaAllowed)
        #expect(store.proposalShown(.okuriganaAllowed))
        #expect(!store.proposalShown(.numberFullwidth))
        let mark = url.deletingLastPathComponent().appendingPathComponent(DefaultSettings.learningProposalFilePrefix + "okuriganaAllowed")
        #expect(try Data(contentsOf: mark).isEmpty)
        let reopened = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        #expect(reopened.proposalShown(.okuriganaAllowed))
        #expect(!reopened.proposalShown(.okuriganaStandard))
    }

    @Test("何も変えなければ書かない")
    func noChange() {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        store.update { _ in }
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("消した行はファイルに残らない．行が無くなればファイルも消す")
    func removedRowsLeaveNoTrace() throws {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        store.update {
            $0.record(sample, day: 1)
            $0.record(CorrectionRecord(source: .reselected, reading: "きかい", rejected: "機会", chosen: "機械", previous: .edge), day: 1)
        }
        store.flush()
        store.update { $0.remove { $0.reading == "こうえん" } }
        store.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("講演"))
        #expect(text.contains("機械"))
        store.update { $0.remove { _ in true } }
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("学習をすべて消すと，ファイルが消える")
    func removeAll() {
        let url = temporaryURL()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        store.update { $0.record(sample, day: 1) }
        store.flush()
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.removeAll()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(store.ledger.isEmpty)
        // 消したあとに書き出しても戻らない
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("学習が無効なら読まず，書かない．すべて消すことはできる")
    func disabled() {
        let url = temporaryURL()
        let enabled = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        enabled.update { $0.record(sample, day: 1) }
        enabled.flush()
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.disabled))
        #expect(store.ledger.isEmpty)
        store.update { $0.remove { _ in true } }
        store.flush()
        #expect(FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled)).ledger.records.count == 1)
        store.removeAll()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("読むだけの設定では読めるが，書かない")
    func readOnly() throws {
        let url = temporaryURL()
        let enabled = FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled))
        enabled.update { $0.record(sample, day: 1) }
        enabled.flush()
        let before = try Data(contentsOf: url)
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings(.readOnly))
        #expect(store.ledger.records.count == 1)
        store.update { $0.record(sample, day: 2) }
        store.flush()
        #expect(store.ledger.records.first?.chosenCount == 1)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("学習を一時停止しているあいだは，読めるが書かない．再開すると書ける")
    func paused() throws {
        let url = temporaryURL()
        let settings = settings(.enabled)
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings)
        store.update { $0.record(sample, day: 1) }
        store.flush()
        let before = try Data(contentsOf: url)
        try settings.update { $0.learningPaused = true }
        #expect(store.ledger.records.count == 1)
        store.update { $0.record(sample, day: 2) }
        store.flush()
        #expect(try Data(contentsOf: url) == before)
        try settings.update { $0.learningPaused = false }
        store.update { $0.record(sample, day: 3) }
        store.flush()
        #expect(try Data(contentsOf: url) != before)
    }

    @Test("設定を途中で読むだけに変えると，書き出していない変更も書かない")
    func switchedToReadOnly() throws {
        let url = temporaryURL()
        let settings = settings(.enabled)
        let store = FileCorrectionLedgerStore(fileURL: url, settings: settings)
        store.update { $0.record(sample, day: 1) }
        try settings.update { $0.learning = .readOnly }
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("壊れたファイルと大きすぎるファイルは読まずに空の記録で始める")
    func brokenFile() throws {
        let url = temporaryURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x00]).write(to: url)
        #expect(FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled)).ledger.isEmpty)
        try Data(count: DefaultSettings.maximumCorrectionLedgerFileBytes + 1).write(to: url)
        #expect(FileCorrectionLedgerStore(fileURL: url, settings: settings(.enabled)).ledger.isEmpty)
    }
}
