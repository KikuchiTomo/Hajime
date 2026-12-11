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
        linked = LinkedDictionaries(store: store, files: files, now: { Self.readAt })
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
        let id = service.connect()
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    private func answer(_ body: WireRequestBody) -> WireResponseBody {
        service.handle(WireRequest(id: 7, body: body), from: Self.greeted(service)).body
    }

    private func list(_ body: WireRequestBody) -> [WireLinkedDictionaryInfo]? {
        guard case .linkedDictionaries(let dictionaries, let limit) = answer(body) else { return nil }
        #expect(limit == UInt32(DefaultSettings.maximumLinkedDictionaries))
        return dictionaries
    }

    @Test("リンクすると，パス・単語の数・読んだ時刻を入れた一覧を返す")
    func add() throws {
        #expect(list(.readLinkedDictionaries) == [])
        files.put(path, words, modifiedAt: 1)
        let added = try #require(list(.addLinkedDictionary(path: path)))
        let id = try #require(linked.dictionaries.first?.id)
        #expect(added == [WireLinkedDictionaryInfo(id: id, path: path, isEnabled: true, entryCount: 2, skippedLineCount: 0,
                                                    lastReadAt: ISO8601DateFormatter().string(from: Self.readAt), failure: nil)])
        #expect(list(.readLinkedDictionaries) == added)
        #expect(linked.entries == words)
    }

    @Test("ファイルを読めなかった理由は，辞書ごとの状態に入れて返す", arguments: LinkedDictionaryFailure.allCases.filter { $0 != .invalidPath })
    func readFailure(_ failure: LinkedDictionaryFailure) throws {
        if failure != .missing { files.putFailure(path, failure, modifiedAt: 1) }
        let added = try #require(list(.addLinkedDictionary(path: path)))
        #expect(added.count == 1)
        #expect(added.first?.failure?.rawValue == failure.rawValue)
        #expect(added.first?.entryCount == 0)
    }

    @Test("有効と無効を切り替え，リンクを外す")
    func toggleAndRemove() throws {
        files.put(path, words, modifiedAt: 1)
        let id = try #require(list(.addLinkedDictionary(path: path))?.first?.id)
        let disabled = try #require(list(.setLinkedDictionaryEnabled(id: id, enabled: false)))
        #expect(disabled.first?.isEnabled == false)
        #expect(disabled.first?.entryCount == 0)
        #expect(disabled.first?.lastReadAt == nil)
        #expect(linked.entries.isEmpty)
        #expect(list(.setLinkedDictionaryEnabled(id: id, enabled: true))?.first?.entryCount == 2)
        #expect(list(.removeLinkedDictionary(id: id)) == [])
        #expect(store.list.isEmpty)
    }

    @Test("今すぐ読み直すと，更新時刻が同じファイルも読み直して一覧を返す")
    func reload() throws {
        files.put(path, words, modifiedAt: 1)
        _ = list(.addLinkedDictionary(path: path))
        let count = files.readCount
        #expect(list(.reloadLinkedDictionaries)?.first?.entryCount == 2)
        #expect(files.readCount == count + 1)
    }

    @Test("一覧を変えられなかった理由を返す")
    func editFailures() throws {
        #expect(answer(.addLinkedDictionary(path: "relative.tsv")) == .linkedDictionaryFailed(reason: .invalidPath))
        files.put(path, words, modifiedAt: 1)
        _ = list(.addLinkedDictionary(path: path))
        #expect(answer(.addLinkedDictionary(path: path)) == .linkedDictionaryFailed(reason: .alreadyLinked))
        #expect(answer(.removeLinkedDictionary(id: "unknown")) == .linkedDictionaryFailed(reason: .unknownDictionary))
        #expect(answer(.setLinkedDictionaryEnabled(id: "unknown", enabled: false)) == .linkedDictionaryFailed(reason: .unknownDictionary))
        for index in 1..<DefaultSettings.maximumLinkedDictionaries {
            _ = list(.addLinkedDictionary(path: "/words/\(index).tsv"))
        }
        #expect(answer(.addLinkedDictionary(path: "/words/over.tsv")) == .linkedDictionaryFailed(reason: .tooMany))
        store.failsToSave = true
        let id = try #require(linked.dictionaries.first?.id)
        #expect(answer(.removeLinkedDictionary(id: id)) == .linkedDictionaryFailed(reason: .writeFailed))
        #expect(linked.dictionaries.count == DefaultSettings.maximumLinkedDictionaries)
    }

    @Test("リンクした辞書を渡していないエンジンは malformed を返す．挨拶の前の接続にも答えない")
    func unavailable() {
        let bare = Self.makeService(linkedDictionaries: nil)
        #expect(bare.handle(WireRequest(id: 7, body: .readLinkedDictionaries), from: Self.greeted(bare)).body == .error(code: .malformed))
        let stranger = service.connect()
        #expect(service.handle(WireRequest(id: 7, body: .readLinkedDictionaries), from: stranger).body == .error(code: .unsupportedVersion))
    }
}
