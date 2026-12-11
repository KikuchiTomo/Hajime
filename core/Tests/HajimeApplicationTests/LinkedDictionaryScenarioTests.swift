import Foundation
@testable import HajimeApplication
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

    /// ファイルを待つ時間の上限は，機械が混んでいても過ぎない長さにする(上限の動きは makeImpatient で確かめる)
    private func make() -> LinkedDictionaries {
        LinkedDictionaries(store: store, files: files, now: { [clock] in clock.time }, fileTimeout: 3600)
    }

    /// ファイルを待つ時間の上限を短くしたもの．hold したファイルは必ず上限を過ぎる．
    /// 機械が混んでいると hold していないファイルも上限を過ぎることがあるので，読めたことは refreshUntilRead で確認する
    private func makeImpatient() -> LinkedDictionaries {
        LinkedDictionaries(store: store, files: files, now: { [clock] in clock.time }, fileTimeout: 0.2)
    }

    /// どの辞書も読めるまで，少し待っては確認を繰り返す
    private func refreshUntilRead(_ dictionaries: LinkedDictionaries, ids: [String]) async {
        for _ in 0..<100 where ids.contains(where: { dictionaries.status(of: $0)?.failure != nil }) {
            try? await Task.sleep(for: .milliseconds(10))
            await refresh(dictionaries)
        }
    }

    /// 確認を始めて，終わるまで待つ
    private func refresh(_ dictionaries: LinkedDictionaries) async {
        dictionaries.refresh()
        await dictionaries.waitForCheck()
    }

    /// 確認を始めて，hold したファイルの確認で止まるまで待つ
    private func refreshUntilHeld(_ dictionaries: LinkedDictionaries, at path: String) async {
        dictionaries.refresh()
        while await !files.isHolding(path) { await Task.yield() }
    }

    @Test("リンクするとファイルを読み，一覧を保存する．作り直すと保存した一覧から読む")
    func addAndReload() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let added = try await dictionaries.add(path: path)
        #expect(dictionaries.entries == first)
        #expect(store.list == [added])
        #expect(dictionaries.status(of: added.id) == LinkedDictionaryStatus(lastReadAt: clock.time, entryCount: 1))
        let restarted = make()
        await restarted.waitForCheck()
        #expect(restarted.entries == first)
    }

    @Test("作り直したときはファイルを読むのを待たず，単語を空で始める．読めた単語は observe の処理に届く")
    func startsEmpty() async throws {
        await files.put(path, first, modifiedAt: 1)
        store.list = [LinkedDictionary(id: "work", path: path)]
        let dictionaries = make()
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: "work") == LinkedDictionaryStatus())
        var notified: [[UserDictionaryEntry]] = []
        dictionaries.observe { notified.append($0) }
        await dictionaries.waitForCheck()
        #expect(notified == [first])
        #expect(dictionaries.entries == first)
    }

    @Test("更新時刻もサイズも変わらなければ読み直さない．どちらかが変われば読み直し，単語が変わったことを知らせる")
    func refreshOnChange() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        var notified: [[UserDictionaryEntry]] = []
        dictionaries.observe { notified.append($0) }
        let reads = await files.readCount

        await refresh(dictionaries)
        #expect(await files.readCount == reads)
        #expect(notified.isEmpty)

        clock.time += 60
        await files.put(path, second, modifiedAt: 2)
        await refresh(dictionaries)
        #expect(dictionaries.entries == second)
        #expect(notified == [second])
        #expect(dictionaries.status(of: id)?.lastReadAt == clock.time)

        // 更新時刻が同じでも，サイズが変われば読み直す
        await files.put(path, first, modifiedAt: 2, size: 100)
        await refresh(dictionaries)
        #expect(dictionaries.entries == first)

        // 読み直しても単語が同じなら知らせない
        await files.put(path, first, modifiedAt: 3, size: 100)
        await refresh(dictionaries)
        #expect(notified == [second, first])
    }

    @Test("今すぐ読み直すと，更新時刻もサイズも同じファイルも読み直す．無効な辞書は読まない")
    func reloadReadsUnchangedFiles() async throws {
        await files.put(path, first, modifiedAt: 1)
        await files.put("/words/off.tsv", second, modifiedAt: 1)
        let dictionaries = make()
        let added = try await dictionaries.add(path: path)
        let off = try await dictionaries.add(path: "/words/off.tsv")
        try await dictionaries.setEnabled(false, id: off.id)
        let count = await files.readCount
        clock.time += 30
        await dictionaries.reload()
        #expect(await files.readCount == count + 1)
        #expect(dictionaries.status(of: added.id)?.lastReadAt == clock.time)
        #expect(dictionaries.entries == first)
        // 読めなくなっていたら，確認のときと同じく前回の内容を残して理由を記録する
        await files.putFailure(path, .unreadable, modifiedAt: 1)
        await dictionaries.reload()
        #expect(dictionaries.status(of: added.id)?.failure == .unreadable)
        #expect(dictionaries.entries == first)
    }

    @Test("ファイルが無くなったら単語を空にして理由を記録し，戻ったら読み直す")
    func missingFile() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        await files.remove(path)
        await refresh(dictionaries)
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: id)?.failure == .missing)
        #expect(dictionaries.status(of: id)?.entryCount == 0)

        // 無いあいだは読み直さない
        let reads = await files.readCount
        await refresh(dictionaries)
        #expect(await files.readCount == reads)

        await files.put(path, first, modifiedAt: 1)
        await refresh(dictionaries)
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == nil)
    }

    @Test("ファイルはあるのに読めないときは，前回の内容を残して理由を記録する", arguments: [LinkedDictionaryFailure.unreadable, .tooLarge])
    func keepsPreviousOnFailure(failure: LinkedDictionaryFailure) async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        await files.putFailure(path, failure, modifiedAt: 2)
        await refresh(dictionaries)
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == failure)
        #expect(dictionaries.status(of: id)?.entryCount == 1)

        await files.put(path, second, modifiedAt: 3)
        await refresh(dictionaries)
        #expect(dictionaries.entries == second)
        #expect(dictionaries.status(of: id)?.failure == nil)
    }

    @Test("単語が多すぎるファイルは使わず，前回の内容を残す．起動してすぐなら空のまま")
    func tooManyEntries() async throws {
        let many = (0...DefaultSettings.maximumLinkedDictionaryEntries).map { UserDictionaryEntry(reading: "あ", word: "語\($0)") }
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        await files.put(path, many, modifiedAt: 2)
        await refresh(dictionaries)
        #expect(dictionaries.entries == first)
        #expect(dictionaries.status(of: id)?.failure == .tooManyEntries)

        let restarted = make()
        await restarted.waitForCheck()
        #expect(restarted.entries.isEmpty)
        #expect(restarted.status(of: id)?.failure == .tooManyEntries)
    }

    @Test("単語の数が上限ちょうどのファイルは読め，1 個多いと読まない")
    func entryLimit() async throws {
        let limit = DefaultSettings.maximumLinkedDictionaryEntries
        let most = (0..<limit).map { UserDictionaryEntry(reading: "あ", word: "語\($0)") }
        await files.put(path, most, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        #expect(dictionaries.status(of: id) == LinkedDictionaryStatus(lastReadAt: clock.time, entryCount: limit))
        #expect(dictionaries.entries.count == limit)

        await files.put(path, most + [UserDictionaryEntry(reading: "あ", word: "語\(limit)")], modifiedAt: 2)
        await refresh(dictionaries)
        #expect(dictionaries.status(of: id)?.failure == .tooManyEntries)
        #expect(dictionaries.entries.count == limit)
    }

    @Test("開けなかったファイルは，更新時刻が変わらなくても次の確認で読み直す")
    func retriesUnreadable() async throws {
        await files.putFailure(path, .unreadable, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        #expect(dictionaries.status(of: id)?.failure == .unreadable)
        // 権限を直しても更新時刻は変わらない
        await files.makeReadable(path, first)
        await refresh(dictionaries)
        #expect(dictionaries.entries == first)
    }

    @Test("無効にした辞書の単語は使わず，有効に戻すと読み直す．リンクを外すと単語も一覧から消える")
    func disableAndRemove() async throws {
        await files.put(path, first, modifiedAt: 1)
        await files.put("/words/other.tsv", [second[1]], modifiedAt: 1)
        let dictionaries = make()
        let work = try await dictionaries.add(path: path)
        let other = try await dictionaries.add(path: "/words/other.tsv")
        #expect(dictionaries.entries == second)

        try await dictionaries.setEnabled(false, id: work.id)
        #expect(dictionaries.entries == [second[1]])
        #expect(store.list.first?.isEnabled == false)
        #expect(dictionaries.status(of: work.id) == LinkedDictionaryStatus())
        // 無効にするときと，無効なあいだの確認では，そのファイルに触れない
        let stamps = await files.stampCount(of: path)
        await refresh(dictionaries)
        #expect(await files.stampCount(of: path) == stamps)
        try await dictionaries.setEnabled(true, id: work.id)
        #expect(dictionaries.entries == second)

        try dictionaries.remove(id: other.id)
        #expect(dictionaries.entries == first)
        #expect(store.list.map(\.id) == [work.id])
        #expect(dictionaries.status(of: other.id) == nil)
    }

    @Test("使えないパス・リンク済みのパス・上限を超える数・一覧に無い id は断り，保存に失敗したら一覧を変えない")
    func editFailures() async throws {
        let dictionaries = make()
        await #expect(throws: LinkedDictionaries.EditFailure.invalidPath) { try await dictionaries.add(path: "words.tsv") }
        #expect(throws: LinkedDictionaries.EditFailure.unknownDictionary) { try dictionaries.remove(id: "none") }
        await #expect(throws: LinkedDictionaries.EditFailure.unknownDictionary) { try await dictionaries.setEnabled(false, id: "none") }

        store.failsToSave = true
        await #expect(throws: LinkedDictionaries.EditFailure.writeFailed) { try await dictionaries.add(path: path) }
        #expect(dictionaries.dictionaries.isEmpty)
        store.failsToSave = false

        // まだ無いファイルもリンクでき，理由が状態に残る
        let added = try await dictionaries.add(path: path)
        #expect(dictionaries.status(of: added.id)?.failure == .missing)
        await #expect(throws: LinkedDictionaries.EditFailure.alreadyLinked) { try await dictionaries.add(path: path) }

        // 有効と無効の切り替えを保存できなければ，一覧も単語も変えない
        await files.put(path, first, modifiedAt: 1)
        await refresh(dictionaries)
        store.failsToSave = true
        await #expect(throws: LinkedDictionaries.EditFailure.writeFailed) { try await dictionaries.setEnabled(false, id: added.id) }
        #expect(dictionaries.dictionaries == [added])
        #expect(dictionaries.entries == first)
        store.failsToSave = false

        for index in 1..<DefaultSettings.maximumLinkedDictionaries { try await dictionaries.add(path: "/words/\(index).tsv") }
        await #expect(throws: LinkedDictionaries.EditFailure.tooMany) { try await dictionaries.add(path: "/words/more.tsv") }
    }

    @Test("パスの長さが上限ちょうどならリンクでき，1 バイト長いと断る")
    func pathLimit() async throws {
        let limit = DefaultSettings.maximumLinkedDictionaryPathBytes
        let longest = "/" + String(repeating: "a", count: limit - 1)
        let dictionaries = make()
        await #expect(throws: LinkedDictionaries.EditFailure.invalidPath) { try await dictionaries.add(path: longest + "a") }
        #expect(dictionaries.dictionaries.isEmpty)
        let added = try await dictionaries.add(path: longest)
        #expect(store.list == [added])
    }

    @Test("前の確認が終わっていなければ，次の確認は何もしない")
    func skipsWhileChecking() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        try await dictionaries.add(path: path)
        await files.put(path, second, modifiedAt: 2)
        await files.hold(path)
        let stamps = await files.stampCount(of: path)
        await refreshUntilHeld(dictionaries, at: path)
        // 確認しているあいだも，前の単語をそのまま使える
        #expect(dictionaries.entries == first)
        dictionaries.refresh()
        dictionaries.refresh()
        await files.release(path)
        await dictionaries.waitForCheck()
        #expect(await files.stampCount(of: path) == stamps + 1)
        #expect(dictionaries.entries == second)
    }

    @Test("時間の上限まで待っても返らないファイルは，読めない扱いにして前回の内容を残す．返るまでは確認せず，返ったら次の確認で読み直す")
    func givesUpOnStuckFile() async throws {
        let otherPath = "/words/other.tsv"
        await files.put(path, first, modifiedAt: 1)
        await files.put(otherPath, [second[1]], modifiedAt: 1)
        let dictionaries = makeImpatient()
        let id = try await dictionaries.add(path: path).id
        let other = try await dictionaries.add(path: otherPath)
        await refreshUntilRead(dictionaries, ids: [id, other.id])
        #expect(dictionaries.entries == second)

        await files.put(path, [first[0], second[1]], modifiedAt: 2)
        await files.put(otherPath, [], modifiedAt: 2)
        await files.hold(path)
        clock.time += 60
        await refresh(dictionaries)
        #expect(dictionaries.status(of: id) == LinkedDictionaryStatus(lastReadAt: clock.time, failure: .unreadable, entryCount: 1))
        // 返らないファイルがあっても，ほかの辞書は確認する
        await refreshUntilRead(dictionaries, ids: [other.id])
        #expect(dictionaries.status(of: other.id) == LinkedDictionaryStatus(lastReadAt: clock.time, entryCount: 0))
        #expect(dictionaries.entries == first)

        // 止められない読み込みを積まないよう，返るまで同じファイルの確認を始めない
        let stamps = await files.stampCount(of: path)
        await refresh(dictionaries)
        await dictionaries.reload()
        #expect(await files.stampCount(of: path) == stamps)
        #expect(dictionaries.status(of: id)?.failure == .unreadable)
        #expect(dictionaries.entries == first)

        await files.release(path)
        await dictionaries.waitForPendingFiles()
        // 遅れて返った結果は使わず，次の確認で読み直す
        #expect(dictionaries.entries == first)
        await refreshUntilRead(dictionaries, ids: [id])
        #expect(dictionaries.status(of: id) == LinkedDictionaryStatus(lastReadAt: clock.time, entryCount: 2))
        #expect(dictionaries.entries == [first[0], second[1]])
    }

    @Test("時間の上限まで待っても読めないファイルも，リンクはして読めない理由を残す")
    func addsStuckFile() async throws {
        await files.put(path, first, modifiedAt: 1)
        await files.hold(path)
        let dictionaries = makeImpatient()
        let added = try await dictionaries.add(path: path)
        #expect(store.list == [added])
        #expect(dictionaries.status(of: added.id) == LinkedDictionaryStatus(lastReadAt: clock.time, failure: .unreadable))
        #expect(dictionaries.entries.isEmpty)
        await files.release(path)
        await dictionaries.waitForPendingFiles()
        await refreshUntilRead(dictionaries, ids: [added.id])
        #expect(dictionaries.entries == first)
    }

    @Test("確認しているあいだにリンクを外した辞書には，届いた結果を反映しない")
    func removedWhileChecking() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        var notified: [[UserDictionaryEntry]] = []
        dictionaries.observe { notified.append($0) }
        await files.put(path, second, modifiedAt: 2)
        await files.hold(path)
        await refreshUntilHeld(dictionaries, at: path)
        try dictionaries.remove(id: id)
        await files.release(path)
        await dictionaries.waitForCheck()
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: id) == nil)
        #expect(notified == [[]])
    }

    @Test("確認しているあいだに無効にした辞書には，届いた結果を反映しない．有効に戻すと読み直す")
    func disabledWhileChecking() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        await files.put(path, second, modifiedAt: 2)
        await files.hold(path)
        await refreshUntilHeld(dictionaries, at: path)
        try await dictionaries.setEnabled(false, id: id)
        await files.release(path)
        await dictionaries.waitForCheck()
        #expect(dictionaries.entries.isEmpty)
        #expect(dictionaries.status(of: id) == LinkedDictionaryStatus())
        try await dictionaries.setEnabled(true, id: id)
        #expect(dictionaries.entries == second)
    }

    @Test("確認しているあいだにリンクを外して別のファイルをリンクしても，前のファイルの結果は混ざらない")
    func replacedWhileChecking() async throws {
        let otherPath = "/words/other.tsv"
        await files.put(path, first, modifiedAt: 1)
        await files.put(otherPath, [second[1]], modifiedAt: 1)
        let dictionaries = make()
        let id = try await dictionaries.add(path: path).id
        await files.put(path, second, modifiedAt: 2)
        await files.hold(path)
        await refreshUntilHeld(dictionaries, at: path)
        try dictionaries.remove(id: id)
        let other = try await dictionaries.add(path: otherPath)
        // 同じパスをリンクし直したときは，前の確認が返るまで読まず，読めない理由を残す
        let again = try await dictionaries.add(path: path)
        #expect(dictionaries.status(of: again.id)?.failure == .unreadable)
        #expect(dictionaries.entries == [second[1]])
        await files.release(path)
        await dictionaries.waitForCheck()
        await dictionaries.waitForPendingFiles()
        // 外した辞書に向けて読んだ結果は，リンクし直した辞書にも入れない
        #expect(dictionaries.entries == [second[1]])
        #expect(dictionaries.dictionaries.map(\.id) == [other.id, again.id])
        await refresh(dictionaries)
        #expect(dictionaries.status(of: again.id)?.failure == nil)
        #expect(dictionaries.entries == [second[1], second[0]])
    }

    @Test("確認が動いているあいだに読み直しを頼むと，終わるのを待ってから読み直す")
    func reloadWaitsForCheck() async throws {
        await files.put(path, first, modifiedAt: 1)
        let dictionaries = make()
        try await dictionaries.add(path: path)
        await files.hold(path)
        await refreshUntilHeld(dictionaries, at: path)
        let reads = await files.readCount
        let reloading = Task { await dictionaries.reload() }
        await Task.yield()
        #expect(await files.readCount == reads)
        await files.release(path)
        await reloading.value
        // 動いていた確認は更新が無いので読まず，読み直しで 1 回読む
        #expect(await files.readCount == reads + 1)
        #expect(dictionaries.entries == first)
    }
}

