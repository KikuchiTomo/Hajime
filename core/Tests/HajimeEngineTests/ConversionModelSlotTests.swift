import Foundation
import HajimeDomain
import Testing
@testable import HajimeEngine

/// 決まった表記を 2 歩で出すだけの，見本のモデル．口(ConversionModel)だけで合議の部品が動くことを確かめる
private final class FixedModel: ConversionModel {
    let text: String

    init(_ text: String) { self.text = text }

    func beginConversion(reading: String, leftContext: String, draft: String?) -> ModelConversion? { reading.isEmpty ? nil : ModelConversion(progress: 0) }

    func advance(_ conversion: inout ModelConversion) {
        let steps = (conversion.progress as? Int ?? 0) + 1
        conversion.progress = steps
        if steps == 2 { conversion.state = .finished(text) }
    }

    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?] { texts.map { $0 == text ? -1 : -10 } }

    func preload(leftContext: String, shouldStop: () -> Bool) {}
}

@MainActor
@Suite("合議に使うモデルの読み込みと解放")
struct ConversionModelSlotTests {
    private struct Unreadable: Error {}

    private final class Probe: @unchecked Sendable {
        var time = ContinuousClock.now
        var loads: [String] = []
        var broken: Set<String> = []
        var failures: [String] = []
    }

    private func slot(_ probe: Probe, files: [String] = ["大", "小"], order: [String] = ["大", "小"]) -> ConversionModelSlot {
        let slot = ConversionModelSlot(label: "見本", files: files.map { .init(name: $0, url: URL(fileURLWithPath: "/\($0)")) }, order: order, now: { probe.time }) { url in
            probe.loads.append(url.lastPathComponent)
            guard !probe.broken.contains(url.lastPathComponent) else { throw Unreadable() }
            return FixedModel(url.lastPathComponent)
        }
        slot.onFailure = { name, _ in probe.failures.append(name) }
        return slot
    }

    @Test("先頭のものを 1 度だけ読み，手放したら読み直す")
    func loadsOnce() throws {
        let probe = Probe()
        let slot = slot(probe)
        let first = try #require(slot.model())
        #expect(slot.model() === first && probe.loads == ["大"] && slot.loadedName == "大")
        let generation = slot.generation
        slot.unload()
        #expect(slot.loadedName == nil && slot.generation > generation)
        #expect(slot.model() != nil && probe.loads == ["大", "大"])
    }

    @Test("読めなければ次のものを使い，時間がたつまで読み直さない")
    func fallsBack() throws {
        let probe = Probe()
        probe.broken = ["大"]
        let slot = slot(probe)
        #expect(slot.model()?.convert(reading: "よみ", leftContext: "") == "小")
        #expect(probe.failures == ["見本(大)"] && slot.hasFailures && slot.resolvedName == "小")
        _ = slot.model()
        #expect(probe.loads == ["大", "小"])
        probe.broken = []
        probe.time += .seconds(DefaultSettings.modelRetryDelay)
        #expect(slot.model()?.convert(reading: "よみ", leftContext: "") == "大")
        #expect(!slot.hasFailures)
    }

    @Test("選び直すと，使わなくなったものを手放す．選ばなければ使わない")
    func choosesAgain() throws {
        let slot = slot(Probe())
        _ = slot.model()
        slot.choose(["小", "大"])
        #expect(slot.loadedName == nil)
        #expect(slot.model()?.convert(reading: "よみ", leftContext: "") == "小")
        slot.choose([])
        #expect(slot.loadedName == nil && slot.model() == nil && slot.resolvedName == nil)
        guard case .unavailable = slot.ready() else {
            Issue.record("使わないのに読もうとした")
            return
        }
    }

    @Test("待たずに聞くと裏で読み，読み終えたら使える")
    func loadsInBackground() async throws {
        let probe = Probe()
        let slot = slot(probe)
        guard case .loading = slot.ready() else {
            Issue.record("待たずに読み始めていない")
            return
        }
        for _ in 0..<2000 where slot.loadedName == nil { try await Task.sleep(for: .milliseconds(5)) }
        guard case .ready(let model) = slot.ready() else {
            Issue.record("読み終えていない")
            return
        }
        #expect(model.logProbabilities(of: ["大", "小"], reading: "よみ", leftContext: "") == [-1, -10])
        #expect(probe.loads == ["大"])
    }

    @Test("ファイルが無ければ使わない")
    func hasNoFiles() {
        let slot = slot(Probe(), files: [])
        #expect(slot.isEmpty && slot.model() == nil && slot.resolvedName == nil)
    }
}
