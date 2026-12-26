import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private let environment = ProcessInfo.processInfo.environment
/// 本物の nihongoKit のモデル．あるときだけ，モデルで採点する試験を動かす．ハッシュは HAJIME_NIHONGOKIT_SHA256(学習中の重み)で確かめる
private let nihongoKitPath = environment["HAJIME_NIHONGOKIT_MODEL"]

/// 仲裁役(CandidateArbiter)．古典エンジンの上位の候補を，迷ったときだけ nihongoKit の点数で選び直す
@Suite("仲裁役", .serialized)
@MainActor
struct CandidateArbiterTests {
    private let arbiter = CandidateArbiter(minimumReadingLength: 0, scoreGap: 15, candidateCount: 5, modelWeight: 1.0, shortReadingLength: 0,
                                           shortReadingWeight: 1.0, generates: true, generationPenalty: 0, generationScoreGap: 15,
                                           generationMinimumReadingLength: 0)

    @Test("古典エンジンの点数を，上から順に下がるようにそろえる(s_j = min(s_0, …, s_j))")
    func monotone() {
        #expect(CandidateArbiter.monotone([-10, -5, -20, -15, -30]) == [-10, -10, -20, -20, -30])
        #expect(CandidateArbiter.monotone([-1, -2, -3]) == [-1, -2, -3])
        #expect(CandidateArbiter.monotone([]) == [])
    }

    @Test("呼ぶのは，読みが下限の字数以上で，そろえた点数の 1 番と 2 番の差が決めた差より小さいときだけ")
    func callCondition() {
        #expect(arbiter.calls(readingLength: 5, scores: [-100, -114.9, -200]))
        #expect(!arbiter.calls(readingLength: 5, scores: [-100, -115, -200]))
        // そろえると，1 番より高い 2 番は 1 番と同じ点になり，差は 0
        #expect(arbiter.calls(readingLength: 5, scores: [-100, -50]))
        // 候補が 1 つなら比べない
        #expect(!arbiter.calls(readingLength: 5, scores: [-100]))
        #expect(!arbiter.calls(readingLength: 5, scores: []))
        var long = arbiter
        long.minimumReadingLength = 6
        #expect(!long.calls(readingLength: 5, scores: [-100, -101]))
        #expect(long.calls(readingLength: 6, scores: [-100, -101]))
    }

