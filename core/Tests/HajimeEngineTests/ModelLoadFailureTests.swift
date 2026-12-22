import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private let environment = ProcessInfo.processInfo.environment
private let jinenPath = environment["HAJIME_JINEN_MODEL"]

/// AI モデルを読めなかったときに，知らせて，しばらくして読み直すか
@Suite("AI モデルの読み込みの失敗", .serialized)
@MainActor
struct ModelLoadFailureTests {
    private struct OutOfMemory: Error {}

    /// 手で進める時計と，読もうとしたファイルの記録
    private final class Probe {
        var time = ContinuousClock.now
        var loads: [String] = []
        var failures: [String] = []
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func engine(in directory: URL, probe: Probe, variants: [JinenModel.Variant] = [.small, .xsmall], url: ((JinenModel.Variant) -> URL)? = nil,
                        load: @escaping (URL) throws -> ExperimentalJinen) throws -> AzooKeyConverterEngine {
        let model = { (variant: JinenModel.Variant) -> JinenModel? in
            variants.contains(variant) ? JinenModel(url: url?(variant) ?? directory.appendingPathComponent(variant.fileName), variant: variant) : nil
        }
        // Zenzai は使うことにするだけで，読まない
        let zenzai = ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf"))
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure", zenzai: zenzai, jinen: model(.small), fastJinen: model(.xsmall),
                                                loadJinen: { url in
                                                    probe.loads.append(url.lastPathComponent)
                                                    return try load(url)
                                                },
                                                now: { probe.time })
        engine.onModelLoadFailure = { model, _ in probe.failures.append(model) }
        return engine
    }

