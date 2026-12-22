import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 確定した語句を学ぶ時と回数．学習のファイルに何が入るかを，本物の変換器で見る
@MainActor
@Suite("R-33: 打ち間違えたまま確定した語句を 1 回では学ばない", .serialized)
struct PhraseLearningTests {
    private func withEngine(_ body: (AzooKeyConverterEngine) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-phrase-learning-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "test"))
    }

    /// reading の第 1 候補を語句として確定する．確定した表記を返す
    @discardableResult
    private func commit(_ reading: String, in session: any KanaKanjiConverting, chosen: Bool = false) throws -> String {
        let candidate = try #require(session.candidates(for: reading).first { $0.readingCount == reading.count })
        session.didCommitWithoutLearning(candidate)
        session.learnPhrase([candidate], chosen: chosen)
        session.endComposition()
        return candidate.text
    }

    private func count(_ text: String, in engine: AzooKeyConverterEngine) -> Int {
        engine.learnedPhrases().filter { $0.text == text }.map(\.count).max() ?? 0
    }

    private static let mistyped = "よろしくおねがいしmす"
    private static let plain = "よろしくおねがいします"

    @Test("ふつうの語句は 1 回で学び，予測に出る")
    func plainPhrase() throws {
        try withEngine { engine in
            let session = engine.makeSession()
            let text = try commit(Self.plain, in: session)
            #expect(count(text, in: engine) == 1)
            #expect(session.predictions(for: "よろしくおね").contains { $0.text == text && $0.isLearned })
        }
    }

    @Test("打ち間違いらしい語句は 2 回目の確定で学ぶ．選び直したものは 1 回で学ぶ")
    func mistypedPhrase() throws {
        try withEngine { engine in
            let session = engine.makeSession()
            let text = try commit(Self.mistyped, in: session)
            #expect(count(text, in: engine) == 0)
            #expect(!session.predictions(for: "よろしくおね").contains { $0.text == text })
            try commit(Self.mistyped, in: session)
            #expect(count(text, in: engine) == 2)
            #expect(session.predictions(for: "よろしくおね").contains { $0.text == text })
        }
        try withEngine { engine in
            let text = try commit(Self.mistyped, in: engine.makeSession(), chosen: true)
            #expect(engine.learnedPhrases().contains { $0.text == text })
            #expect(engine.makeSession().predictions(for: "よろしくおね").contains { $0.text == text })
        }
    }

    @Test("この決まりより前に 1 回だけ学んだ打ち間違いは，学習に残したまま予測に出さない．2 回学んだものは出す")
    func olderHistory() throws {
        try withEngine { engine in
            let session = engine.makeSession()
            for times in 1...2 {
                // 前の版と同じく，確定してすぐ学ばせる
                let candidate = try #require(session.candidates(for: Self.mistyped).first { $0.readingCount == Self.mistyped.count })
                session.didCommit(candidate)
                session.endComposition()
                #expect(count(candidate.text, in: engine) == times)
                #expect(session.predictions(for: "よろしくおね").contains { $0.text == candidate.text } == (times == 2))
            }
        }
    }

    @Test("すぐに消した語句は学ばないが，前に学んだ分は残る．最後の学習を取り消しても，学んでいない分をやめるだけ")
    func erased() throws {
        try withEngine { engine in
            let session = engine.makeSession()
            let text = try commit(Self.plain, in: session)
            session.settleLastPhrase(erased: true)
            #expect(count(text, in: engine) == 0)
            try commit(Self.plain, in: session)
            #expect(count(text, in: engine) == 1)
            try commit(Self.plain, in: session)
            session.settleLastPhrase(erased: true)
            #expect(count(text, in: engine) == 1)
            try commit(Self.plain, in: session)
            #expect(session.forgetLastCommit())
            #expect(count(text, in: engine) == 1)
        }
    }

    @Test("学習を一時停止しているあいだに確定した語句は，次の入力の前に再開しても学ばない．1 回目の確定にも数えない")
    func paused() throws {
        try withEngine { engine in
            var settings = DefaultSettings.settings
            let session = engine.makeSession()
            for reading in [Self.plain, Self.mistyped] {
                settings.learningPaused = true
                engine.apply(settings)
                let text = try commit(reading, in: session)
                settings.learningPaused = false
                engine.apply(settings)
                session.settleLastPhrase(erased: false)
                #expect(count(text, in: engine) == 0)
            }
            let text = try commit(Self.mistyped, in: session)
            #expect(count(text, in: engine) == 0)
        }
    }

    @Test("学習を消すと，1 回目の確定も忘れる")
    func resets() throws {
        try withEngine { engine in
            let session = engine.makeSession()
            let text = try commit(Self.mistyped, in: session)
            engine.flushLearning()
            engine.resetLearning()
            try commit(Self.mistyped, in: session)
            #expect(count(text, in: engine) == 0)
        }
    }
}
