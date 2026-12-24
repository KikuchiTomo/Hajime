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

    @Test("「AI の使用」で使用しないを選ぶと，モデルがあっても，どちらのモデルも使わない．モデルの状態は「使わない」になる")
    func stopsUsingModels() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-usage-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "usage",
                                                zenzai: ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf")),
                                                jinen: JinenModel(url: directory.appendingPathComponent("jinen.gguf"), variant: .small))
        var settings = DefaultSettings.settings
        #expect(settings.aiUsage == .automatic)
        for (usage, isUsed) in [(AIUsage.automatic, true), (.never, false), (.always, true)] {
            settings.aiUsage = usage
            engine.apply(settings)
            #expect(engine.usesZenzai == isUsed)
            #expect((engine.resolvedJinenVariant != nil) == isUsed)
            #expect((engine.modelStatuses.main == .unused) == !isUsed && (engine.modelStatuses.second == .unused) == !isUsed)
        }
    }

    @Test("設定で選んだ大きさの jinen を使い，そのモデルが無ければもう一方を使う．自動は，速さを測らずに small にする")
    func resolvesJinenVariant() throws {
        #expect(try engine(models: [.small, .xsmall], choice: .small).resolvedJinenVariant == .small)
        #expect(try engine(models: [.small, .xsmall], choice: .xsmall).resolvedJinenVariant == .xsmall)
        #expect(try engine(models: [.xsmall], choice: .small).resolvedJinenVariant == .xsmall)
        #expect(try engine(models: [.small, .xsmall], choice: .off).resolvedJinenVariant == nil)
        let automatic = try engine(models: [.small, .xsmall], choice: .automatic)
        #expect(automatic.resolvedJinenVariant == .small)
        #expect(try engine(models: [.xsmall], choice: .automatic).resolvedJinenVariant == .xsmall)
        #expect(try engine(models: [], choice: .small).resolvedJinenVariant == nil)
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
            let jinen = try JinenConversionModel(url: model.url)
            var progress = try #require(jinen.beginConversion(reading: reading, leftContext: "", draft: draft))
            var steps = 0
            while progress.state == .running {
                jinen.advance(&progress)
                steps += 1
            }
            guard case .finished(let text?) = progress.state else { return ("", steps) }
            return (text, steps)
        }
        let plain = try converted(draft: nil)
        #expect(!plain.text.isEmpty)
        for draft in drafts { #expect(try converted(draft: draft).text == plain.text) }
        // 出力そのものを見込みに渡すと，プロンプトの評価のあと 1 回の推論で終わる
        #expect(try converted(draft: plain.text).steps <= 2)
    }

    @Test("Zenzai が遅い環境では，打っている読みの Zenzai の変換が終わる前に Space を押しても待たず，見えている変換で答える．終わったら Zenzai の変換になる",
          .enabled(if: hasModels))
    func answersWithShownConversionWhileZenzaiRuns() async throws {
        let engine = try makeEngine()
        let reading = "いとうさんはらいげつからかいはつちーむにいどうします。"
        let plain = engine.makeSession()
        let expected = try #require(plain.candidates(for: reading).first).text
        plain.endComposition()
        // 変換 1 回が，打っているあいだに使ってよい時間より長くかかったことにする
        for _ in 0..<5 { engine.recordZenzaiCost(.seconds(1)) }
        let session = engine.makeSession()
        session.setTyping(true)
        session.setDeferring(true)
        _ = session.candidates(for: reading)
        session.setDeferring(false)
        session.setTyping(false)
        let clock = ContinuousClock()
        var shown: [HajimeDomain.Candidate] = []
        let time = clock.measure { shown = session.candidates(for: reading) }
        #expect(shown.first?.readingCount == reading.count)
        print("HAJIME_SHOWN_ANSWER \(time)")
        while !session.prefetchCandidates(for: reading) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.candidates(for: reading).first?.text == expected)
        session.endComposition()
    }

    @Test("使わない設定にしたら，読み込んだ Jinen モデルとコンテキストを解放する．戻せば読み直し，合議を始め直す", .enabled(if: hasModels))
    func releasesJinenWhenTurnedOff() throws {
        let engine = try makeEngine()
        let session = engine.makeSession()
        let reading = "しらぬい"
        // 合議の途中(jinen で 1 トークン出したところ)で設定を替える
        _ = session.advanceFusion(for: reading)
        _ = session.advanceFusion(for: reading)
        weak var loaded = engine.otherModel
        #expect(engine.otherModelSlot.loadedName == "small")
        var settings = DefaultSettings.settings
        settings.jinenModel = .off
        engine.apply(settings)
        #expect(engine.otherModelSlot.loadedName == nil)
        #expect(loaded == nil)
        #expect(session.advanceFusion(for: reading))
        #expect(!session.hasFusion(for: reading))
        settings.jinenModel = .small
        engine.apply(settings)
        session.prepareFusion(for: reading)
        #expect(engine.otherModelSlot.loadedName == "small")
        #expect(session.hasFusion(for: reading))
        session.endComposition()
    }

    @Test("合議から時間がたっていれば Jinen モデルを手放し，使ったばかりなら手放さない．手放しても合議の結果は同じ", .enabled(if: hasModels))
    func releasesIdleJinen() throws {
        let engine = try makeEngine()
        let reading = "いとうさんはらいげつからかいはつちーむにいどうします。"
        #expect(!engine.releaseIdleOtherModel(after: .zero))
        let session = engine.makeSession()
        session.prepareFusion(for: reading)
        let before = session.candidates(for: reading).map(\.text)
        session.endComposition()
        #expect(engine.otherModelSlot.loadedName == "small")
        #expect(!engine.releaseIdleOtherModel(after: .seconds(3600)))
        #expect(engine.otherModelSlot.loadedName == "small")
        #expect(engine.releaseIdleOtherModel(after: .zero))
        #expect(engine.otherModelSlot.loadedName == nil)
        let again = engine.makeSession()
        again.prepareFusion(for: reading)
        #expect(engine.otherModelSlot.loadedName == "small")
        #expect(again.candidates(for: reading).map(\.text) == before)
        again.endComposition()
    }

    @Test("合議の結果の種類を取り出せる．求める前は nil で，1 歩ずつ進めても一度に求めても同じ種類になる", .enabled(if: hasModels),
          arguments: ["しらぬい", "きしゃのきしゃがきしゃできしゃした", "いとうさんはらいげつからかいはつちーむにいどうします。", "きょうはいいてんきですね"])
    func fusionOutcome(reading: String) throws {
        // 2 つの求め方が同じ engine を順に使うと，先の合議の結果が後の変換に効き，同じ状態から比べたことにならない．
        // どちらも新しい engine で，モデルの準備(最初の変換)が終わってから求める
        let engine = try makeEngine()
        engine.warmUp()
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
        let steppedEngine = try makeEngine()
        steppedEngine.warmUp()
        let stepwise = steppedEngine.makeSession()
        while !stepwise.advanceFusion(for: reading) { #expect(stepwise.fusionOutcome(for: reading) == nil) }
        let stepped = try #require(stepwise.fusionOutcome(for: reading))
        switch (outcome, stepped) {
        case (.agreed, .agreed), (.unaligned, .unaligned), (.failed, .failed): break
        case (.differs(let a, _, let adoptedA, _), .differs(let b, _, let adoptedB, _)):
            #expect(a.text == b.text, "\(diagnosis(engine: engine, steppedEngine: steppedEngine, reading: reading, atOnce: outcome, stepped: stepped))")
            #expect(adoptedA == adoptedB, "\(diagnosis(engine: engine, steppedEngine: steppedEngine, reading: reading, atOnce: outcome, stepped: stepped))")
        default:
            Issue.record("1 歩ずつ進めたときと，一度に求めたときで合議の結果の種類が違う\n\(diagnosis(engine: engine, steppedEngine: steppedEngine, reading: reading, atOnce: outcome, stepped: stepped))")
        }
        atOnce.endComposition()
        stepwise.endComposition()
    }

    /// 合議の結果が食い違ったときの調べ物(macOS で 1 度だけ落ちた原因をつかむため)．読みはテストの固定の文字列．
    /// 結果の種類と表記，Zenzai の第 1 候補と jinen の出力を，同じ読みを 2 回求めて比べて並べる(判定には使わない)
    private func diagnosis(engine: AzooKeyConverterEngine, steppedEngine: AzooKeyConverterEngine, reading: String, atOnce: FusionOutcome, stepped: FusionOutcome) -> String {
        func describe(_ outcome: FusionOutcome) -> String {
            switch outcome {
            case .agreed: "agreed"
            case .unaligned: "unaligned"
            case .failed: "failed"
            case .differs(let challenger, let current, let adopted, let margin):
                "differs(challenger: \(challenger.text), current: \(current.text), adopted: \(adopted), margin: \(margin.map { "\($0)" } ?? "nil"))"
            }
        }
        func zenzaiFirst(on engine: AzooKeyConverterEngine) -> String? {
            let session = engine.makeSession()
            defer { session.endComposition() }
            return session.candidates(for: reading).first { $0.readingCount == reading.count }?.text
        }
        let zenzai = [zenzaiFirst(on: engine), zenzaiFirst(on: engine)]
        let steppedZenzai = zenzaiFirst(on: steppedEngine)
        // 合議を一度もしていない新しい engine の，最初の 2 回の Zenzai の第 1 候補(最初の 1 回だけ違うか，合議が状態を変えたかを見分ける)
        let cold: [String?] = (try? makeEngine()).map { fresh in
            (0..<2).map { _ in
                let session = fresh.makeSession()
                defer { session.endComposition() }
                return session.candidates(for: reading).first { $0.readingCount == reading.count }?.text
            }
        } ?? []
        let jinen = [engine.jinenConversion(reading: reading, leftContext: nil), engine.jinenConversion(reading: reading, leftContext: nil)]
        return """
            reading: \(reading)
            atOnce: \(describe(atOnce))
            stepped: \(describe(stepped))
            zenzai first after fusion (1st, 2nd; same: \(zenzai[0] == zenzai[1])): \(zenzai.map { $0 ?? "nil" })
            zenzai first on the stepped engine: \(steppedZenzai ?? "nil")
            zenzai first on a fresh engine without fusion (1st, 2nd; same: \(cold.count == 2 && cold[0] == cold[1])): \(cold.map { $0 ?? "nil" })
            jinen output (1st, 2nd; same: \(jinen[0] == jinen[1])): \(jinen.map { $0 ?? "nil" })
            """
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