    @Test("選ぶのは，そろえた点数とモデルの対数確率に重みをかけたものの和がいちばん大きい候補")
    func choosesArgmax() {
        // 和: -110，-111，-125 → 1 番のまま
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -110, -120], logProbabilities: [-10, -1, -5]) == 0)
        // 和: -120，-111，-125 → 2 番
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -110, -120], logProbabilities: [-20, -1, -5]) == 1)
        // そろえた点数で足す(3 番の -90 は -110 として足す．和: -130，-111，-110)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -110, -90], logProbabilities: [-30, -1, 0]) == 2)
        // 同じ点なら上の候補
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -100], logProbabilities: [-5, -5]) == 0)
        // 重みを 2 にすると，モデルの差が効く(和: -120，-112)
        var heavy = arbiter
        heavy.modelWeight = 2
        #expect(heavy.choice(readingLength: 10, scores: [-100, -110], logProbabilities: [-10, -1]) == 1)
        // 比べるのは上から candidateCount 個まで
        var two = arbiter
        two.candidateCount = 2
        #expect(two.choice(readingLength: 10, scores: [-100, -101, -102], logProbabilities: [-10, -10, 0]) == 0)
    }

    @Test("短い読み(決めた字数より短い)では，モデルの対数確率に短い読みの重みをかける")
    func weightsShortReadings() {
        var split = arbiter
        split.modelWeight = 2
        split.shortReadingLength = 8
        split.shortReadingWeight = 0.5
        #expect(split.weight(readingLength: 7) == 0.5)
        #expect(split.weight(readingLength: 8) == 2)
        // 7 字は w 0.5(和: -105，-110.5 → 1 番のまま)．8 字は w 2(和: -120，-112 → 2 番)
        #expect(split.choice(readingLength: 7, scores: [-100, -110], logProbabilities: [-10, -1]) == 0)
        #expect(split.choice(readingLength: 8, scores: [-100, -110], logProbabilities: [-10, -1]) == 1)
        // 0 字なら分けない
        #expect(arbiter.weight(readingLength: 1) == arbiter.modelWeight)
    }

    @Test("採点できなかったときは古典の 1 番のまま．採点できなかった候補は選ばない")
    func keepsFirstWithoutScores() {
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -101], logProbabilities: [nil, -1]) == 0)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -101], logProbabilities: [nil, nil]) == 0)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -101], logProbabilities: []) == 0)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -101, -102], logProbabilities: [-10, nil, -1]) == 2)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -101], logProbabilities: [-10, -.infinity]) == 0)
        #expect(arbiter.choice(readingLength: 10, scores: [], logProbabilities: []) == 0)
    }

    @Test("文を作らせるのは，選び直す読みのうち，生成の点差と読みの字数の条件にも当たるときだけ")
    func generationCondition() {
        #expect(arbiter.generates(readingLength: 5, scores: [-100, -110]))
        // 選び直さない読みでは作らない
        #expect(!arbiter.generates(readingLength: 5, scores: [-100, -120]))
        var narrow = arbiter
        narrow.generationScoreGap = 5
        #expect(!narrow.generates(readingLength: 5, scores: [-100, -110]))
        #expect(narrow.generates(readingLength: 5, scores: [-100, -104]))
        narrow.generationMinimumReadingLength = 6
        #expect(!narrow.generates(readingLength: 5, scores: [-100, -104]))
        var off = arbiter
        off.generates = false
        #expect(!off.generates(readingLength: 5, scores: [-100, -101]))
    }

    @Test("作った文の古典の点は，1 位の点にそろえた道の点の差を足したもの．そろえられなければ足さない")
    func generatedScore() {
        #expect(CandidateArbiter.generatedScore(topScore: -100, topAligned: -50, aligned: -53) == -103)
        #expect(CandidateArbiter.generatedScore(topScore: -100, topAligned: nil, aligned: -53) == nil)
        #expect(CandidateArbiter.generatedScore(topScore: -100, topAligned: -50, aligned: nil) == nil)
    }

    @Test("作った文も同じ argmax で選ぶ．作った文の点はそろえず，罰の点を足す")
    func choosesGenerated() {
        // 古典: -100，-110．作った文: -105．和: -110，-120，-106 → 作った文(番号 2)
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -110], generatedScores: [-105], logProbabilities: [-10, -10, -1]) == 2)
        var penalized = arbiter
        penalized.generationPenalty = -5
        #expect(penalized.choice(readingLength: 10, scores: [-100, -110], generatedScores: [-105], logProbabilities: [-10, -10, -1]) == 0)
        // 作った文を採点できなければ選ばない
        #expect(arbiter.choice(readingLength: 10, scores: [-100, -110], generatedScores: [-105], logProbabilities: [-10, -10, nil]) == 0)
        // 古典の候補が K 個より多くても，番号は K 個のあとに続く
        var two = arbiter
        two.candidateCount = 2
        #expect(two.choice(readingLength: 10, scores: [-100, -101, -102], generatedScores: [-100], logProbabilities: [-10, -10, 0]) == 2)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hajime-arbiter-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("仲裁役を動かすのは，nihongoKit を使う設定で，そのファイルがあり，Zenzai を使わないときだけ")
    func usesArbiterOnlyWithoutZenzai() throws {
        let directory = temporaryDirectory()
        let nihongoKit = ZenzaiModel(url: directory.appendingPathComponent(ZenzaiModel.NihongoKit.fileName))
        let zenzai = ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf"))
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "arbiter", zenzai: zenzai, nihongoKit: nihongoKit)
        engine.apply(DefaultSettings.settings)
        #expect(engine.arbitrates)
        #expect(engine.arbiterModel == nihongoKit)
        // 変換に Zenzai を使わないので，nihongoKit を Zenzai の代わりに使わない
        #expect(engine.zenzai == nil)
        #expect(engine.makeSession().canFuse)
        // Zenzai を使うときは今までの合議のまま
        engine.apply(.zenzaiAndJinen)
        #expect(!engine.arbitrates)
        #expect(engine.zenzai == zenzai)
        var settings = DefaultSettings.settings
        settings.nihongoKitEnabled = false
        engine.apply(settings)
        #expect(!engine.arbitrates)
        settings = DefaultSettings.settings
        settings.aiUsage = .never
        engine.apply(settings)
        #expect(!engine.arbitrates)
        // ファイルが無ければ動かない
        let without = try AzooKeyConverterEngine(memoryDirectory: temporaryDirectory(), versionString: "arbiter")
        without.apply(DefaultSettings.settings)
        #expect(!without.arbitrates)
        #expect(!without.makeSession().canFuse)
    }

    private static let readings = ["きょうはいいてんきですね", "かんじをかく", "はしをわたる", "きしゃのきしゃがきしゃできしゃした"]

    private func classicalCandidates(_ reading: String) throws -> [String] {
        let engine = try AzooKeyConverterEngine(memoryDirectory: temporaryDirectory(), versionString: "arbiter")
        engine.apply(DefaultSettings.settings)
        return engine.makeSession().candidates(for: reading).map(\.text)
    }

    @Test("仲裁役を外すと，古典エンジンの候補のまま")
    func classicalWithoutArbiter() throws {
        let directory = temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "arbiter",
                                                nihongoKit: ZenzaiModel(url: directory.appendingPathComponent(ZenzaiModel.NihongoKit.fileName)))
        var settings = DefaultSettings.settings
        settings.nihongoKitEnabled = false
        engine.apply(settings)
        for reading in Self.readings {
            let session = engine.makeSession()
            session.prepareFusion(for: reading)
            #expect(!session.hasFusion(for: reading))
            #expect(session.candidates(for: reading).map(\.text) == (try classicalCandidates(reading)))
        }
    }

    @Test("nihongoKit で採点できなければ(ファイルが読めない)，古典エンジンの候補のまま")
    func classicalWhenScoringFails() throws {
        let directory = temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "arbiter",
                                                nihongoKit: ZenzaiModel(url: directory.appendingPathComponent(ZenzaiModel.NihongoKit.fileName)))
        engine.apply(DefaultSettings.settings)
        engine.waitsForModels = true
        for reading in Self.readings {
            let session = engine.makeSession()
            session.prepareFusion(for: reading)
            #expect(session.hasFusion(for: reading))
            #expect(session.candidates(for: reading).map(\.text) == (try classicalCandidates(reading)))
        }
    }

    @Test("評価の道具が頼んだときだけ，仲裁役で比べた候補と，上から下がるようにそろえた古典の点を残す")
    func recordsReportsOnlyWhenAsked() throws {
        let directory = temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "arbiter",
                                                nihongoKit: ZenzaiModel(url: directory.appendingPathComponent(ZenzaiModel.NihongoKit.fileName)))
        engine.apply(DefaultSettings.settings)
        engine.waitsForModels = true
        let reading = Self.readings[0]
        let quiet = engine.makeSession()
        quiet.prepareFusion(for: reading)
        #expect((quiet as? any ArbiterReporting)?.arbiterReport(for: reading) == nil)
        engine.recordsArbiterReports = true
        let session = engine.makeSession()
        session.prepareFusion(for: reading)
        let report = try #require((session as? any ArbiterReporting)?.arbiterReport(for: reading))
        #expect(!report.listed.isEmpty)
        #expect(report.listed.map(\.score) == CandidateArbiter.monotone(report.listed.map(\.score)))
        // ファイルが読めず採点できないので，古典の 1 番のまま
        #expect(report.choice == 0)
        #expect(report.generated == nil)
    }

    @Test("本物の nihongoKit で選び直しても，選んだ候補のほかの順は変わらない",
          .enabled(if: nihongoKitPath != nil))
    func arbitratesWithModel() throws {
        let path = try #require(nihongoKitPath)
        let url = URL(fileURLWithPath: path)
        let model = try environment["HAJIME_NIHONGOKIT_SHA256"].map { try ZenzaiModel.verified(at: url, experimentalSHA256: $0) }
            ?? ZenzaiModel.NihongoKit.verified(at: url)
        let engine = try AzooKeyConverterEngine(memoryDirectory: temporaryDirectory(), versionString: "arbiter", nihongoKit: model)
        engine.apply(DefaultSettings.settings)
        engine.waitsForModels = true
        // nihongoKit が作った文を比べるときも比べないときも
        for generates in [false, true] {
            engine.candidateArbiter.generates = generates
            for reading in Self.readings {
                let engineOnly = try AzooKeyConverterEngine(memoryDirectory: temporaryDirectory(), versionString: "arbiter")
                engineOnly.apply(DefaultSettings.settings)
                let listed = engineOnly.makeSession().candidates(for: reading)
                let classical = listed.map(\.text)
                let session = engine.makeSession()
                session.prepareFusion(for: reading)
                #expect(session.hasFusion(for: reading))
                let arbitrated = session.candidates(for: reading).map(\.text)
                let first = try #require(arbitrated.first)
                #expect(Array(arbitrated.dropFirst()) == classical.filter { $0 != first })
            }
        }
    }
}
