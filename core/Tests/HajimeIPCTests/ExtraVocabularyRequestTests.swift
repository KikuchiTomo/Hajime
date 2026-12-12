import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

@MainActor
@Suite("設定の画面から頼まれる追加の語彙")
struct ExtraVocabularyRequestTests {
    @MainActor
    final class FakeVocabulary: ExtraVocabularyManaging {
        var state = ExtraVocabularyStatus.State.notInstalled
        let release = ExtraVocabularyRelease(version: "1.0", wordCount: 5, archiveBytes: 1, archiveSHA256: "a", manifestSHA256: "b")
        var status: ExtraVocabularyStatus { ExtraVocabularyStatus(state: state, release: release) }
        func install(from path: String) async throws(SettingsFileFailure) {
            guard path.hasSuffix(".tar.gz") else { throw .notVocabulary }
            state = .startsNextTime
        }
        func remove() throws(SettingsFileFailure) { state = .notInstalled }
    }

    private func makeService(_ vocabulary: FakeVocabulary?, isSettingsApp: Bool = true) -> (service: EngineService, client: EngineService.ConnectionID) {
        let settings = FakeSettings(DefaultSettings.settings)
        let converter = FakeConverter([:])
        let service = EngineService(makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) },
                                    settings: settings, ui: { _ in }, openSettings: { _ in }, extraVocabulary: vocabulary)
        let client = service.connect(isSettingsApp: isSettingsApp)
        _ = service.handle(WireRequest(id: 0, body: .hello(protocolVersion: WireProtocol.version)), from: client)
        return (service, client)
    }

    private func ask(_ target: (service: EngineService, client: EngineService.ConnectionID), _ body: WireRequestBody) async -> WireResponseBody {
        switch target.service.reply(to: WireRequest(id: 1, body: body), from: target.client) {
        case .now(let response): response.body
        case .later(let work): await work().body
        }
    }

    private func info(_ state: WireExtraVocabularyState) -> WireResponseBody {
        .extraVocabulary(info: WireExtraVocabularyInfo(state: state, version: "1.0", fileName: "hajime-dictionary-1.0.tar.gz", wordCount: 5))
    }

    @Test("状態を読み，入れて，消す")
    func installsAndRemoves() async {
        let service = makeService(FakeVocabulary())
        #expect(await ask(service, .readExtraVocabulary) == info(.notInstalled))
        #expect(await ask(service, .installExtraVocabulary(path: "/tmp/hajime-dictionary-1.0.tar.gz")) == info(.startsNextTime))
        #expect(await ask(service, .removeExtraVocabulary) == info(.notInstalled))
    }

    @Test("配布物でないファイルは理由を返し，状態を変えない")
    func reportsFailure() async {
        let service = makeService(FakeVocabulary())
        #expect(await ask(service, .installExtraVocabulary(path: "/tmp/a.zip")) == .fileFailed(reason: .notVocabulary))
        #expect(await ask(service, .readExtraVocabulary) == info(.notInstalled))
    }

    @Test("追加の語彙を扱わないエンジンは malformed を返す")
    func unsupported() async {
        let service = makeService(nil)
        for body in [WireRequestBody.readExtraVocabulary, .installExtraVocabulary(path: "/tmp/a.tar.gz"), .removeExtraVocabulary] {
            #expect(await ask(service, body) == .error(code: .malformed))
        }
    }

    @Test("設定の画面でない接続からは受けず，状態を変えない")
    func refusesOtherConnections() async {
        let vocabulary = FakeVocabulary()
        let service = makeService(vocabulary, isSettingsApp: false)
        for body in [WireRequestBody.readExtraVocabulary, .installExtraVocabulary(path: "/tmp/hajime-dictionary-1.0.tar.gz"), .removeExtraVocabulary] {
            #expect(await ask(service, body) == .error(code: .malformed))
        }
        #expect(vocabulary.state == .notInstalled)
    }
}
