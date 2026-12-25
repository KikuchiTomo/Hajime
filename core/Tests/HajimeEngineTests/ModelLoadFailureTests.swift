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

    /// 手で進める時計と，読もうとしたファイルの記録(裏で読むテストでは，読み終わるのを待ってから見る)
    private final class Probe: @unchecked Sendable {
        var time = ContinuousClock.now
        var loads: [String] = []
        var failures: [String] = []
        var smallFails = false
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func engine(in directory: URL, probe: Probe, variants: [JinenModel.Variant] = [.small, .xsmall], url: ((JinenModel.Variant) -> URL)? = nil,
                        load: @escaping @Sendable (URL) throws -> any ConversionModel) throws -> AzooKeyConverterEngine {
        let model = { (variant: JinenModel.Variant) -> JinenModel? in
            variants.contains(variant) ? JinenModel(url: url?(variant) ?? directory.appendingPathComponent(variant.fileName), variant: variant) : nil
        }
        // Zenzai は使うことにするだけで，読まない
        let zenzai = ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf"))
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure", zenzai: zenzai, jinen: model(.small), fastJinen: model(.xsmall),
                                                loadOtherModel: { url in
                                                    probe.loads.append(url.lastPathComponent)
                                                    return try load(url)
                                                },
                                                now: { probe.time })
        // 既定では Zenzai と jinen を使わないので，渡したモデルを使う設定にする
        engine.apply(.zenzaiAndJinen)
        engine.onModelLoadFailure = { model, _ in probe.failures.append(model) }
        return engine
    }

    @Test("メモリ不足で読めなければ，もう一方も試し，失敗を知らせる．しばらくは読み直さず，時間がたったら読み直す")
    func retriesAfterDelay() throws {
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in throw OutOfMemory() }
        #expect(engine.modelStatuses.second == .available)
        #expect(engine.otherModel == nil)
        let both = [JinenModel.Variant.small.fileName, JinenModel.Variant.xsmall.fileName]
        #expect(probe.loads == both)
        #expect(probe.failures == ["jinen(small)", "jinen(xsmall)"])
        #expect(engine.modelStatuses.second == .failed)
        // すぐには読み直さない(読めないあいだ，変換のたびに待たせない)
        probe.time += .seconds(DefaultSettings.modelRetryDelay - 1)
        #expect(engine.otherModel == nil)
        #expect(probe.loads == both)
        #expect(engine.resolvedJinenVariant == nil)
        probe.time += .seconds(1)
        #expect(engine.resolvedJinenVariant == .small)
        #expect(engine.otherModel == nil)
        #expect(probe.loads == both + both)
    }

    @Test("設定で選び直したら，待たずに読み直す．使わない設定なら読まず，失敗とも出さない")
    func settingsResetFailures() throws {
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in throw OutOfMemory() }
        _ = engine.otherModel
        var settings = Settings.zenzaiAndJinen
        // nihongoKit を使う設定のままだと，jinen を使わなくても合議の位置で nihongoKit を使う
        settings.nihongoKitEnabled = false
        settings.jinenModel = .off
        engine.apply(settings)
        #expect(engine.modelStatuses.second == .unused)
        let count = probe.loads.count
        #expect(engine.otherModel == nil && probe.loads.count == count)
        settings.jinenModel = .xsmall
        engine.apply(settings)
        #expect(engine.modelStatuses.second == .available)
        _ = engine.otherModel
        #expect(probe.loads.dropFirst(count).first == JinenModel.Variant.xsmall.fileName)
    }

    /// 読み終わるまで，メインスレッドを空けて待つ
    private func waitUntilLoaded(_ engine: AzooKeyConverterEngine) async throws {
        for _ in 0..<2000 {
            if case .loading = engine.readyOtherModel() { try await Task.sleep(for: .milliseconds(5)) } else { return }
        }
        Issue.record("読み終わらない")
    }

    @Test("待たない道では，読み込みの終わりを待たずに返り，裏で 1 度だけ読む．読めなければもう一方も裏で試し，失敗を知らせる")
    func loadsInBackground() async throws {
        let probe = Probe()
        let gate = DispatchSemaphore(value: 0)
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in
            gate.wait()
            throw OutOfMemory()
        }
        // 読み込みは gate が開くまで終わらない．メインスレッドで読むと，ここで止まる
        for _ in 0..<3 {
            guard case .loading(let load) = engine.readyOtherModel() else { Issue.record("裏で読んでいない"); return }
            #expect(load.name == "small" && !load.isFinished)
        }
        gate.signal()
        gate.signal()
        try await waitUntilLoaded(engine)
        #expect(probe.loads == [JinenModel.Variant.small.fileName, JinenModel.Variant.xsmall.fileName])
        #expect(probe.failures == ["jinen(small)", "jinen(xsmall)"])
        #expect(engine.modelStatuses.second == .failed)
    }

    @Test("裏で読んでいるときに待つ道で頼まれたら，その終わりを待ち，二重に読まない")
    func waitsForRunningLoad() throws {
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe, variants: [.small]) { _ in
            Thread.sleep(forTimeInterval: 0.05)
            throw OutOfMemory()
        }
        guard case .loading = engine.readyOtherModel() else { Issue.record("裏で読んでいない"); return }
        #expect(engine.otherModel == nil)
        #expect(probe.loads == [JinenModel.Variant.small.fileName])
        #expect(probe.failures == ["jinen(small)"])
    }

    @Test("裏で読んでいるあいだに使わない設定にしたら，読んだモデルを受け取らない", .enabled(if: jinenPath != nil))
    func dropsLoadWhenTurnedOff() async throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in try JinenConversionModel(url: source) }
        guard case .loading(let load) = engine.readyOtherModel() else { Issue.record("裏で読んでいない"); return }
        var settings = Settings.zenzaiAndJinen
        // nihongoKit を使う設定のままだと，jinen を使わなくても合議の位置で nihongoKit を使う
        settings.nihongoKitEnabled = false
        settings.jinenModel = .off
        engine.apply(settings)
        load.run()
        try await Task.sleep(for: .milliseconds(50))
        #expect(engine.otherModelSlot.loadedName == nil)
    }

    @Test("裏で読んだモデルは，次に聞かれなくても受け取り，時間がたてば手放せる", .enabled(if: jinenPath != nil))
    func receivesWithoutAsking() async throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let engine = try engine(in: temporaryDirectory(), probe: Probe()) { _ in try JinenConversionModel(url: source) }
        guard case .loading = engine.readyOtherModel() else { Issue.record("裏で読んでいない"); return }
        for _ in 0..<2000 where engine.otherModelSlot.loadedName == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(engine.otherModelSlot.loadedName == "small")
        #expect(engine.releaseIdleOtherModel(after: .zero))
        #expect(engine.otherModelSlot.loadedName == nil)
    }

    @Test("モデルのファイルが無ければ，無いことを出す")
    func missingModels() throws {
        let directory = try temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure")
        engine.apply(.zenzaiAndJinen)
        #expect(engine.modelStatuses == LanguageModelStatuses(main: .missing, second: .missing))
    }

    @Test("既定の設定(nihongoKit だけを使う)で，モデルのファイルが無ければ，1 つ目だけ無いと出し，2 つ目は使わないと出す")
    func missingModelsByDefault() throws {
        let directory = try temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure")
        engine.apply(DefaultSettings.settings)
        // 1 つ目: aiUsage が .never ではなく，Zenzai の位置のモデル(nihongoKit)も無いので .missing
        // 2 つ目: Jinen を使わず，Zenzai の位置のモデルも無いので合議の順が空になり .unused
        #expect(engine.modelStatuses == LanguageModelStatuses(main: .missing, second: .unused))
    }

    @Test("合議に nihongoKit を使う設定で，そのファイルが無ければ，jinen のファイルがあっても 2 つ目は無いと出す")
    func missingNihongoKitBesideJinen() throws {
        let directory = try temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure",
                                                zenzai: ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf")),
                                                jinen: JinenModel(url: directory.appendingPathComponent(JinenModel.Variant.small.fileName), variant: .small))
        var settings = Settings.zenzaiAndJinen
        settings.jinenEnabled = false
        engine.apply(settings)
        #expect(engine.modelStatuses == LanguageModelStatuses(main: .available, second: .missing))
        #expect(engine.otherModel == nil)
    }

    @Test("jinen のファイルが無ければ，nihongoKit のファイルがあっても，jinen の「自動」の大きさは使わないと出す")
    func automaticJinenWithoutJinenFiles() throws {
        let directory = try temporaryDirectory()
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "failure",
                                                zenzai: ZenzaiModel(url: directory.appendingPathComponent("zenz.gguf")),
                                                nihongoKit: ZenzaiModel(url: directory.appendingPathComponent(ZenzaiModel.NihongoKit.fileName)))
        engine.apply(.zenzaiAndJinen)
        #expect(engine.automaticJinenModel == .off)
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
            let engine = try engine(in: directory, probe: probe, variants: [.small], url: { _ in file }) { try JinenConversionModel(url: $0) }
            #expect(engine.otherModel == nil, "\(name)")
            #expect(probe.failures == ["jinen(small)"], "\(name)")
            #expect(engine.modelStatuses.second == .failed, "\(name)")
            // 直ったファイルに替われば，時間がたったあとで使える
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: source)
            probe.time += .seconds(DefaultSettings.modelRetryDelay)
            #expect(engine.otherModel != nil, "\(name)")
            #expect(engine.modelStatuses.second == .available, "\(name)")
        }
    }

    @Test("読み直すあいだも，使えているもう一方の大きさを手放さない", .enabled(if: jinenPath != nil))
    func keepsWorkingModelWhileRetrying() throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let probe = Probe()
        probe.smallFails = true
        // xsmall の代わりに，同じファイルを読む
        let engine = try engine(in: temporaryDirectory(), probe: probe) { url in
            if probe.smallFails, url.lastPathComponent == JinenModel.Variant.small.fileName { throw OutOfMemory() }
            return try JinenConversionModel(url: source)
        }
        #expect(engine.otherModel != nil && engine.otherModelSlot.loadedName == "xsmall")
        #expect(engine.modelStatuses.second == .failed)
        let generation = engine.otherModelSlot.generation
        probe.time += .seconds(DefaultSettings.modelRetryDelay)
        #expect(engine.otherModel != nil && engine.otherModelSlot.loadedName == "xsmall")
        #expect(engine.otherModelSlot.generation == generation)
        probe.smallFails = false
        probe.time += .seconds(DefaultSettings.modelRetryDelay)
        #expect(engine.otherModel != nil && engine.otherModelSlot.loadedName == "small")
        #expect(engine.modelStatuses.second == .available)
    }

    /// countsFusion が false なら，合議から数え直さない前のつなぎ方．確認は 1 回きりで，そのとき「使ったばかり」とみなすので，手放さないまま残る
    @Test("最後の要求よりあとに合議が進んでも，そこから数え直して，必ず手放す", .enabled(if: jinenPath != nil), arguments: [false, true])
    func releasesAfterLateFusion(countsFusion: Bool) throws {
        let source = URL(fileURLWithPath: try #require(jinenPath))
        let probe = Probe()
        let engine = try engine(in: temporaryDirectory(), probe: probe) { _ in try JinenConversionModel(url: source) }
        var scheduled: [(due: ContinuousClock.Instant, body: @MainActor () -> Void)] = []
        let release = IdleAction(delay: DefaultSettings.jinenReleaseDelay, now: { probe.time }, schedule: { scheduled.append((probe.time + .seconds($0), $1)) },
                                 action: { _ = engine.releaseIdleOtherModel(after: .seconds(DefaultSettings.jinenReleaseDelay)) })
        if countsFusion { engine.onFusionActivity = { release.noteActivity() } }
        #expect(engine.otherModel != nil)
        release.noteActivity()
        // 要求の 1 秒あとに，裏で合議の 1 歩が終わる．そのあとは何も来ない
        probe.time += .seconds(1)
        engine.recordFusionStepCost(.milliseconds(10))
        while !scheduled.isEmpty {
            let next = scheduled.removeFirst()
            probe.time = next.due
            next.body()
        }
        #expect(engine.otherModelSlot.loadedName == (countsFusion ? nil : "small"))
    }
}
