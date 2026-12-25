import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 選び直して確定した語句が，エンジンを終えて起動し直しても 1 番目のままか．Zenzai があると，学習した語への加点が小さく，元の語に戻っていた．
/// Zenzai ありは，環境変数 HAJIME_ZENZAI_MODEL にモデルの場所があるときだけ動かす
@MainActor
@Suite("起動し直しても，選び直した語句が 1 番目のまま", .serialized)
struct LearnedOrderTests {
    nonisolated private static let modelPath = ProcessInfo.processInfo.environment["HAJIME_ZENZAI_MODEL"]
    nonisolated private static let readings = ["きかい", "せいか", "きしょう", "こうか", "せいさく", "こうせい", "じしん", "けんとう"]

    private func makeEngine(_ directory: URL, usesModel: Bool) throws -> AzooKeyConverterEngine {
        let model = usesModel ? try ZenzaiModel.verified(at: URL(fileURLWithPath: try #require(Self.modelPath))) : nil
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "learned-order", zenzai: model)
        if model != nil { engine.apply(.zenzaiAndJinen) }
        return engine
    }

    private func texts(_ reading: String, in engine: AzooKeyConverterEngine, after text: String? = nil) -> [String] {
        let session = engine.makeSession()
        defer { session.endComposition() }
        session.setLeftContext(text)
        return session.candidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text)
    }

    private func commit(_ text: String, for reading: String, in engine: AzooKeyConverterEngine) throws {
        let session = engine.makeSession()
        session.didCommit(try #require(session.candidates(for: reading).first { $0.text == text && $0.readingCount == reading.count }))
        session.endComposition()
    }

    private func withDirectory(_ body: (URL) throws -> Void) rethrows {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learned-order-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func checkRestart(usesModel: Bool) throws {
        try withDirectory { directory in
            var chosen: [String: String] = [:]
            do {
                let engine = try makeEngine(directory, usesModel: usesModel)
                for reading in Self.readings {
                    let second = try #require(texts(reading, in: engine).dropFirst().first)
                    try commit(second, for: reading, in: engine)
                    chosen[reading] = second
                }
                engine.flushLearning()
                for reading in Self.readings { #expect(texts(reading, in: engine).first == chosen[reading], "終える前: \(reading)") }
            }
            let restarted = try makeEngine(directory, usesModel: usesModel)
            for reading in Self.readings { #expect(texts(reading, in: restarted).first == chosen[reading], "起動し直したあと: \(reading)") }
        }
    }

    @Test("Zenzai なし")
    func withoutModel() throws { try checkRestart(usesModel: false) }

    @Test("Zenzai あり", .enabled(if: modelPath != nil))
    func withModel() throws { try checkRestart(usesModel: true) }

    @Test("元の語も確定したことがあれば，学習した語句に決めつけず Zenzai に任せる．入力位置の前に文字があるときも任せる", .enabled(if: modelPath != nil))
    func leavesChoiceToModel() throws {
        try withDirectory { directory in
            let reading = "きかい"
            let engine = try makeEngine(directory, usesModel: true)
            let first = try #require(texts(reading, in: engine).first)
            let context = "古い"
            let inContext = try #require(texts(reading, in: engine, after: context).first)
            let second = try #require(texts(reading, in: engine).dropFirst().first)
            try commit(second, for: reading, in: engine)
            engine.flushLearning()
            #expect(texts(reading, in: engine).first == second)
            #expect(texts(reading, in: engine, after: context).first == inContext)
            for _ in 0..<3 { try commit(first, for: reading, in: engine) }
            engine.flushLearning()
            #expect(texts(reading, in: engine).first == first)
        }
    }
}