@MainActor
@Suite("リンクした辞書の単語を変換の候補に出す")
struct LinkedDictionaryConverterTests {
    private let path = "/words/work.tsv"
    private let files = FakeLinkedDictionaryFiles()

    private func make(user: [UserDictionaryEntry] = []) async throws -> (SupplementedConverter, LinkedDictionaries) {
        var settings = Settings()
        settings.userDictionary = user
        let linked = LinkedDictionaries(store: FakeLinkedDictionaryListStore(), files: files, now: { Date(timeIntervalSince1970: 0) })
        try await linked.add(path: path)
        let base = FakeConverter(["はじめ": [("始め", nil)], "gh": [("gh", nil)]])
        return (SupplementedConverter(base, settings: FakeSettings(settings), calendar: FakeCalendar(), linkedDictionaries: linked), linked)
    }

    @Test("読みが一致する単語を，ユーザー辞書の語と同じく先頭に出す．英字の読みとコメントも同じに扱う")
    func candidates() async throws {
        await files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "製品名"), UserDictionaryEntry(reading: "gh", word: "GitHub")],
                  modifiedAt: 1)
        let (converter, _) = try await make()
        let candidates = converter.candidates(for: "はじめ")
        #expect(candidates.map(\.text) == ["Hajime IME", "始め"])
        #expect(candidates.first?.origin == .userDictionary)
        #expect(candidates.first?.comment == "製品名")
        #expect(converter.candidates(for: "gh").first?.text == "GitHub")
    }

    @Test("ユーザー辞書の語を先に並べ，同じ読みと単語はユーザー辞書のコメントを使う")
    func userDictionaryFirst() async throws {
        await files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "初め"), UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "リンク")],
                  modifiedAt: 1)
        let (converter, _) = try await make(user: [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "ユーザー辞書")])
        let candidates = converter.candidates(for: "はじめ")
        #expect(candidates.map(\.text) == ["Hajime IME", "初め", "始め"])
        #expect(candidates.first?.comment == "ユーザー辞書")
    }

    @Test("ファイルが更新されたら，次の変換から新しい単語を出す")
    func reflectsUpdate() async throws {
        await files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME")], modifiedAt: 1)
        let (converter, linked) = try await make()
        #expect(converter.candidates(for: "はじめ").first?.text == "Hajime IME")
        await files.put(path, [UserDictionaryEntry(reading: "はじめ", word: "一")], modifiedAt: 2)
        linked.refresh()
        await linked.waitForCheck()
        #expect(converter.candidates(for: "はじめ").map(\.text) == ["一", "始め"])
    }
}
