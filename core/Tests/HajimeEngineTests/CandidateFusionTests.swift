import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import HajimeTestSupport
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private let environment = ProcessInfo.processInfo.environment
private let hasModels = environment["HAJIME_ZENZAI_MODEL"] != nil && environment["HAJIME_JINEN_MODEL"] != nil
    && environment["HAJIME_BUNDLED_DICTIONARY"] != nil

/// 別のモデル(jinen)との合議(ADR 0016 の案 2)．本物のモデルが要るものは，環境変数 HAJIME_ZENZAI_MODEL・HAJIME_JINEN_MODEL・
/// HAJIME_BUNDLED_DICTIONARY があるときだけ動かす(make test-zenzai)．HAJIME_FAST_JINEN_MODEL(xsmall)は「自動」の判定にだけ使い，無くてもよい
@Suite("別のモデルとの合議", .serialized)
@MainActor
struct CandidateFusionTests {
    @Test("読みにそろえるとき，読みにある全角の記号に当たる半角の記号を全角に戻した表記も試す")
    func alignmentAttempts() {
        #expect(AzooKeyConverterSession.alignmentAttempts("性意識(", reading: "せいいしき（") == ["性意識(", "性意識（"])
        #expect(AzooKeyConverterSession.alignmentAttempts("何?", reading: "なに？") == ["何?", "何？"])
        // 読みに全角の記号が無ければ，そのままの表記だけ
        #expect(AzooKeyConverterSession.alignmentAttempts("3人", reading: "さんにん") == ["3人"])
    }

