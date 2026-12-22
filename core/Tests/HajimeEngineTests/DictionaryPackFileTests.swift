import Foundation
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// 本文を 1 つのファイルにまとめた辞書(DictionaryPackFile)で，まとめる前と同じ変換ができる
@Suite("1 つのファイルにまとめた辞書")
@MainActor
struct DictionaryPackFileTests {
    /// 使う場所: source(まとめる前)，packed(まとめたもの)
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-dictionary-pack-\(UUID().uuidString)", isDirectory: true)
        var source: URL { root.appendingPathComponent("source", isDirectory: true) }
        var packed: URL { root.appendingPathComponent("packed", isDirectory: true) }
        var packFile: URL { packed.appendingPathComponent(DictionaryPackFile.name, isDirectory: false) }

        init() throws {
            let louds = source.appendingPathComponent("louds", isDirectory: true)
            for directory in [louds, packed] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            let characters = "\0アイウカクシジデハヤン"
            let characterFile = louds.appendingPathComponent("charID.chid", isDirectory: false)
            try characters.write(to: characterFile, atomically: true, encoding: .utf8)
            let words = [("シカイ", "司会"), ("シカイ", "視界"), ("シカイシャ", "歯科医者"), ("カイ", "会"), ("ハクシ", "白紙"), ("ハクシカ", "白鹿"), ("デンシ", "電子"), ("ジカイ", "次回")]
            try DictionaryBuilder.exportDictionary(
                entries: words.enumerated().map { index, word in
                    DicdataElement(word: word.1, ruby: word.0, lcid: 1285, rcid: 1285, mid: 501, value: -5 - Float(index) / 4)
                }, to: louds, baseName: "", shardByFirstCharacter: true, charIDFileURL: characterFile)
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
