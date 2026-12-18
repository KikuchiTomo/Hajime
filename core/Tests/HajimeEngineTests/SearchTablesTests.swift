import Foundation
import HajimeDomain
@testable import HajimeEngine
import HajimeTestSupport
import Testing

@Suite("同梱の探索のデータ(R-25)")
struct SearchTablesTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-search-tables-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 中身はデータとして読めない小さなファイル(確かめる所だけを見る)
    private func write(to directory: URL, except missing: SearchTables.Kind? = nil) throws {
        for kind in SearchTables.Kind.allCases where kind != missing { try Data("abc".utf8).write(to: directory.appendingPathComponent(kind.rawValue)) }
    }

    /// 「abc」の大きさと SHA-256
    private func small(_ kind: SearchTables.Kind) -> (name: String, size: Int, sha256: String) {
        (kind.rawValue, 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    private func failure(at directory: URL, previous: VerificationRecord.Entry? = nil) -> SearchTables.LoadError? {
        do throws(SearchTables.LoadError) {
            _ = try SearchTables.verified(at: directory, files: small, previous: previous)
            return nil
        } catch {
            return error
        }
    }

    @Test("ファイルの名前・大きさ・ハッシュが，取得と組み立てに使う一覧と同じ")
    func matchesList() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("tools/models/search-tables.tsv"), encoding: .utf8)
        let rows = text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.hasPrefix("source\t") }.map { $0.split(separator: "\t").map(String.init) }
        #expect(rows == SearchTables.Kind.allCases.map { [$0.rawValue, $0.file.name, String($0.file.size), $0.file.sha256] })
    }

    @Test("1 つも無ければ，入れていないものとして扱い，起動の結果に失敗を残さない")
    func notInstalled() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(failure(at: directory) == .notInstalled)
        let missing = directory.appendingPathComponent("missing", isDirectory: true)
        #expect(failure(at: missing) == .notInstalled)
        #expect(StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: nil, searchTables: missing).searchTables == nil)
    }

    @Test("一部が無い・大きさが違う・中身が違うときは，全部使わない", arguments: SearchTables.Kind.allCases)
    func rejectsIncompleteSet(kind: SearchTables.Kind) throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(to: directory, except: kind)
        #expect(failure(at: directory) == .unverified(kind, .fileNotFound))
        try Data("abcd".utf8).write(to: directory.appendingPathComponent(kind.rawValue))
        #expect(failure(at: directory) == .unverified(kind, .sizeMismatch(actual: 4)))
        try Data("abd".utf8).write(to: directory.appendingPathComponent(kind.rawValue))
        #expect(failure(at: directory) == .unverified(kind, .hashMismatch))
    }

    @Test("ハッシュが合っても，データとして読めなければ使わない")
    func rejectsUnreadable() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(to: directory)
        #expect(failure(at: directory) == .invalid)
    }

    @Test("壊れたデータが入っていても，ほかの確かめの結果は変わらず，失敗だけを知らせる")
    func startupKeepsOthers() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("abc".utf8).write(to: directory.appendingPathComponent(SearchTables.Kind.sequences.file.name))
        let resources = StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: nil, searchTables: directory)
        guard case .failure(.unverified(.sequences, .sizeMismatch(actual: 3))) = resources.searchTables else {
            Issue.record("失敗の理由が違う")
            return
        }
        #expect(resources.languageModel == nil)
    }
}
