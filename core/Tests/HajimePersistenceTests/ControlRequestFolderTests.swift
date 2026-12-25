import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimePersistence
import Testing

@Suite("コマンド(hajime-ime)の頼みを受け渡しするフォルダ")
struct ControlRequestFolderTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-\(UUID().uuidString)", isDirectory: true)

    private func folder(response: TimeInterval = 10, bytes: Int = DefaultSettings.maximumControlRequestBytes) -> ControlRequestFolder {
        ControlRequestFolder(url: root.appendingPathComponent(DefaultSettings.controlRequestDirectoryName, isDirectory: true),
                             limits: .init(response: response, poll: DefaultSettings.controlReplyPollInterval, bytes: bytes))
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder().url.path)
    }

    /// 頼みが置かれるまで待つ
    private func waitForRequest() async throws {
        for _ in 0..<1000 where try !names().contains(where: { !$0.hasPrefix(".") }) { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("R-40: 頼みを渡し，答えを受け取り，終わったらファイルを残さない")
    func exchange() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder()
        try folder.prepare()
        let request = ControlRequest(arguments: ["dictionary", "add", "-"], words: [UserDictionaryEntry(reading: "はじめ", word: "一")], skippedLines: 2)
        async let result = Task.detached { try folder.send(request) }.value
        try await waitForRequest()
        var received: [ControlRequest] = []
        folder.answerPending { received.append($0); return ControlResult(output: ["答え"], errors: ["注意"], exitCode: .failure) }
        #expect(try await result == ControlResult(output: ["答え"], errors: ["注意"], exitCode: .failure))
        #expect(received == [request])
        #expect(try names().isEmpty)
        // 同じ頼みを 2 度行わない
        folder.answerPending { _ in Issue.record("頼みが残っている"); return ControlResult() }
    }

    #if !os(Windows)
    @Test("頼みのファイルとフォルダは，本人だけが読み書きできる")
    func permissions() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder()
        try folder.prepare()
        async let result = Task.detached { try folder.send(ControlRequest(arguments: ["settings", "list"])) }.value
        try await waitForRequest()
        let exchange = folder.url.appendingPathComponent(try #require(try names().first))
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(folder.url) == 0o700)
        #expect(try mode(exchange) == 0o700)
        #expect(try mode(exchange.appendingPathComponent("request.json")) == 0o600)
        folder.answerPending { _ in ControlResult() }
        #expect(try await result == ControlResult())
    }
    #endif

    @Test("フォルダが無ければ受け付けないバージョン，答えが無ければ失敗とし，頼みを残さない")
    func unanswered() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder(response: 0.05)
        #expect(throws: ControlFailure.unsupported) { try folder.send(ControlRequest(arguments: ["settings", "list"])) }
        try folder.prepare()
        #expect(throws: ControlFailure.failed) { try folder.send(ControlRequest(arguments: ["settings", "list"])) }
        #expect(try names().isEmpty)
        // あとから受けても，待つのをやめた頼みは行わない
        folder.answerPending { _ in Issue.record("待つのをやめた頼みを行った"); return ControlResult() }
    }

    @Test("上限を超える頼みは送らず，上限を超える答えは大きすぎると知らせる")
    func tooLarge() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder(bytes: 400)
        try folder.prepare()
        #expect(throws: ControlFailure.tooLarge) { try folder.send(ControlRequest(arguments: [String(repeating: "a", count: 400)])) }
        async let result = Task.detached { try folder.send(ControlRequest(arguments: ["dictionary", "list"])) }.value
        try await waitForRequest()
        folder.answerPending { _ in ControlResult(output: [String(repeating: "a", count: 400)]) }
        #expect(try await result == ControlResult(failure: .tooLarge))
    }

    @Test("読めない頼みには，受け付けないと答える")
    func unreadableRequest() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder()
        try folder.prepare()
        let exchange = folder.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try ProtectedFile.write(Data("{}".utf8), to: exchange.appendingPathComponent("request.json"))
        folder.answerPending { _ in Issue.record("読めない頼みを行った"); return ControlResult() }
        let reply = try JSONDecoder().decode(ControlResult.self, from: Data(contentsOf: exchange.appendingPathComponent("reply.json")))
        #expect(reply == ControlResult(failure: .unsupported))
    }

    @Test("頼んだ側が先に終わってフォルダを消していたら，答えを書かない")
    func abandonedDuringWork() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder()
        try folder.prepare()
        let exchange = folder.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try ProtectedFile.write(try JSONEncoder().encode(ControlRequest(arguments: ["dictionary", "list"])), to: exchange.appendingPathComponent("request.json"))
        folder.answerPending { _ in
            try? FileManager.default.removeItem(at: exchange)
            return ControlResult(output: ["はじめ\t一"])
        }
        #expect(try names().isEmpty)
    }

    @Test("止められたコマンドが残した頼みは消し，ほかのファイルには触れない")
    func discardsAbandoned() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = folder()
        try folder.prepare()
        let old = Date(timeIntervalSinceNow: -60)
        let left = [UUID().uuidString, ".\(UUID().uuidString)"], kept = ["メモ", ".\(UUID().uuidString).tmp"]
        for name in left + kept {
            let url = folder.url.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        let fresh = ".\(UUID().uuidString)"
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent(fresh), withIntermediateDirectories: false)
        try folder.prepare()
        #expect(Set(try names()) == Set(kept + [fresh]))
    }
}
