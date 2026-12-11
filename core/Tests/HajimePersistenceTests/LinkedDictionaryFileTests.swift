import Foundation
@testable import HajimeApplication
import HajimeDomain
@testable import HajimePersistence
import Testing

@Suite("リンクした辞書のファイル", .serialized)
@MainActor
struct LinkedDictionaryFileTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-linked-\(UUID().uuidString)", isDirectory: true)
    private let files = LinkedDictionaryFile()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func write(_ name: String, _ text: String, modifiedAt: TimeInterval? = nil) throws -> String {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        if let modifiedAt {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modifiedAt)], ofItemAtPath: url.path)
        }
        return url.path
    }

    @Test("ユーザー辞書のインポートと同じ形式(読み・単語・品詞・コメントのタブ区切り)で読み，形式の誤った行を数える")
    func parse() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try write("words.tsv", "# コメント\nはじめ\tHajime IME\t固有名詞\t製品名\ngh\tGitHub\n漢字\t読みがひらがなでない\nひとつだけ\n")
        let content = try files.read(path: path)
        #expect(content.entries == [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", wordClass: .properNoun, comment: "製品名"),
                                    UserDictionaryEntry(reading: "gh", word: "GitHub")])
        #expect(content.skippedLineCount == 2)
    }

    @Test("空のファイルは単語の無い辞書として読む")
    func empty() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try files.read(path: write("empty.tsv", "")) == LinkedDictionaryContent(entries: []))
    }

    @Test("無いファイル・使えないパス・ふつうのファイルでないもの・大きすぎるファイルは，理由を返して読まない")
    func failures() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: LinkedDictionaryFailure.missing) { try files.read(path: root.appendingPathComponent("none.tsv").path) }
        #expect(throws: LinkedDictionaryFailure.invalidPath) { try files.read(path: "words.tsv") }
        #expect(throws: LinkedDictionaryFailure.invalidPath) { try files.read(path: root.path + "/../words.tsv") }
        #expect(throws: LinkedDictionaryFailure.unreadable) { try files.read(path: root.path) }
        let line = "はじめ\tHajime IME\n"
        let large = String(repeating: line, count: DefaultSettings.maximumLinkedDictionaryFileBytes / line.utf8.count + 1)
        #expect(throws: LinkedDictionaryFailure.tooLarge) { try files.read(path: write("large.tsv", large)) }
        #expect(files.stamp(ofPath: root.appendingPathComponent("none.tsv").path) == nil)
        #expect(files.stamp(ofPath: "words.tsv") == nil)
    }

    @Test("サイズが上限ちょうどのファイルは読め，1 バイト大きいと読まない")
    func sizeLimit() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let line = "はじめ\tHajime IME\n"
        // 残りはコメントの行で埋める
        let padding = "#" + String(repeating: "x", count: DefaultSettings.maximumLinkedDictionaryFileBytes - line.utf8.count - 2)
        let path = try write("limit.tsv", line + padding + "\n")
        #expect(files.stamp(ofPath: path)?.size == DefaultSettings.maximumLinkedDictionaryFileBytes)
        #expect(try files.read(path: path) == LinkedDictionaryContent(entries: [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME")]))
        #expect(throws: LinkedDictionaryFailure.tooLarge) { try files.read(path: write("over.tsv", line + padding + "x\n")) }
    }

    @Test("更新時刻とサイズを返す．シンボリックリンクはリンク先の値を返す")
    func stamp() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try write("words.tsv", "はじめ\tHajime IME\n", modifiedAt: 1_800_000_000)
        let stamp = try #require(files.stamp(ofPath: path))
        #expect(stamp == LinkedDictionaryFileStamp(modifiedAt: Date(timeIntervalSince1970: 1_800_000_000), size: 21))
        #if !os(Windows)
        let link = root.appendingPathComponent("link.tsv")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: path))
        #expect(files.stamp(ofPath: link.path) == stamp)
        #expect(try files.read(path: link.path).entries.count == 1)
        #endif
    }

    @Test("ファイルを書き換えると次の確認で読み直し，削除すると空にする．ファイルは書き換えない")
    func followsFile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try write("words.tsv", "はじめ\tHajime IME\n", modifiedAt: 1_800_000_000)
        let store = FileLinkedDictionaryListStore(fileURL: root.appendingPathComponent("state/\(DefaultSettings.linkedDictionariesFileName)"))
        let dictionaries = LinkedDictionaries(store: store, files: files, now: { Date() })
        let id = try await dictionaries.add(path: path).id
        #expect(dictionaries.entries.map(\.word) == ["Hajime IME"])

        _ = try write("words.tsv", "はじめ\tHajime IME\nりんく\tリンク\n", modifiedAt: 1_800_000_060)
        dictionaries.refresh()
        await dictionaries.waitForCheck()
        #expect(dictionaries.entries.map(\.word) == ["Hajime IME", "リンク"])
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "はじめ\tHajime IME\nりんく\tリンク\n")

        try FileManager.default.removeItem(atPath: path)
        dictionaries.refresh()
        await dictionaries.waitForCheck()
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: id)?.failure == .missing)

        // 作り直すと，保存した一覧のファイルをメインスレッドの外で読んで単語を届ける
        _ = try write("words.tsv", "はじめ\tHajime IME\n")
        let restarted = LinkedDictionaries(store: store, files: files, now: { Date() })
        #expect(restarted.entries.isEmpty)
        await restarted.waitForCheck()
        #expect(restarted.entries.map(\.word) == ["Hajime IME"])
    }

    @Test("一覧を本人だけが読み書きできるファイルに保存し，読み直せる．壊れたファイルは空の一覧として読む")
    func listStore() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("state/\(DefaultSettings.linkedDictionariesFileName)")
        let store = FileLinkedDictionaryListStore(fileURL: url)
        #expect(store.load().isEmpty)
        let list = [LinkedDictionary(id: "a", path: "/words/a.tsv"), LinkedDictionary(id: "b", path: "/words/b.tsv", isEnabled: false)]
        try store.save(list)
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        #endif
        #expect(FileLinkedDictionaryListStore(fileURL: url).load() == list)
        try Data("{".utf8).write(to: url)
        #expect(store.load().isEmpty)
    }
}
