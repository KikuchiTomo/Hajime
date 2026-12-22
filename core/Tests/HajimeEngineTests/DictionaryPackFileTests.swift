import Foundation
import HajimeDomain
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// 本文を 1 つのファイルにまとめた辞書(DictionaryPackFile)で，まとめる前と同じ変換ができる
@Suite("1 つのファイルにまとめた辞書")
@MainActor
struct DictionaryPackFileTests {
    /// 使う場所: source(まとめる前)，packed(まとめたもの)
    private struct Fixture {
        static let characters = "\0アイウカクシジデハヤン"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-dictionary-pack-\(UUID().uuidString)", isDirectory: true)
        var source: URL { root.appendingPathComponent("source", isDirectory: true) }
        var packed: URL { root.appendingPathComponent("packed", isDirectory: true) }
        var packFile: URL { packed.appendingPathComponent(DictionaryPackFile.name, isDirectory: false) }

        init() throws {
            let louds = source.appendingPathComponent("louds", isDirectory: true)
            for directory in [louds, packed] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            let characterFile = louds.appendingPathComponent("charID.chid", isDirectory: false)
            try Self.characters.write(to: characterFile, atomically: true, encoding: .utf8)
            let words = [("シカイ", "司会"), ("シカイ", "視界"), ("シカイシャ", "歯科医者"), ("カイ", "会"), ("ハクシ", "白紙"), ("ハクシカ", "白鹿"), ("デンシ", "電子"), ("ジカイ", "次回")]
            try DictionaryBuilder.exportDictionary(
                entries: words.enumerated().map { index, word in
                    DicdataElement(word: word.1, ruby: word.0, lcid: 1285, rcid: 1285, mid: 501, value: -5 - Float(index) / 4)
                }, to: louds, baseName: "", shardByFirstCharacter: true, charIDFileURL: characterFile)
            // 品詞 1285 のあとのつながりの値．(右の語の品詞，値)の並びで，先頭は載っていない品詞の値
            let connections = source.appendingPathComponent("cb", isDirectory: true)
            try FileManager.default.createDirectory(at: connections, withIntermediateDirectories: true)
            var line = Data()
            for (partOfSpeech, value) in [(-1, -7), (Int32(CIDData.EOS.cid), -2.5)] as [(Int32, Float)] {
                withUnsafeBytes(of: partOfSpeech) { line.append(contentsOf: $0) }
                withUnsafeBytes(of: value) { line.append(contentsOf: $0) }
            }
            try line.write(to: connections.appendingPathComponent("1285.binary", isDirectory: false))
            let written = try DictionaryPackFile.write(dictionaryDirectory: source, to: packFile)
            // 「シカイシャ」の「ャ」は文字の一覧に無いので，辞書に入らない
            #expect(written.words == words.count - 1)
        }

        @MainActor
        func engine(_ directory: URL) throws -> AzooKeyConverterEngine {
            try AzooKeyConverterEngine(memoryDirectory: root.appendingPathComponent("memory-\(UUID().uuidString)"), versionString: "pack-tests",
                                       dictionaryDirectory: directory, buildsReadingIndex: false)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private static let readings = ["しかい", "はくし", "はくしか", "でんし", "じかい", "はくしのしかい"]

    @Test("まとめる前と同じ候補を，同じ順番で返す")
    func sameCandidates() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try fixture.engine(fixture.source).makeSession()
        let after = try fixture.engine(fixture.packed).makeSession()
        for reading in Self.readings {
            #expect(after.candidates(for: reading).map(\.text) == before.candidates(for: reading).map(\.text))
            #expect(after.predictions(for: reading).map(\.text) == before.predictions(for: reading).map(\.text))
        }
        #expect(after.candidates(for: "しかい").contains { $0.text == "司会" })
    }

    @Test("文末へのつながりの値を，まとめる前と同じに引ける．辞書を切り替えたら，その辞書の値になる")
    func sentenceEndConnections() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for directory in [fixture.source, fixture.packed] {
            let connections = SentenceEndConnections(dictionaryDirectory: directory)
            #expect(connections.value(after: 1285, end: CIDData.EOS.cid) == -2.5)
            #expect(connections.value(after: 1285, end: 1) == -7)
        }
        let engine = try fixture.engine(try Self.fallbackDictionary(in: fixture.root))
        #expect(engine.sentenceEndConnections?.value(after: 1285, end: CIDData.EOS.cid) != -2.5)
        #expect(engine.useDictionary(BundledDictionary(url: fixture.packed, termDictionaryURL: nil, readingIndexURL: nil, readingSharesURL: nil, surfaceIndexURL: nil)))
        #expect(engine.sentenceEndConnections?.value(after: 1285, end: CIDData.EOS.cid) == -2.5)
    }

    @Test("起動のときに合わなかった辞書が，あとで合うようになったら，開いている入力欄でもその辞書に切り替わる")
    func switchesAfterRetry() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        // 起動のとき: 一覧に無い辞書なので，合わない
        let manifest = fixture.packed.appendingPathComponent(BundledDictionary.manifestName, isDirectory: false)
        try "\(String(repeating: "0", count: 64))  \(DictionaryPackFile.name)\n".write(to: manifest, atomically: true, encoding: .utf8)
        let right = "\(FileDigest.sha256(of: try Data(contentsOf: fixture.packFile)))  \(DictionaryPackFile.name)\n"
        let expected = FileDigest.sha256(of: Data(right.utf8))
        let packed = fixture.packed
        #expect(throws: BundledDictionary.VerificationError.manifestMismatch) { try BundledDictionary.verified(at: packed, expectedManifestSHA256: expected) }
        // 辞書が合わなかったときの代わりの辞書(文字の番号は同じ)
        let fallback = try Self.fallbackDictionary(in: fixture.root)
        let engine = try fixture.engine(fallback)
        let session = engine.makeSession()
        #expect(!session.candidates(for: "しかい").contains { $0.text == "司会" })