    @Test("メモリ不足で読めなければ，もう一方も試し，失敗を知らせる．しばらくは読み直さず，時間がたったら読み直す")
    func retriesAfterDelay() throws {
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in throw OutOfMemory() }
        #expect(engine.modelStatuses.second == .available)
        #expect(engine.jinen == nil)
        let both = [JinenModel.Variant.small.fileName, JinenModel.Variant.xsmall.fileName]
        #expect(probe.loads == both)
        #expect(probe.failures == ["jinen(small)", "jinen(xsmall)"])
        #expect(engine.modelStatuses.second == .failed)
        // すぐには読み直さない(読めないあいだ，変換のたびに待たせない)
        probe.time += .seconds(DefaultSettings.modelRetryDelay - 1)
        #expect(engine.jinen == nil)
        #expect(probe.loads == both)
        #expect(engine.resolvedJinenVariant == nil)
        probe.time += .seconds(1)
        #expect(engine.resolvedJinenVariant == .small)
        #expect(engine.jinen == nil)
        #expect(probe.loads == both + both)
    }

    @Test("設定で選び直したら，待たずに読み直す．使わない設定なら読まず，失敗とも出さない")
    func settingsResetFailures() throws {
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in throw OutOfMemory() }
        _ = engine.jinen
        var settings = DefaultSettings.settings
        settings.jinenModel = .off
        engine.apply(settings)
        #expect(engine.modelStatuses.second == .unused)
        let count = probe.loads.count
        #expect(engine.jinen == nil && probe.loads.count == count)
        settings.jinenModel = .xsmall
        engine.apply(settings)
        #expect(engine.modelStatuses.second == .available)
        _ = engine.jinen
        #expect(probe.loads.dropFirst(count).first == JinenModel.Variant.xsmall.fileName)
    }

    @Test("モデルのファイルが無ければ，無いことを出す")
    func missingModels() throws {
        let directory = try temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure")
        #expect(engine.modelStatuses == LanguageModelStatuses(main: .missing, second: .missing))
    }

    @Test("変換器が持つ読み込みの結果から，読めなかったことを見分ける")
    func parsesLoadResult() {
        #expect(ConverterGate.loadResult("") == nil)
        #expect(ConverterGate.loadResult("load file:///a%20b.gguf")?.model == "file:///a%20b.gguf")
        #expect(ConverterGate.loadResult("load file:///a%20b.gguf")?.reason == nil)
        #expect(ConverterGate.loadResult("load file:///a.gguf    could not load")?.reason == "could not load")
    }

    @Test("壊れたファイルと，途中までしか無いファイルは，落ちずに読めないと分かる", .enabled(if: jinenPath != nil))
    func brokenFiles() throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let whole = try Data(contentsOf: source, options: .alwaysMapped)
        let broken: [(String, Data)] = [
            ("empty", Data()),
            ("garbage", Data(repeating: 0x5a, count: 4096)),
            // 見出しの途中，重みの途中
            ("header", whole.prefix(1000)),
            ("half", whole.prefix(whole.count / 2)),
            ("almost", whole.prefix(whole.count - 4096)),
        ]
        for (name, data) in broken {
            let file = directory.appendingPathComponent(name + ".gguf")
            try data.write(to: file)
            let probe = Probe()
            let engine = try engine(in: directory, probe: probe, variants: [.small], url: { _ in file }) { try ExperimentalJinen(modelURL: $0) }
            #expect(engine.jinen == nil, "\(name)")
            #expect(probe.failures == ["jinen(small)"], "\(name)")
            #expect(engine.modelStatuses.second == .failed, "\(name)")
            // 直ったファイルに替われば，時間がたったあとで使える
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: source)
            probe.time += .seconds(DefaultSettings.modelRetryDelay)
            #expect(engine.jinen != nil, "\(name)")
            #expect(engine.modelStatuses.second == .available, "\(name)")
        }
    }

    @Test("読み直すあいだも，使えているもう一方の大きさを手放さない", .enabled(if: jinenPath != nil))
    func keepsWorkingModelWhileRetrying() throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let probe = Probe()
        var smallFails = true
        // xsmall の代わりに，同じファイルを読む
        let engine = try engine(in: temporaryDirectory(), probe: probe) { url in
            if smallFails, url.lastPathComponent == JinenModel.Variant.small.fileName { throw OutOfMemory() }
            return try ExperimentalJinen(modelURL: source)
        }
        #expect(engine.jinen != nil && engine.loadedJinenVariant == .xsmall)
        #expect(engine.modelStatuses.second == .failed)
        let generation = engine.jinenGeneration
        probe.time += .seconds(DefaultSettings.modelRetryDelay)
        #expect(engine.jinen != nil && engine.loadedJinenVariant == .xsmall)
        #expect(engine.jinenGeneration == generation)
        smallFails = false
        probe.time += .seconds(DefaultSettings.modelRetryDelay)
        #expect(engine.jinen != nil && engine.loadedJinenVariant == .small)
        #expect(engine.modelStatuses.second == .available)
    }

    /// countsFusion が false なら，合議から数え直さない前のつなぎ方．確認は 1 回きりで，そのとき「使ったばかり」とみなすので，手放さないまま残る
    @Test("最後の要求よりあとに合議が進んでも，そこから数え直して，必ず手放す", .enabled(if: jinenPath != nil), arguments: [false, true])
    func releasesAfterLateFusion(countsFusion: Bool) throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in try ExperimentalJinen(modelURL: source) }
        var scheduled: [(due: ContinuousClock.Instant, body: @MainActor () -> Void)] = []
        let release = IdleAction(delay: DefaultSettings.jinenReleaseDelay, now: { probe.time }, schedule: { scheduled.append((probe.time + .seconds($0), $1)) },
                                 action: { _ = engine.releaseIdleJinen(after: .seconds(DefaultSettings.jinenReleaseDelay)) })
        if countsFusion { engine.onFusionActivity = { release.noteActivity() } }
        #expect(engine.jinen != nil)
        release.noteActivity()
        // 要求の 1 秒あとに，裏で合議の 1 歩が終わる．そのあとは何も来ない
        probe.time += .seconds(1)
        engine.recordFusionStepCost(.milliseconds(10))
        while !scheduled.isEmpty {
            let next = scheduled.removeFirst()
            probe.time = next.due
            next.body()
        }
        #expect(engine.loadedJinenVariant == (countsFusion ? nil : .small))
    }
}
