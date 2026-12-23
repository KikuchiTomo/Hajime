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
        let dictionary = URL(fileURLWithPath: path, isDirectory: true)
        // アプリと同じく，辞書と一緒に作った索引のファイルを渡す(本文を 1 つのファイルにまとめた辞書からは，索引を作れない)
        return try? AzooKeyConverterEngine(memoryDirectory: directory, versionString: "prediction-tests", dictionaryDirectory: dictionary,
                                           readingIndexFile: dictionary.appendingPathComponent(DefaultSettings.readingIndexFileName))
    }()

    private func session() throws -> any KanaKanjiConverting {
        let engine = try #require(Self.engine)
        engine.waitForReadingIndex()
        #expect((engine.readingIndexSummary?.words ?? 0) > 0)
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
        let original = engine.predictionTuning
        defer { engine.predictionTuning = original }
        func predictions(usesIndex: Bool, for reading: String) -> Set<String> {
            var tuning = original
            tuning.usesIndex = usesIndex
            engine.predictionTuning = tuning
            return Set(engine.makeSession().predictions(for: reading).map(\.text))
        }
        // 同じ語がエンジンの予測にもあることがあり，どの語が索引だけから出るかは辞書で変わる．どれかの読みで，索引を止めると減ることを見る
        let readings = ["しゅんかしゅ", "ちょうじゅうろ", "ぱそこんきょ", "でんしじ", "こくりつこ", "しんかんせ", "すまーとふ", "けいざいさん"]
        #expect(readings.contains { !predictions(usesIndex: true, for: $0).subtracting(predictions(usesIndex: false, for: $0)).isEmpty })
    }
}
