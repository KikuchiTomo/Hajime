import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 変換器が学習した語句の一覧と，1 つずつの削除．変換器が書き出したファイルの形を読むので，本物の変換器で確かめる
@MainActor
@Suite("学習した語句の一覧", .serialized)
struct LearnedPhrasesTests {
    private func makeEngine(_ directory: URL) throws -> AzooKeyConverterEngine {
        try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "test")
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learned-\(UUID().uuidString)")
    }

    /// reading を変換し，text の候補を確定する
    private func commit(_ text: String, for reading: String, in engine: AzooKeyConverterEngine) throws {
        let session = engine.makeSession()
        let candidate = try #require(session.candidates(for: reading).first { $0.text == text && $0.readingCount == reading.count })
        session.didCommit(candidate)
        session.endComposition()
    }

    @Test("確定した語句が，読み・表記・回数の一覧に出る．何も学んでいなければ空")
    func lists() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try makeEngine(directory)
        #expect(engine.learnedPhrases().isEmpty)
        try commit("貴社", for: "きしゃ", in: engine)
        try commit("貴社", for: "きしゃ", in: engine)
        try commit("会議", for: "かいぎ", in: engine)
        let phrases = engine.learnedPhrases()
        let first = try #require(phrases.first { $0.text == "貴社" })
        #expect(first.reading == "きしゃ")
        #expect(first.count >= 2)
        #expect(first.lastDay == Int(Date().timeIntervalSince1970) / 86_400)
        #expect(phrases.contains { $0.reading == "かいぎ" && $0.text == "会議" })
        // ファイルから読むので，起動し直しても同じ
        #expect(Set(try makeEngine(directory).learnedPhrases().map(\.text)) == Set(phrases.map(\.text)))
    }

    @Test("選んだ語句だけが消え，ほかは残る．学習を読むだけ・無効にしていても消せる", arguments: [LearningMode.enabled, .readOnly, .disabled])
    func forgets(learning: LearningMode) throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try makeEngine(directory)
        try commit("貴社", for: "きしゃ", in: engine)
        try commit("会議", for: "かいぎ", in: engine)
        engine.flushLearning()
        var settings = DefaultSettings.settings
        settings.learning = learning
        engine.apply(settings)
        engine.forget(engine.learnedPhrases().filter { $0.text == "貴社" })
        let left = engine.learnedPhrases()
        #expect(!left.contains { $0.text == "貴社" })
        #expect(left.contains { $0.text == "会議" })
    }

    @Test("同じ表記でも，読みの違う語句は残る(人気の「にんき」と「ひとけ」)")
    func keepsOtherReadings() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try makeEngine(directory)
        try commit("人気", for: "にんき", in: engine)
        try commit("人気", for: "ひとけ", in: engine)
        engine.flushLearning()
        engine.forget(engine.learnedPhrases().filter { $0.reading == "にんき" })
        let left = engine.learnedPhrases().filter { $0.text == "人気" }
        #expect(left.map(\.reading) == ["ひとけ"])
    }

    @Test("途中で切れたファイルや，形の違うファイルでは，落ちずに読めたところまで返す")
    func brokenFiles() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try makeEngine(directory)
        for (text, reading) in [("貴社", "きしゃ"), ("会議", "かいぎ"), ("今日", "きょう")] { try commit(text, for: reading, in: engine) }
        engine.flushLearning()
        for name in ["memory.memorymetadata", "memory0.loudstxt3"] {
            let url = directory.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            for length in 0..<data.count {
                try data.prefix(length).write(to: url)
                _ = LearnedMemoryFile(directory: directory).entries()
            }
            try Data(repeating: 0xFF, count: 64).write(to: url)
            _ = LearnedMemoryFile(directory: directory).entries()
            try data.write(to: url)
        }
        #expect(LearnedMemoryFile(directory: directory).entries().contains { $0.text == "貴社" })
    }
}
