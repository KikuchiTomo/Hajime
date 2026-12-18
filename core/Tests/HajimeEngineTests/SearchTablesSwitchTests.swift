import Foundation
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import KanaKanjiConverterModule
import Testing

/// 起動のあとで探索のデータを読んで切り替える(loadSearchTablesInBackground)のを，本物の変換器(Zenzai なし)で確かめる
@Suite("探索のデータの切り替え(本物のエンジン)")
@MainActor
struct SearchTablesSwitchTests {
    private let reading = "きかんのこうぞう"

    private func makeEngine() throws -> (engine: AzooKeyConverterEngine, directory: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-switch-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "switch", languageModel: LanguageModelTableWriter.model(["$": -2]))
        return (engine, directory)
    }

    /// 今は 1 番目でない候補 target の並びだけを持つデータを作る
    private func tables(favoring target: String) throws -> SearchTables {
        var values: [UInt64: Double] = [:]
        let characters = ["^"] + target.map(String.init)
        for index in 1..<characters.count {
            values[FingerprintTableWriter.key(characters[index])] = -5
            values[FingerprintTableWriter.key(characters[index - 1] + characters[index])] = -0.1
        }
        let model = try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: values, total: 100_000)))
        return SearchTables(model: model, languageModel: try LanguageModelTableWriter.model(["$": -2]))
    }

    /// 読み込みの終わりを待って切り替えさせる
    private func switchAndWait(_ engine: AzooKeyConverterEngine, to tables: SearchTables, delay: TimeInterval = 0) async {
        await withCheckedContinuation { continuation in
            engine.loadSearchTablesInBackground(load: {
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                return .success(tables)
            }, completion: { _ in continuation.resume() })
        }
    }

    @Test("起動直後は探索のデータを使わずに変換し，読み終えたら次の変換から探索のデータを使うようになる．前から使っている入力欄にも効く")
    func switchesAfterLoading() async throws {
        let (engine, directory) = try makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = engine.makeSession()
        let plain = session.candidates(for: reading).map(\.text)
        let target = try #require(plain.dropFirst().first { $0 != reading && $0.count >= 4 })
        // 読み込みが終わるまでは，何度変換しても探索のデータを使わないまま
        #expect(session.candidates(for: reading).map(\.text) == plain)
        await switchAndWait(engine, to: try tables(favoring: target))
        #expect(session.candidates(for: reading).first?.text == target)
        #expect(engine.makeSession().candidates(for: reading).first?.text == target)
    }

    @Test("読み込みに失敗したときは，探索のデータを使わないまま動き続ける．入れていないときは何も知らせない")
    func keepsWorkingWithoutTables() async throws {
        let (engine, directory) = try makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plain = engine.makeSession().candidates(for: reading).map(\.text)
        let failure = await withCheckedContinuation { (continuation: CheckedContinuation<Result<SearchTables, SearchTables.LoadError>, Never>) in
            engine.loadSearchTablesInBackground(load: { .failure(.invalid) }, completion: { continuation.resume(returning: $0) })
        }
        if case .failure(let error) = failure { #expect(error == .invalid) } else { Issue.record("失敗の結果が届いていません") }
        #expect(engine.makeSession().candidates(for: reading).map(\.text) == plain)
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-no-tables-\(UUID().uuidString)")
        let reported = ReportBox()
        engine.loadSearchTablesInBackground(at: missing, records: nil, appVersion: "") { reported.set($0) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(reported.value == nil)
        #expect(engine.makeSession().candidates(for: reading).map(\.text) == plain)
    }

    @Test("変換を繰り返しているあいだに切り替わっても，1 回の変換の候補の一覧は，探索のデータを使わない一覧か探索のデータを使う一覧のどちらか 1 つで，混ざらない．確定はその一覧の候補で決まる")
    func eachConversionUsesOneSetOfTables() async throws {
        let (engine, directory) = try makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = engine.makeSession()
        let plain = session.candidates(for: reading).map(\.text)
        let target = try #require(plain.dropFirst().first { $0 != reading && $0.count >= 4 })
        let switched = try tables(favoring: target)
        let reference = try makeEngine()
        defer { try? FileManager.default.removeItem(at: reference.directory) }
        reference.engine.useSearchTables(languageModel: switched.languageModel, searchModel: switched.model)
        let searched = reference.engine.makeSession().candidates(for: reading).map(\.text)
        #expect(searched.first == target)

        // 切り替えを，変換を繰り返しているあいだの途中で起こす
        let done = Task { await switchAndWait(engine, to: switched, delay: 0.05) }
        var seen = Set<[String]>()
        var shown: [HajimeDomain.Candidate] = []
        for _ in 0..<60 {
            shown = session.candidates(for: reading)
            seen.insert(shown.map(\.text))
            session.endComposition()
        }
        await done.value
        #expect(seen.isSubset(of: [plain, searched]))
        // 切り替わったあとは探索のデータを使う一覧になり，その一覧の候補を確定できる
        shown = session.candidates(for: reading)
        #expect(shown.map(\.text) == searched)
        let chosen = try #require(shown.first)
        session.didCommit(chosen)
        #expect(chosen.text == target)
    }
}

private final class ReportBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SearchTables.LoadError?
    var value: SearchTables.LoadError? { lock.withLock { stored } }
    func set(_ error: SearchTables.LoadError) { lock.withLock { stored = error } }
}
