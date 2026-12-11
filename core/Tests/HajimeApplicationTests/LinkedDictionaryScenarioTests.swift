import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("リンクした辞書のファイルを読み，更新されたら読み直す")
struct LinkedDictionariesTests {
    private let path = "/words/work.tsv"
    private let first = [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME")]
    private let second = [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME"), UserDictionaryEntry(reading: "りんく", word: "リンク")]
    private let files = FakeLinkedDictionaryFiles()
    private let store = FakeLinkedDictionaryListStore()
    private let clock = TestClock()

    @MainActor
    private final class TestClock {
        var time = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func make() -> LinkedDictionaries {
        LinkedDictionaries(store: store, files: files, now: { [clock] in clock.time })
    }

    @Test("リンクするとファイルを読み，一覧を保存する．作り直すと保存した一覧から読む")
    func addAndReload() throws {
        files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let added = try dictionaries.add(path: path)
        #expect(dictionaries.entries == first)
        #expect(store.list == [added])
        #expect(dictionaries.status(of: added.id) == LinkedDictionaryStatus(lastReadAt: clock.time, entryCount: 1))
        #expect(make().entries == first)
    }

    @Test("更新時刻もサイズも変わらなければ読み直さない．どちらかが変われば読み直し，単語が変わったことを知らせる")
    func refreshOnChange() throws {
        files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try dictionaries.add(path: path).id
        var notified: [[UserDictionaryEntry]] = []
        dictionaries.observe { notified.append($0) }
        let reads = files.readCount

        dictionaries.refresh()
        #expect(files.readCount == reads)
        #expect(notified.isEmpty)

        clock.time += 60
        files.put(path, second, modifiedAt: 2)
        dictionaries.refresh()
        #expect(dictionaries.entries == second)
        #expect(notified == [second])
        #expect(dictionaries.status(of: id)?.lastReadAt == clock.time)

        // 更新時刻が同じでも，サイズが変われば読み直す
        files.put(path, first, modifiedAt: 2, size: 100)
        dictionaries.refresh()
        #expect(dictionaries.entries == first)

        // 読み直しても単語が同じなら知らせない
        files.put(path, first, modifiedAt: 3, size: 100)
        dictionaries.refresh()
        #expect(notified == [second, first])
    }

    @Test("今すぐ読み直すと，更新時刻もサイズも同じファイルも読み直す．無効な辞書は読まない")
    func reloadReadsUnchangedFiles() throws {
        files.put(path, first, modifiedAt: 1)
        files.put("/words/off.tsv", second, modifiedAt: 1)
        let dictionaries = make()
        let added = try dictionaries.add(path: path)
        let off = try dictionaries.add(path: "/words/off.tsv")
        try dictionaries.setEnabled(false, id: off.id)
        let count = files.readCount
        clock.time += 30
        dictionaries.reload()
        #expect(files.readCount == count + 1)
        #expect(dictionaries.status(of: added.id)?.lastReadAt == clock.time)
        #expect(dictionaries.entries == first)
        // 読めなくなっていたら，確認のときと同じく前回の内容を残して理由を記録する
        files.putFailure(path, .unreadable, modifiedAt: 1)
        dictionaries.reload()
        #expect(dictionaries.status(of: added.id)?.failure == .unreadable)
        #expect(dictionaries.entries == first)
    }

    @Test("ファイルが無くなったら単語を空にして理由を記録し，戻ったら読み直す")
    func missingFile() throws {
        files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try dictionaries.add(path: path).id
        files.files[path] = nil
        dictionaries.refresh()
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: id)?.failure == .missing)
        #expect(dictionaries.status(of: id)?.entryCount == 0)

        // 無いあいだは読み直さない
        let reads = files.readCount
        dictionaries.refresh()
        #expect(files.readCount == reads)

        files.put(path, first, modifiedAt: 1)
        dictionaries.refresh()
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == nil)
    }

    @Test("ファイルはあるのに読めないときは，前回の内容を残して理由を記録する", arguments: [LinkedDictionaryFailure.unreadable, .tooLarge])
    func keepsPreviousOnFailure(failure: LinkedDictionaryFailure) throws {
        files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try dictionaries.add(path: path).id
        files.putFailure(path, failure, modifiedAt: 2)
        dictionaries.refresh()
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == failure)
        #expect(dictionaries.status(of: id)?.entryCount == 1)

