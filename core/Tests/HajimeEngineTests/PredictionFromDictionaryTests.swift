import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import Testing

/// 確定の履歴が無くても，辞書の語を読みの前方一致で予測する．同梱の辞書が要るので，環境変数 HAJIME_BUNDLED_DICTIONARY があるときだけ動かす(make test-zenzai)
@Suite("辞書からの予測", .serialized, .enabled(if: ProcessInfo.processInfo.environment["HAJIME_BUNDLED_DICTIONARY"] != nil))
@MainActor
struct PredictionFromDictionaryTests {
    private static let engine: AzooKeyConverterEngine? = {
        guard let path = ProcessInfo.processInfo.environment["HAJIME_BUNDLED_DICTIONARY"] else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-prediction-\(UUID().uuidString)")
        return try? AzooKeyConverterEngine(memoryDirectory: directory, versionString: "prediction-tests", dictionaryDirectory: URL(fileURLWithPath: path, isDirectory: true))
    }()

    private func session() throws -> any KanaKanjiConverting {
        let engine = try #require(Self.engine)
        engine.waitForReadingIndex()
        return engine.makeSession()
    }

    @Test("履歴が無くても，打ちかけの熟語を辞書から予測する")
    func predictsFromDictionary() throws {
        let predictions = try session().predictions(for: "しゅんかしゅ")
        #expect(predictions.contains { $0.text == "春夏秋冬" && $0.reading == "しゅんかしゅうとう" && $0.readingCount == 6 })
        #expect(predictions.count <= DefaultSettings.suggestionCount)
    }

    @Test("文の途中でも，文の前の部分はそのままに，打ちかけの語を予測する")
    func keepsPrecedingText() throws {
        let predictions = try session().predictions(for: "きょうはしゅんかしゅ")
        #expect(predictions.contains { $0.text.hasSuffix("春夏秋冬") && $0.readingCount == 10 })
    }

    @Test("索引からの予測を止めると，エンジンの予測だけにする")
    func canDisableIndex() throws {
        let engine = try #require(Self.engine)
        engine.waitForReadingIndex()
        var tuning = engine.predictionTuning
        defer { engine.predictionTuning = tuning }
        tuning.usesIndex = false
        engine.predictionTuning = tuning
        let predictions = engine.makeSession().predictions(for: "しゅんかしゅ")
        #expect(!predictions.contains { $0.text == "春夏秋冬" })
    }
}
