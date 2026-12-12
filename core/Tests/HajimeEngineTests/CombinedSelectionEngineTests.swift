import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import HajimeTestSupport
import Testing

private let environment = ProcessInfo.processInfo.environment
private let hasModels = environment["HAJIME_ZENZAI_MODEL"] != nil && environment["HAJIME_JINEN_MODEL"] != nil
    && environment["HAJIME_BUNDLED_DICTIONARY"] != nil

/// 合議で，2 つのモデル・言語モデルの表・探索の点数を足して選ぶ(CombinedSelection)．本物のモデルが要るので，
/// 環境変数 HAJIME_ZENZAI_MODEL・HAJIME_JINEN_MODEL・HAJIME_BUNDLED_DICTIONARY があるときだけ動かす(make test-zenzai)
@Suite("合議で点数を足して選ぶ(本物のモデル)")
@MainActor
struct CombinedSelectionEngineTests {
    private let reading = "ようせいをうたっていた"
    private let context = "入学案内に経営者２世の"

    /// 文の終わりの 1 項目だけを持つ言語モデルの表(どの文字にも同じ点が付く)
    private func flatLanguageModel() throws -> CharacterNGramModel {
        try LanguageModelTableWriter.model(["$": -2])
    }

    /// 文字を 1 つだけ持つ探索の表(どの候補にもほぼ同じ点が付く．探索の中で点を足す変換を使える状態にするため)
    private func searchModel() throws -> SearchLanguageModel {
        let values = [FingerprintTableWriter.key("の"): -5.0]
        return try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: values, total: 100_000)))
    }

    private func makeEngine(tables: Bool = true) throws -> AzooKeyConverterEngine {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-selection-\(UUID().uuidString)")
        let zenzai = try ZenzaiModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_ZENZAI_MODEL"])))
        let jinen = try JinenModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_JINEN_MODEL"])))
        let dictionary = URL(fileURLWithPath: try #require(environment["HAJIME_BUNDLED_DICTIONARY"]), isDirectory: true)
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "selection", zenzai: zenzai, jinen: jinen,
                                                dictionaryDirectory: dictionary, languageModel: tables ? flatLanguageModel() : nil,
                                                searchModel: tables ? searchModel() : nil)
        // 合議の動きを確かめるので，大きさを決めておく(「自動」だと，GPU の無い CI では使わないに決まる)
        var settings = DefaultSettings.settings
        settings.jinenModel = .small
        engine.apply(settings)
        // 採点の時間で結果を変えない(遅い環境では点数を足して選ばず，採点するトークンの数も減るので，評価の道具と同じく時間による切り替えをやめる)
        engine.waitsForModels = true
        engine.fixedCandidateTreeTokenLimit = DefaultSettings.candidateTreeTokenLimit
        return engine
    }

    private func whole(_ session: any KanaKanjiConverting) -> [String] {
        session.candidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text)
    }

    private func report(_ session: any CandidateFusing) -> [CombinedSelectionReport] {
        (session as? any CombinedSelectionReporting)?.combinedSelectionReport(for: reading) ?? []
    }

    @Test("今の第 1 候補・別のモデルの候補・言語モデルを使わない変換の候補を採点し，足した点数の順に先頭へ並べる", .enabled(if: hasModels))
    func ranksBySum() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        session.setLeftContext(context)
        let before = try #require(whole(session).first)
        session.prepareFusion(for: reading)
        let scores = report(session)
        // 今の第 1 候補を先に採点する．言語モデルを使わない変換の候補も入る
        #expect(scores.first?.text == before)
        #expect(scores.count >= 2)
        #expect(scores.contains { $0.search != nil })
        // 2 つのモデル(Zenzai と jinen)の点数が付く
        #expect(scores.first?.models.count == 2)
        #expect(scores.first?.models.allSatisfy { $0 != nil } == true)
        // 並びは，決めた重みで足した点数の順
        let entries = scores.map { CombinedSelection.Entry(models: $0.models, table: $0.table, search: $0.search) }
        let weights = DefaultSettings.combinedSelectionWeights
        #expect(CombinedSelection.totals(entries, weights: weights) == scores.map(\.total))
        let ranking = session.fusionRanking(for: reading).map(\.text)
        #expect(ranking == CombinedSelection.order(entries, weights: weights).map { scores[$0].text })
        #expect(ranking.contains(before))
        // 変換の候補の先頭に，その順で入る
        #expect(Array(whole(session).prefix(ranking.count)) == ranking)
        session.endComposition()
    }

    @Test("第 1 候補を替えないよう頼まれたら，今の第 1 候補を先頭に残し，残りを足した点数の順に並べる", .enabled(if: hasModels))
    func keepsFirstCandidate() throws {
        let engine = try makeEngine()
        let free = engine.makeSession()
        free.setLeftContext(context)
        let before = try #require(whole(free).first)
        free.prepareFusion(for: reading)
        let ranking = free.fusionRanking(for: reading).map(\.text)
        free.endComposition()

        let session = engine.makeSession()
        session.setLeftContext(context)
        session.prepareFusion(for: reading, keepingFirst: true)
        let kept = session.fusionRanking(for: reading).map(\.text)
        #expect(kept == [before] + ranking.filter { $0 != before })
        #expect(whole(session).first == before)
        session.endComposition()
    }

    @Test("打鍵の合間に 1 歩ずつ進めても，一度に求めたのと同じ並びになる", .enabled(if: hasModels))
    func stepwiseMatchesBlocking() throws {
        let engine = try makeEngine()
        let blocking = engine.makeSession()
        blocking.setLeftContext(context)
        blocking.prepareFusion(for: reading)
        let expected = blocking.fusionRanking(for: reading).map(\.text)
        blocking.endComposition()

        let session = engine.makeSession()
        session.setLeftContext(context)
        var steps = 0
        while !session.advanceFusion(for: reading), steps < 500 { steps += 1 }
        #expect(session.hasFusion(for: reading))
        // 候補を集める・検証木・候補ごとの採点・並べる，に分けて進む
        #expect(steps >= expected.count + 3)
        #expect(session.fusionRanking(for: reading).map(\.text) == expected)
        session.endComposition()
    }

    @Test("モデルの重みを 1 つにすると，メインのモデルだけで採点して並べる(モデルの数は重みで替えられる)", .enabled(if: hasModels))
    func singleModelWeights() throws {
        let engine = try makeEngine()
        let defaults = DefaultSettings.combinedSelectionWeights
        let weights = CombinedSelection.Weights(models: Array(defaults.models.prefix(1)), table: defaults.table, search: defaults.search,
                                                missing: defaults.missing)
        engine.combinedSelectionWeights = weights
        let session = engine.makeSession()
        session.setLeftContext(context)
        let before = try #require(whole(session).first)
        session.prepareFusion(for: reading)
        let scores = report(session)
        #expect(scores.first?.text == before)
        #expect(scores.count >= 2)
        #expect(scores.allSatisfy { $0.models.count == 1 })
        let entries = scores.map { CombinedSelection.Entry(models: $0.models, table: $0.table, search: $0.search) }
        let ranking = session.fusionRanking(for: reading).map(\.text)
        #expect(!ranking.isEmpty)
        #expect(ranking == CombinedSelection.order(entries, weights: weights).map { scores[$0].text })
        session.endComposition()
    }

    @Test("採点が遅い環境では点数を足して選ばず，今までの合議で決める(並びは空)", .enabled(if: hasModels))
    func fallsBackWhenScoringIsSlow() throws {
        let engine = try makeEngine()
        engine.waitsForModels = false
        engine.fixedCandidateTreeTokenLimit = nil
        // 採点 1 回が，遅い環境とみなす時間より長くかかったことにする(最初の 1 回は読み込みを含むので数えられない)
        for _ in 0..<3 { engine.recordScoringCallCost(.seconds(1)) }
        #expect(engine.prefersPrecomputedScores)
        let session = engine.makeSession()
        session.setLeftContext(context)
        var steps = 0
        while !session.advanceFusion(for: reading), steps < 500 { steps += 1 }
        #expect(session.hasFusion(for: reading))
        #expect(session.fusionRanking(for: reading).isEmpty)
        #expect(report(session).isEmpty)
        session.endComposition()
    }

    @Test("言語モデルの表と探索の表が無いか，切り替えで止めたときは，今までの合議で決める(並びは空)", .enabled(if: hasModels))
    func fallsBackWithoutTables() throws {
        let plain = try makeEngine(tables: false)
        let session = plain.makeSession()
        session.setLeftContext(context)
        session.prepareFusion(for: reading)
        #expect(session.hasFusion(for: reading))
        #expect(session.fusionRanking(for: reading).isEmpty)
        #expect(report(session).isEmpty)
        session.endComposition()

        let engine = try makeEngine()
        engine.usesCombinedSelection = false
        let stopped = engine.makeSession()
        stopped.setLeftContext(context)
        stopped.prepareFusion(for: reading)
        #expect(stopped.hasFusion(for: reading))
        #expect(stopped.fusionRanking(for: reading).isEmpty)
        stopped.endComposition()
    }
}