        files.put(path, second, modifiedAt: 3)
        dictionaries.refresh()
        #expect(dictionaries.entries == second)
        #expect(dictionaries.status(of: id)?.failure == nil)
    }

    @Test("単語が多すぎるファイルは使わず，前回の内容を残す．起動してすぐなら空のまま")
    func tooManyEntries() throws {
        let many = (0...DefaultSettings.maximumLinkedDictionaryEntries).map { UserDictionaryEntry(reading: "あ", word: "語\($0)") }
        files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try dictionaries.add(path: path).id
        files.put(path, many, modifiedAt: 2)
        dictionaries.refresh()
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == .tooManyEntries)

        let restarted = make()
        #expect(restarted.entries.isEmpty)
        #expect(restarted.status(of: id)?.failure == .tooManyEntries)
    }

    @Test("開けなかったファイルは，更新時刻が変わらなくても次の確認で読み直す")
    func retriesUnreadable() throws {
        files.putFailure(path, .unreadable, modifiedAt: 1)
        let dictionaries = make()
        let id = try dictionaries.add(path: path).id
        #expect(dictionaries.status(of: id)?.failure == .unreadable)
        // 権限を直しても更新時刻は変わらない
        files.files[path]?.result = .success(LinkedDictionaryContent(entries: first))
        dictionaries.refresh()
        #expect(dictionaries.entries == first)
    }

    @Test("無効にした辞書の単語は使わず，有効に戻すと読み直す．リンクを外すと単語も一覧から消える")
    func disableAndRemove() throws {
        files.put(path, first, modifiedAt: 1)
        files.put("/words/other.tsv", [second[1]], modifiedAt: 1)
        let dictionaries = make()
        let work = try dictionaries.add(path: path)
        let other = try dictionaries.add(path: "/words/other.tsv")
        #expect(dictionaries.entries == second)

        try dictionaries.setEnabled(false, id: work.id)
        #expect(dictionaries.entries == [second[1]])
        #expect(store.list.first?.isEnabled == false)
        try dictionaries.setEnabled(true, id: work.id)
        #expect(dictionaries.entries == second)

        try dictionaries.remove(id: other.id)
        #expect(dictionaries.entries == first)
        #expect(store.list.map(\.id) == [work.id])
        #expect(dictionaries.status(of: other.id) == nil)
    }

    @Test("使えないパス・リンク済みのパス・上限を超える数・一覧に無い id は断り，保存に失敗したら一覧を変えない")
    func editFailures() throws {
        let dictionaries = make()
        #expect(throws: LinkedDictionaries.EditFailure.invalidPath) { try dictionaries.add(path: "words.tsv") }
        #expect(throws: LinkedDictionaries.EditFailure.unknownDictionary) { try dictionaries.remove(id: "none") }
        #expect(throws: LinkedDictionaries.EditFailure.unknownDictionary) { try dictionaries.setEnabled(false, id: "none") }

        store.failsToSave = true
        #expect(throws: LinkedDictionaries.EditFailure.writeFailed) { try dictionaries.add(path: path) }
        #expect(dictionaries.dictionaries.isEmpty)
        store.failsToSave = false

        // まだ無いファイルもリンクでき，理由が状態に残る
        let added = try dictionaries.add(path: path)
        #expect(dictionaries.status(of: added.id)?.failure == .missing)
        #expect(throws: LinkedDictionaries.EditFailure.alreadyLinked) { try dictionaries.add(path: path) }
        for index in 1..<DefaultSettings.maximumLinkedDictionaries { try dictionaries.add(path: "/words/\(index).tsv") }
        #expect(throws: LinkedDictionaries.EditFailure.tooMany) { try dictionaries.add(path: "/words/more.tsv") }
    }
}

@MainActor
@Suite("リンクした辞書の単語を変換の候補に出す")
struct LinkedDictionaryConverterTests {
    private let path = "/words/work.tsv"
    private let files = FakeLinkedDictionaryFiles()

    private func make(user: [UserDictionaryEntry] = []) throws -> (SupplementedConverter, LinkedDictionaries) {
        var settings = Settings()
        settings.userDictionary = user
        let linked = LinkedDictionaries(store: FakeLinkedDictionaryListStore(), files: files, now: { Date(timeIntervalSince1970: 0) })
        try linked.add(path: path)
        let base = FakeConverter(["はじめ": [("始め", nil)], "gh": [("gh", nil)]])
        return (SupplementedConverter(base, settings: FakeSettings(settings), calendar: FakeCalendar(), linkedDictionaries: linked), linked)
    }

    @Test("読みが一致する単語を，ユーザー辞書の語と同じく先頭に出す．英字の読みとコメントも同じに扱う")
    func candidates() throws {
        files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "製品名"), UserDictionaryEntry(reading: "gh", word: "GitHub")],
                  modifiedAt: 1)
        let (converter, _) = try make()
        let candidates = converter.candidates(for: "はじめ")
        #expect(candidates.map(\.text) == ["Hajime IME", "始め"])
        #expect(candidates.first?.origin == .userDictionary)
        #expect(candidates.first?.comment == "製品名")
        #expect(converter.candidates(for: "gh").first?.text == "GitHub")
    }

    @Test("ユーザー辞書の語を先に並べ，同じ読みと単語はユーザー辞書のコメントを使う")
    func userDictionaryFirst() throws {
        files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "初め"), UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "リンク")],
                  modifiedAt: 1)
        let (converter, _) = try make(user: [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "ユーザー辞書")])
        let candidates = converter.candidates(for: "はじめ")
        #expect(candidates.map(\.text) == ["Hajime IME", "初め", "始め"])
        #expect(candidates.first?.comment == "ユーザー辞書")
    }

    @Test("ファイルが更新されたら，次の変換から新しい単語を出す")
    func reflectsUpdate() throws {
        files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME")], modifiedAt: 1)
        let (converter, linked) = try make()
        #expect(converter.candidates(for: "はじめ").first?.text == "Hajime IME")
        files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "一")], modifiedAt: 2)
        linked.refresh()
        #expect(converter.candidates(for: "はじめ").map(\.text) == ["一", "始め"])
    }
}