    /// ファイルを読まずに作った Jinen モデル(大きさの選び方だけを確かめる)
    private func engine(models: [JinenModel.Variant], choice: JinenModelChoice) throws -> AzooKeyConverterEngine {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-jinen-\(UUID().uuidString)")
        let model = { (variant: JinenModel.Variant) in
            models.contains(variant) ? JinenModel(url: directory.appendingPathComponent(variant.fileName), variant: variant) : nil
        }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "jinen", jinen: model(.small), fastJinen: model(.xsmall))
        var settings = DefaultSettings.settings
        settings.jinenModel = choice
        engine.apply(settings)
        return engine
    }

    @Test("設定で選んだ大きさの jinen を使い，そのモデルが無ければもう一方を使う．使わない設定と，自動でまだ測っていないときは使わない")
    func resolvesJinenVariant() throws {
        #expect(try engine(models: [.small, .xsmall], choice: .small).resolvedJinenVariant == .small)
        #expect(try engine(models: [.small, .xsmall], choice: .xsmall).resolvedJinenVariant == .xsmall)
        #expect(try engine(models: [.xsmall], choice: .small).resolvedJinenVariant == .xsmall)
        #expect(try engine(models: [.small, .xsmall], choice: .off).resolvedJinenVariant == nil)
        let automatic = try engine(models: [.small, .xsmall], choice: .automatic)
        #expect(automatic.automaticJinenModel == nil)
        #expect(automatic.resolvedJinenVariant == nil)
        #expect(try engine(models: [], choice: .small).resolvedJinenVariant == nil)
    }

    @Test("自動は，合議の 1 歩の p95 が Zenzai だけの 1 歩の p95 ＋ 目安以下ならその大きさにする")
    func automaticStepRule() {
        let margin = DefaultSettings.jinenAutomaticStepMargin
        #expect(AzooKeyConverterEngine.acceptsJinenStep(0.020 + margin, zenzaiStep: 0.020))
        #expect(!AzooKeyConverterEngine.acceptsJinenStep(0.021 + margin, zenzaiStep: 0.020))
        #expect(AzooKeyConverterEngine.p95Seconds((1...20).map { .milliseconds($0) }) == 0.020)
        #expect(AzooKeyConverterEngine.p95Seconds([]) == 0)
    }

    @Test("自動は，起動や Space では測らず，打鍵の合間の 1 歩ずつ測って small・xsmall・使わないを決める", .enabled(if: hasModels))
    func decidesAutomaticVariant() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-fusion-\(UUID().uuidString)")
        let zenzai = try ZenzaiModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_ZENZAI_MODEL"])))
        let jinen = try JinenModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_JINEN_MODEL"])))
        // xsmall は HAJIME_FAST_JINEN_MODEL があれば読む．無ければファイルの無いものを置く(small が遅ければ使わないに決まる)
        let fast = try environment["HAJIME_FAST_JINEN_MODEL"].map { try JinenModel.verified(at: URL(fileURLWithPath: $0), variant: .xsmall) }
            ?? JinenModel(url: directory.appendingPathComponent(JinenModel.Variant.xsmall.fileName), variant: .xsmall)
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "fusion", zenzai: zenzai, jinen: jinen, fastJinen: fast)
        engine.warmUp()
        #expect(engine.automaticJinenModel == nil)
        let session = engine.makeSession()
        session.prepareFusion(for: "しらぬい")
        #expect(engine.automaticJinenModel == nil)
        #expect(!session.hasFusion(for: "しらぬい"))
        var steps = 0
        while engine.automaticJinenModel == nil, steps < 10_000 {
            _ = session.advanceFusion(for: "しらぬい")
            steps += 1
        }
        let decided = try #require(engine.automaticJinenModel)
        // Windows の PC などで，測った 1 歩の p95(ms)と決めた結果を確かめるために出す(入力内容は含まない)
        let times = try #require(engine.automaticJinenStepTimes)
        let fusion = times.fusion.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\(String(format: "%.1f", $0.value * 1000))" }
        print("HAJIME_AUTOMATIC_JINEN \(decided.rawValue) zenzai=\(String(format: "%.1f", times.zenzai * 1000)) \(fusion.joined(separator: " ")) steps=\(steps)")
        switch decided {
        case .small: #expect(engine.resolvedJinenVariant == .small)
        case .xsmall: #expect(engine.resolvedJinenVariant == .xsmall)
        case .off, .automatic: #expect(engine.resolvedJinenVariant == nil)
        }
        // 決めたあとの打鍵の合間の歩は，合議に使う
        if decided != .off {
            while !session.advanceFusion(for: "しらぬい") {}
            #expect(session.hasFusion(for: "しらぬい"))
        }
        session.endComposition()
    }

    private func makeEngine() throws -> AzooKeyConverterEngine {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-fusion-\(UUID().uuidString)")
        let zenzai = try ZenzaiModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_ZENZAI_MODEL"])))
        let jinen = try JinenModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_JINEN_MODEL"])))
        let dictionary = URL(fileURLWithPath: try #require(environment["HAJIME_BUNDLED_DICTIONARY"]), isDirectory: true)
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "fusion", zenzai: zenzai, jinen: jinen, dictionaryDirectory: dictionary)
        // 合議の動きを確かめるので，大きさを決めておく(「自動」だと，GPU の無い CI では使わないに決まる)
        var settings = DefaultSettings.settings
        settings.jinenModel = .small
        engine.apply(settings)
        return engine
    }

    @Test("読みを辞書の語で作れる表記だけを読みにそろえる", .enabled(if: hasModels))
    func alignsOnlyMatchingText() throws {
        let engine = try makeEngine()
        #expect(engine.alignedText("養成を謳っていた", reading: "ようせいをうたっていた") == "養成を謳っていた")
        #expect(engine.alignedText("東京", reading: "あおき") == nil)
    }

    @Test("jinen の候補を読みにそろえ，2 つのモデルの点数で上回れば第 1 候補にする", .enabled(if: hasModels))
    func fusionReplacesFirstCandidate() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        session.setLeftContext("入学案内に経営者２世の")
        let reading = "ようせいをうたっていた"
        session.prepareFusion(for: reading)
        #expect(session.hasFusion(for: reading))
        #expect(session.candidates(for: reading).first { $0.readingCount == reading.count }?.text == "養成を謳っていた")
        session.endComposition()
    }

    @Test("第 1 候補を替えないよう頼まれたら，上回った jinen の候補を 2 番目に置く", .enabled(if: hasModels))
    func fusionKeepsFirstCandidate() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        session.setLeftContext("入学案内に経営者２世の")
        let reading = "ようせいをうたっていた"
        let before = try #require(session.candidates(for: reading).first { $0.readingCount == reading.count }).text
        session.prepareFusion(for: reading, keepingFirst: true)
        let whole = session.candidates(for: reading).filter { $0.readingCount == reading.count }
        #expect(whole.prefix(2).map(\.text) == [before, "養成を謳っていた"])
        guard case .differs(_, _, let adopted, _)? = session.fusionOutcome(for: reading) else {
            Issue.record("別のモデルの表記が違ったという結果にならなかった")
            return
        }
        #expect(!adopted)
        session.endComposition()
    }

    @Test("合議の結果は，左の文脈が変わったら捨てる", .enabled(if: hasModels))
    func fusionIsDroppedWhenContextChanges() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        session.prepareFusion(for: "しらぬい")
        #expect(session.hasFusion(for: "しらぬい"))
        session.setLeftContext("今日は")
        #expect(!session.hasFusion(for: "しらぬい"))
        session.endComposition()
    }

    @Test("出力の見込みを渡しても，jinen の変換の出力は変わらない(見込みが合う文・一部だけ違う文・まったく違う文)", .enabled(if: hasModels),
          arguments: [("きょうはいいてんきですね", ["今日はいい天気ですね", "今日は良い天気ですね", "京は言い転機ですね", "あ", ""]),
                      ("いとうさんはらいげつからかいはつちーむにいどうします。", ["伊藤さんは来月から開発チームに移動します。", "伊藤さんは来月から開発チームに異動します。"])])
    func draftKeepsOutput(reading: String, drafts: [String]) throws {
        let model = try JinenModel.verified(at: URL(fileURLWithPath: try #require(environment["HAJIME_JINEN_MODEL"])))
        func converted(draft: String?) throws -> (text: String, steps: Int) {
            let jinen = try ExperimentalJinen(modelURL: model.url)
            var progress = try #require(jinen.beginConversion(reading: reading, leftContext: "", draft: draft))
            var steps = 0
            while progress.state == .running {
                jinen.advance(&progress)
                steps += 1
            }
            guard case .finished(let conversion?) = progress.state else { return ("", steps) }
            return (conversion.text, steps)
        }
        let plain = try converted(draft: nil)
        #expect(!plain.text.isEmpty)
        for draft in drafts { #expect(try converted(draft: draft).text == plain.text) }
        // 出力そのものを見込みに渡すと，プロンプトの評価のあと 1 回の推論で終わる
        #expect(try converted(draft: plain.text).steps <= 2)
    }

    @Test("使わない設定にしたら，読み込んだ Jinen モデルとコンテキストを解放する．戻せば読み直し，合議を始め直す", .enabled(if: hasModels))
    func releasesJinenWhenTurnedOff() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        let reading = "しらぬい"
        // 合議の途中(jinen で 1 トークン出したところ)で設定を替える
        _ = session.advanceFusion(for: reading)
        _ = session.advanceFusion(for: reading)
        weak var loaded = engine.jinen
        #expect(engine.loadedJinenVariant == .small)
        var settings = DefaultSettings.settings
        settings.jinenModel = .off
        engine.apply(settings)
        #expect(engine.loadedJinenVariant == nil)
        #expect(loaded == nil)
        #expect(session.advanceFusion(for: reading))
        #expect(!session.hasFusion(for: reading))
        settings.jinenModel = .small
        engine.apply(settings)
        session.prepareFusion(for: reading)
        #expect(engine.loadedJinenVariant == .small)
        #expect(session.hasFusion(for: reading))
        session.endComposition()
    }

    @Test("合議の結果の種類を取り出せる．求める前は nil で，1 歩ずつ進めても一度に求めても同じ種類になる", .enabled(if: hasModels),
          arguments: ["しらぬい", "きしゃのきしゃがきしゃできしゃした", "いとうさんはらいげつからかいはつちーむにいどうします。", "きょうはいいてんきですね"])
    func fusionOutcome(reading: String) throws {
        let engine = try makeEngine()
        let atOnce = engine.makeSession()
        #expect(atOnce.fusionOutcome(for: reading) == nil)
        atOnce.prepareFusion(for: reading)
        let outcome = try #require(atOnce.fusionOutcome(for: reading))
        if case .differs(let challenger, let current, let adopted, _) = outcome {
            // 読みにそろえた候補の語の並びは読み全体を覆う
            #expect(challenger.words.reduce(0) { $0 + $1.readingCount } == reading.count)
            #expect(challenger.text != current.text)
            // 第 1 候補にしたかは，候補の並びと合う
            let first = atOnce.candidates(for: reading).first { $0.readingCount == reading.count }
            #expect(first?.text == (adopted ? challenger.text : current.text))
        }
        let stepwise = engine.makeSession()
        while !stepwise.advanceFusion(for: reading) { #expect(stepwise.fusionOutcome(for: reading) == nil) }
        let stepped = try #require(stepwise.fusionOutcome(for: reading))
        switch (outcome, stepped) {
        case (.agreed, .agreed), (.unaligned, .unaligned), (.failed, .failed): break
        case (.differs(let a, _, let adoptedA, _), .differs(let b, _, let adoptedB, _)):
            #expect(a.text == b.text)
            #expect(adoptedA == adoptedB)
        default: Issue.record("1 歩ずつ進めたときと，一度に求めたときで合議の結果の種類が違う")
        }
        atOnce.endComposition()
        stepwise.endComposition()
    }

    @Test("打鍵の合間に 1 歩ずつ進めても，一度に求めたのと同じ結果になる", .enabled(if: hasModels))
    func stepwiseMatchesAtOnce() throws {
        let engine = try makeEngine()
        let reading = "しらぬい"
        let atOnce = engine.makeSession()
        atOnce.prepareFusion(for: reading)
        let stepwise = engine.makeSession()
        var steps = 0
        while !stepwise.advanceFusion(for: reading) { steps += 1 }
        #expect(steps > 1)
        #expect(stepwise.candidates(for: reading).map(\.text) == atOnce.candidates(for: reading).map(\.text))
        atOnce.endComposition()
        stepwise.endComposition()
    }
}
