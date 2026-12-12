import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

@MainActor
@Suite("設定の画面から頼まれる，リンクした辞書の一覧の読み書き")
struct LinkedDictionaryRequestTests {
    private let path = "/words/work.tsv"
    private let words = [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME"), UserDictionaryEntry(reading: "りんく", word: "リンク")]
    private static let readAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let files = FakeLinkedDictionaryFiles()
    private let store = FakeLinkedDictionaryListStore()
    private let linked: LinkedDictionaries
    private let service: EngineService

    init() {
        // ファイルを待つ時間の上限は，機械が混んでいても過ぎない長さにする(上限の動きは LinkedDictionaryScenarioTests で確かめる)
        linked = LinkedDictionaries(store: store, files: files, now: { Self.readAt }, fileTimeout: 3600)
        service = Self.makeService(linkedDictionaries: linked)
    }

    private static func makeService(linkedDictionaries: LinkedDictionaries?) -> EngineService {
        let settings = FakeSettings(DefaultSettings.settings)
        let converter = FakeConverter([:])
        return EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) },
            settings: settings, ui: { _ in }, openSettings: { _ in }, linkedDictionaries: linkedDictionaries
        )
    }

    private static func greeted(_ service: EngineService) -> EngineService.ConnectionID {
        let id = service.connect(isSettingsApp: true)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    /// 名前付きパイプから来たときと同じ道筋(reply)で答える．ファイルを読む要求は，読み終えるまで待つ
    private static func answer(_ body: WireRequestBody, from service: EngineService) async -> WireResponseBody {
        switch service.reply(to: WireRequest(id: 7, body: body), from: greeted(service)) {
        case .now(let response): response.body
        case .later(let work): await work().body
        }
    }

    private func answer(_ body: WireRequestBody) async -> WireResponseBody {
        await Self.answer(body, from: service)
    }

    private func list(_ body: WireRequestBody) async -> [WireLinkedDictionaryInfo]? {
        guard case .linkedDictionaries(let dictionaries, let limit) = await answer(body) else { return nil }
        #expect(limit == UInt32(DefaultSettings.maximumLinkedDictionaries))
        return dictionaries
    }

    /// 要求にすぐ答えるなら true，ファイルを読み終えてから答えるなら false
    private func answersNow(_ body: WireRequestBody) -> Bool {
        if case .now = service.reply(to: WireRequest(id: 7, body: body), from: Self.greeted(service)) { return true }
        return false
    }

    @Test("リンクすると，パス・単語の数・読んだ時刻を入れた一覧を返す")
    func add() async throws {
        #expect(await list(.readLinkedDictionaries) == [])
        await files.put(path, words, modifiedAt: 1)
        let added = try #require(await list(.addLinkedDictionary(path: path)))
        let id = try #require(linked.dictionaries.first?.id)
        #expect(added == [WireLinkedDictionaryInfo(id: id, path: path, isEnabled: true, entryCount: 2, skippedLineCount: 0,
                                                    lastReadAt: ISO8601DateFormatter().string(from: Self.readAt), failure: nil)])
        #expect(await list(.readLinkedDictionaries) == added)
        #expect(linked.entries == words)
    }

    @Test("ファイルを読めなかった理由は，辞書ごとの状態に入れて返す", arguments: LinkedDictionaryFailure.allCases.filter { $0 != .invalidPath })
    func readFailure(_ failure: LinkedDictionaryFailure) async throws {
        if failure != .missing { await files.putFailure(path, failure, modifiedAt: 1) }
        let added = try #require(await list(.addLinkedDictionary(path: path)))
        #expect(added.count == 1)
        #expect(added.first?.failure?.rawValue == failure.rawValue)
        #expect(added.first?.entryCount == 0)
    }

    @Test("読めていたファイルが読めなくなったら，使い続けている前回の単語の数と，読もうとした時刻と理由を返す")
    func failureKeepsPreviousCount() async throws {
        await files.put(path, words, modifiedAt: 1)
        _ = await list(.addLinkedDictionary(path: path))
        await files.putFailure(path, .tooLarge, modifiedAt: 2)
        let reloaded = try #require(await list(.reloadLinkedDictionaries)?.first)
        #expect(reloaded.failure == .tooLarge)
        #expect(reloaded.entryCount == 2)
        #expect(reloaded.lastReadAt == ISO8601DateFormatter().string(from: Self.readAt))
        #expect(linked.entries == words)
        // ファイルが無くなったときは，単語を使わないので数は 0
        await files.remove(path)
        let missing = try #require(await list(.reloadLinkedDictionaries)?.first)
        #expect(missing.failure == .missing)
        #expect(missing.entryCount == 0)
        #expect(missing.lastReadAt != nil)
    }

    @Test("有効と無効を切り替え，リンクを外す")
    func toggleAndRemove() async throws {
        await files.put(path, words, modifiedAt: 1)
        let id = try #require(await list(.addLinkedDictionary(path: path))?.first?.id)
        let disabled = try #require(await list(.setLinkedDictionaryEnabled(id: id, enabled: false)))
        #expect(disabled.first?.isEnabled == false)
        #expect(disabled.first?.entryCount == 0)
        #expect(disabled.first?.lastReadAt == nil)
        #expect(linked.entries.isEmpty)
        #expect(await list(.setLinkedDictionaryEnabled(id: id, enabled: true))?.first?.entryCount == 2)
        #expect(await list(.removeLinkedDictionary(id: id)) == [])
        #expect(store.list.isEmpty)
    }

    @Test("今すぐ読み直すと，更新時刻が同じファイルも読み直して一覧を返す")
    func reload() async throws {
        await files.put(path, words, modifiedAt: 1)
        _ = await list(.addLinkedDictionary(path: path))
        let count = await files.readCount
        #expect(await list(.reloadLinkedDictionaries)?.first?.entryCount == 2)
        #expect(await files.readCount == count + 1)
    }

    @Test("ファイルを読む要求(リンクする・有効と無効の切り替え・読み直す)は読み終えてから答え，一覧を読む・リンクを外す要求はすぐに答える")
    func repliesLaterForFileWork() async throws {
        #expect(answersNow(.readLinkedDictionaries))
        #expect(answersNow(.removeLinkedDictionary(id: "unknown")))
        for body in [WireRequestBody.addLinkedDictionary(path: path), .setLinkedDictionaryEnabled(id: "unknown", enabled: true), .reloadLinkedDictionaries] {
            guard case .later(let work) = service.reply(to: WireRequest(id: 7, body: body), from: Self.greeted(service)) else {
                Issue.record("ファイルを読み終えてから答える形にならない")
                continue
            }
            _ = await work()
            // 待たずに答える道筋(handle)では受けない
            #expect(service.handle(WireRequest(id: 7, body: body), from: Self.greeted(service)).body == .error(code: .malformed))
        }
    }

    @Test("ファイルを読む要求は同時に 1 つだけ．動いているあいだに頼まれたら busy．一覧を読む要求は待たずに答える")
    func oneAtATime() async throws {
        await files.put(path, words, modifiedAt: 1)
        await files.hold(path)
        guard case .later(let first) = service.reply(to: WireRequest(id: 1, body: .addLinkedDictionary(path: path)), from: Self.greeted(service)) else {
            Issue.record("ファイルを読み終えてから答える形にならない")
            return
        }
        let running = Task { await first() }
        while await !files.isHolding(path) { await Task.yield() }
        #expect(await answer(.reloadLinkedDictionaries) == .fileFailed(reason: .busy))
        #expect(await list(.readLinkedDictionaries) == [])
        await files.release(path)
        guard case .linkedDictionaries(let dictionaries, _) = await running.value.body else {
            Issue.record("一覧が返らない")
            return
        }
        #expect(dictionaries.first?.entryCount == 2)
        #expect(await list(.reloadLinkedDictionaries)?.count == 1)
    }

    @Test("一覧を変えられなかった理由を返す")
    func editFailures() async throws {
        #expect(await answer(.addLinkedDictionary(path: "relative.tsv")) == .linkedDictionaryFailed(reason: .invalidPath))
        await files.put(path, words, modifiedAt: 1)
        _ = await list(.addLinkedDictionary(path: path))
        #expect(await answer(.addLinkedDictionary(path: path)) == .linkedDictionaryFailed(reason: .alreadyLinked))
        #expect(await answer(.removeLinkedDictionary(id: "unknown")) == .linkedDictionaryFailed(reason: .unknownDictionary))
        #expect(await answer(.setLinkedDictionaryEnabled(id: "unknown", enabled: false)) == .linkedDictionaryFailed(reason: .unknownDictionary))
        for index in 1..<DefaultSettings.maximumLinkedDictionaries {
            _ = await list(.addLinkedDictionary(path: "/words/\(index).tsv"))
        }
        #expect(await answer(.addLinkedDictionary(path: "/words/over.tsv")) == .linkedDictionaryFailed(reason: .tooMany))
        store.failsToSave = true
        let id = try #require(linked.dictionaries.first?.id)
        #expect(await answer(.removeLinkedDictionary(id: id)) == .linkedDictionaryFailed(reason: .writeFailed))
        #expect(await answer(.setLinkedDictionaryEnabled(id: id, enabled: false)) == .linkedDictionaryFailed(reason: .writeFailed))
        #expect(linked.dictionaries.filter(\.isEnabled).count == DefaultSettings.maximumLinkedDictionaries)
        #expect(linked.entries == words)
    }

    @Test("リンクを保存できなかったら，一覧も単語も変えない")
    func addWriteFailure() async throws {
        await files.put(path, words, modifiedAt: 1)
        store.failsToSave = true
        #expect(await answer(.addLinkedDictionary(path: path)) == .linkedDictionaryFailed(reason: .writeFailed))
        #expect(linked.dictionaries.isEmpty)
        #expect(linked.entries.isEmpty)
        store.failsToSave = false
        #expect(await list(.readLinkedDictionaries) == [])
    }

    @Test("パスの長さが上限ちょうどならリンクでき，1 バイト長いと断る．上限の数のパスが上限の長さでも，一覧は 1 つのメッセージに収まる")
    func pathLimit() async throws {
        let limit = DefaultSettings.maximumLinkedDictionaryPathBytes
        // JSON にしたときに最も長くなる文字(制御文字．1 バイトが 6 バイトになる)で試す
        let filler = String(repeating: "\u{1}", count: limit - 2)
        #expect(await answer(.addLinkedDictionary(path: "/" + filler + "00")) == .linkedDictionaryFailed(reason: .invalidPath))
        #expect(linked.dictionaries.isEmpty)
        var body = WireResponseBody.error(code: .malformed)
        for index in 0..<DefaultSettings.maximumLinkedDictionaries {
            body = await answer(.addLinkedDictionary(path: "/" + filler + "\(index)"))
        }
        guard case .linkedDictionaries(let dictionaries, _) = body else {
            Issue.record("一覧が返らない")
            return
        }
        #expect(dictionaries.count == DefaultSettings.maximumLinkedDictionaries)
        #expect(dictionaries.allSatisfy { $0.path.utf8.count == limit })
        let encoded = try JSONEncoder().encode(WireResponse(id: 7, body: body))
        #expect(encoded.count <= WireProtocol.maximumMessageBytes)
        #expect(await list(.readLinkedDictionaries) == dictionaries)
    }

    @Test("リンクした辞書を渡していないエンジンは malformed を返す．挨拶の前の接続にも答えない")
    func unavailable() async {
        let bare = Self.makeService(linkedDictionaries: nil)
        #expect(await Self.answer(.readLinkedDictionaries, from: bare) == .error(code: .malformed))
        #expect(await Self.answer(.reloadLinkedDictionaries, from: bare) == .error(code: .malformed))
        let stranger = service.connect()
        for body in [WireRequestBody.readLinkedDictionaries, .addLinkedDictionary(path: path)] {
            guard case .now(let response) = service.reply(to: WireRequest(id: 7, body: body), from: stranger) else {
                Issue.record("挨拶の前の接続に，ファイルを読む仕事を始めている")
                continue
            }
            #expect(response.body == .error(code: .unsupportedVersion))
        }
        #expect(linked.dictionaries.isEmpty)
    }

    @Test("入力先のアプリや候補ウィンドウからの接続には，一覧もファイルのパスも教えず，リンクも変えない")
    func onlyForSettingsApp() async throws {
        await files.put(path, words, modifiedAt: 1)
        let id = try #require(await list(.addLinkedDictionary(path: path))?.first?.id)
        for isCandidateWindow in [false, true] {
            let other = service.connect(isCandidateWindow: isCandidateWindow)
            _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: other)
            for body in [WireRequestBody.readLinkedDictionaries, .addLinkedDictionary(path: "/words/other.tsv"), .removeLinkedDictionary(id: id),
                         .setLinkedDictionaryEnabled(id: id, enabled: false), .reloadLinkedDictionaries] {
                guard case .now(let response) = service.reply(to: WireRequest(id: 7, body: body), from: other) else {
                    Issue.record("設定の画面でない接続に，ファイルを読む仕事を始めている")
                    continue
                }
                #expect(response.body == .error(code: .malformed))
            }
        }
        #expect(await list(.readLinkedDictionaries)?.map(\.path) == [path])
        #expect(linked.entries == words)
    }
}