        let (results, continuation) = AsyncStream<AzooKeyConverterEngine.DictionaryRetryResult>.makeStream()
        engine.retryDictionary(verify: { Result { () throws(BundledDictionary.VerificationError) in try BundledDictionary.verified(at: packed, expectedManifestSHA256: expected) } },
                               stamp: { BundledDictionary.stamp(of: packed) }, delays: DictionaryRetryDelays(current: 0.05, maximum: 0.1)) { continuation.yield($0) }
        var iterator = results.makeAsyncIterator()
        #expect(await iterator.next() == .failed(.manifestMismatch))
        // 更新が終わった
        try right.write(to: manifest, atomically: true, encoding: .utf8)
        // 書き換えている途中をつかむと，もう一度合わないことがある(Windows)．最後には切り替わる
        var last: AzooKeyConverterEngine.DictionaryRetryResult?
        repeat { last = await iterator.next() } while last != .switched && last != nil
        #expect(last == .switched)
        let fresh = try fixture.engine(fixture.packed).makeSession()
        for reading in Self.readings {
            #expect(session.candidates(for: reading).map(\.text) == fresh.candidates(for: reading).map(\.text))
        }
        #expect(session.candidates(for: "しかい").contains { $0.text == "司会" })
    }

    @Test("正しいファイルを一時的に読めなかったときは，ファイルがそのままでも確かめ直す．続けて合わなければ，変わるまで確かめ直さない")
    func retriesUnreadableFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let engine = try fixture.engine(try Self.fallbackDictionary(in: fixture.root))
        let sharesFile = fixture.packed.appendingPathComponent(DefaultSettings.readingSharesFileName, isDirectory: false)
        try "シ\t市\t-7\n".write(to: sharesFile, atomically: true, encoding: .utf8)
        let packed = BundledDictionary(url: fixture.packed, termDictionaryURL: nil, readingIndexURL: nil, readingSharesURL: sharesFile, surfaceIndexURL: nil)
        #expect(!engine.hasReadingShares)
        let delays = DictionaryRetryDelays(current: 0.01, maximum: 0.01)

        let (results, continuation) = AsyncStream<AzooKeyConverterEngine.DictionaryRetryResult>.makeStream()
        let attempts = Attempts()
        engine.retryDictionary(verify: { attempts.next() == 1 ? .failure(.manifestNotFound) : .success(packed) }, stamp: { "same" }, delays: delays) { continuation.yield($0) }
        var iterator = results.makeAsyncIterator()
        #expect(await iterator.next() == .failed(.manifestNotFound))
        #expect(await iterator.next() == .switched)
        // 辞書と一緒に作ったデータ(読みの割合)も，一緒に切り替わる
        #expect(engine.hasReadingShares)

        let broken = Attempts()
        engine.retryDictionary(verify: { _ = broken.next(); return .failure(.hashMismatch) }, stamp: { "same" }, delays: delays) { _ in }
        try await Task.sleep(for: .seconds(1))
        #expect(broken.count <= 2)
    }

    /// 確かめた回数(裏のスレッドから数える)
    private final class Attempts: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func next() -> Int { lock.withLock { value += 1; return value } }
    }

    private static func fallbackDictionary(in root: URL) throws -> URL {
        let directory = root.appendingPathComponent("fallback", isDirectory: true)
        let louds = directory.appendingPathComponent("louds", isDirectory: true)
        try FileManager.default.createDirectory(at: louds, withIntermediateDirectories: true)
        let characters = louds.appendingPathComponent("charID.chid", isDirectory: false)
        try Fixture.characters.write(to: characters, atomically: true, encoding: .utf8)
        try DictionaryBuilder.exportDictionary(entries: [DicdataElement(word: "士会", ruby: "シカイ", lcid: 1285, rcid: 1285, mid: 501, value: -5)],
                                               to: louds, baseName: "", shardByFirstCharacter: true, charIDFileURL: characters)
        return directory
    }

    @Test("合わないあいだは，待つ時間を倍にしていき，上限で止める")
    func retryDelays() {
        var delays = DictionaryRetryDelays(current: 60, maximum: 200)
        #expect(delays.next.current == 120)
        delays = delays.next.next
        #expect(delays.current == 200)
        #expect(delays.next == delays)
    }

    #if !os(Windows)
    @Test("使っている途中で更新がファイルを置き換えても，まだ引いていない読みも，新しく作った入力欄も，元の辞書のまま変換する")
    func survivesReplacement() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try fixture.engine(fixture.source).makeSession()
        let engine = try fixture.engine(fixture.packed)
        let opened = engine.makeSession()
        #expect(opened.candidates(for: "しかい").contains { $0.text == "司会" })
        // 配布物の道具と同じく，別のファイルを作って名前を付け替える
        try Data("x".utf8).write(to: fixture.packFile, options: .atomic)
        let created = engine.makeSession()
        for reading in Self.readings {
            let expected = before.candidates(for: reading).map(\.text)
            #expect(opened.candidates(for: reading).map(\.text) == expected)
            #expect(created.candidates(for: reading).map(\.text) == expected)
        }
        #expect(created.candidates(for: "でんし").contains { $0.text == "電子" })
    }
    #endif
}
