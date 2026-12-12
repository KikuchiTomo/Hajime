import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import Testing

@Suite("追加の語彙")
@MainActor
struct ExtraVocabularyTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-extra-vocabulary-\(UUID().uuidString)", isDirectory: true)
    private var store: URL { root.appendingPathComponent("store", isDirectory: true) }

    /// 小さな配布物を tar で作り，その版の情報を返す
    private func makeRelease(version: String = "9.9.9", marker: String = "a") throws -> (release: ExtraVocabularyRelease, archive: URL) {
        let source = root.appendingPathComponent("source-\(version)", isDirectory: true)
        let dictionary = source.appendingPathComponent("hajime-dictionary-\(version)/Dictionary", isDirectory: true)
        try FileManager.default.createDirectory(at: dictionary.appendingPathComponent("louds"), withIntermediateDirectories: true)
        let body = Data(marker.utf8)
        try body.write(to: dictionary.appendingPathComponent("louds/charID.chid"))
        let manifest = Data("\(FileDigest.sha256(of: body))  louds/charID.chid\n".utf8)
        try manifest.write(to: dictionary.appendingPathComponent("SHA256SUMS"))
        let archive = root.appendingPathComponent("hajime-dictionary-\(version).tar.gz")
        try ArchiveTool.run(["-czf", ArchiveTool.nativePath(archive), "-C", ArchiveTool.nativePath(source), "hajime-dictionary-\(version)"])
        let data = try Data(contentsOf: archive)
        return (ExtraVocabularyRelease(version: version, wordCount: 1, archiveBytes: data.count, archiveSHA256: FileDigest.sha256(of: data),
                                       manifestSHA256: FileDigest.sha256(of: manifest)), archive)
    }

    private func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: store.path)) ?? []).sorted() }

    private func startup(_ store: ExtraVocabularyStore) -> StartupResources {
        store.discardUnused()
        return StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: root.appendingPathComponent("bundled"), extraVocabulary: store)
    }

    @Test("選んだファイルを入れると，次の起動から使う．消すと，次の起動で消える")
    func installsAndRemoves() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let store = ExtraVocabularyStore(root: store, release: release)
        var resources = startup(store)
        #expect(resources.extraVocabulary == .notInstalled)
        var vocabulary = ExtraVocabulary(store: store, outcome: resources.extraVocabulary, resolve: { URL(fileURLWithPath: $0) })
        #expect(vocabulary.status.state == .notInstalled)
        try await vocabulary.install(from: archive.path)
        #expect(vocabulary.status.state == .startsNextTime)
        #expect(files() == [release.identifier])

        resources = startup(store)
        #expect(resources.extraVocabulary == .used)
        #expect(try resources.dictionary?.get().url == store.dictionaryDirectory)
        vocabulary = ExtraVocabulary(store: store, outcome: resources.extraVocabulary, resolve: { URL(fileURLWithPath: $0) })
        #expect(vocabulary.status.state == .inUse)
        try vocabulary.remove()
        // 使っているあいだは消さない
        #expect(vocabulary.status.state == .endsNextTime)
        #expect(FileManager.default.fileExists(atPath: store.dictionaryDirectory.path))
        // 起動する前なら，入れ直して取り消せる
        try await vocabulary.install(from: archive.path)
        #expect(vocabulary.status.state == .inUse)
        try vocabulary.remove()

        #expect(startup(store).extraVocabulary == .notInstalled)
        #expect(files().isEmpty)
    }

    @Test("配布物と違うファイルは入れず，前の状態も変えない")
    func rejectsOtherFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let (_, other) = try makeRelease(version: "9.9.8", marker: "b")
        let store = ExtraVocabularyStore(root: store, release: release)
        #expect(throws: SettingsFileFailure.notVocabulary) { try store.install(from: other) }
        // 大きさが同じで中身だけ違うファイル
        var data = try Data(contentsOf: archive)
        data[data.count / 2] ^= 1
        let broken = root.appendingPathComponent("broken.tar.gz")
        try data.write(to: broken)
        #expect(throws: SettingsFileFailure.notVocabulary) { try store.install(from: broken) }
        #expect(throws: SettingsFileFailure.notFound) { try store.install(from: root.appendingPathComponent("missing")) }
        #expect(!store.isInstalled)
        #expect(files().isEmpty)
        let vocabulary = ExtraVocabulary(store: store, outcome: .notInstalled, resolve: { _ in nil })
        await #expect(throws: SettingsFileFailure.invalidPath) { try await vocabulary.install(from: "relative") }
    }

    @Test("展開した中身が一覧と違えば入れない")
    func rejectsBrokenContents() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let store = ExtraVocabularyStore(root: store, release: release) { copy, directory in
            try ArchiveTool.extract(copy, to: directory)
            try Data("x".utf8).write(to: directory.appendingPathComponent("\(release.directoryName)/Dictionary/louds/charID.chid"))
        }
        #expect(throws: SettingsFileFailure.notVocabulary) { try store.install(from: archive) }
        #expect(files().isEmpty)
    }

    @Test("入れたあとに壊れた辞書は使わず，同梱の辞書に戻る．入れ直せば使える")
    func fallsBackWhenCorrupted() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let store = ExtraVocabularyStore(root: store, release: release)
        try store.install(from: archive)
        try Data("x".utf8).write(to: store.dictionaryDirectory.appendingPathComponent("louds/charID.chid"))
        let resources = startup(store)
        #expect(resources.extraVocabulary == .rejected)
        // 同梱の辞書を確かめた結果が入る(ここでは同梱の辞書を置いていないので，その失敗)
        #expect(throws: BundledDictionary.VerificationError.manifestNotFound) { try resources.dictionary?.get() }
        let vocabulary = ExtraVocabulary(store: store, outcome: resources.extraVocabulary, resolve: { URL(fileURLWithPath: $0) })
        #expect(vocabulary.status.state == .rejected)
        try await vocabulary.install(from: archive.path)
        #expect(startup(store).extraVocabulary == .used)
    }

    @Test("版が変わると，前の版は次の起動で消える")
    func discardsOldVersions() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (old, oldArchive) = try makeRelease(version: "9.9.8", marker: "b")
        let (new, newArchive) = try makeRelease()
        try ExtraVocabularyStore(root: store, release: old).install(from: oldArchive)
        let store = ExtraVocabularyStore(root: store, release: new)
        #expect(startup(store).extraVocabulary == .notInstalled)
        #expect(files().isEmpty)
        try store.install(from: newArchive)
        #expect(startup(store).extraVocabulary == .used)
    }

    @Test("入れるときに確かめた結果を記録し，次の起動で確かめ直さない．同梱の辞書の記録は残す")
    func recordsVerificationWhenInstalling() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let bundled = VerificationRecord.Entry(location: "/bundled", expectedSHA256: "a", files: "b")
        let records = RecordStore(VerificationRecord(appVersion: "1", entries: ["dictionary": bundled]))
        let store = ExtraVocabularyStore(root: store, release: release, records: records, appVersion: "1")
        try store.install(from: archive)
        let written = try #require(records.load())
        #expect(written.entries["dictionary"] == bundled)
        let entry = try #require(written.entries[StartupResources.extraVocabularyKey])
        #expect(entry.location == store.dictionaryDirectory.path)
        #expect(entry.expectedSHA256 == release.manifestSHA256)
        // 起動で求めた記録が同じなら，ハッシュは求め直さず，記録も書き直さない
        let saves = records.saves
        #expect(startup(store, records: records).extraVocabulary == .used)
        #expect(records.saves == saves)
        #expect(records.load() == written)
    }

    @Test("記録を書いたあとに変わったファイルは，確かめ直して使わない")
    func detectsChangesAfterRecording() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (release, archive) = try makeRelease()
        let records = RecordStore(nil)
        let store = ExtraVocabularyStore(root: store, release: release, records: records, appVersion: "1")
        try store.install(from: archive)
        #expect(records.load()?.entries[StartupResources.extraVocabularyKey] != nil)
        // 大きさが同じで中身だけ違うファイルに置き換える
        let file = store.dictionaryDirectory.appendingPathComponent("louds/charID.chid")
        try FileManager.default.removeItem(at: file)
        try Data("b".utf8).write(to: file)
        #expect(startup(store, records: records).extraVocabulary == .rejected)
        #expect(records.load()?.entries[StartupResources.extraVocabularyKey] == nil)
    }

    private func startup(_ store: ExtraVocabularyStore, records: RecordStore) -> StartupResources {
        store.discardUnused()
        return StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: root.appendingPathComponent("bundled"), extraVocabulary: store,
                                         records: records, appVersion: "1")
    }
}

/// 記録をメモリーに持ち，書いた回数を数える
private final class RecordStore: VerificationRecordStoring, @unchecked Sendable {
    private var record: VerificationRecord?
    private(set) var saves = 0

    init(_ record: VerificationRecord?) { self.record = record }
    func load() -> VerificationRecord? { record }
    func save(_ record: VerificationRecord) {
        self.record = record
        saves += 1
    }
}
