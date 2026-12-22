import Foundation
import HajimeDomain
import HajimePersistence
import Testing

@Suite("設定の保存")
@MainActor
struct FileSettingsStoreTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("hajime-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    @Test("ファイルが無ければ既定値")
    func defaults() {
        #expect(FileSettingsStore(fileURL: temporaryFile()).current == DefaultSettings.settings)
    }

    @Test("保存した設定を読み直せ，本人だけが読み書きできる")
    func roundTrip() throws {
        let url = temporaryFile()
        let store = FileSettingsStore(fileURL: url)
        try store.update { $0.liveConversion = false }
        try store.update { $0.yenKey = .alwaysYen }
        #expect(FileSettingsStore(fileURL: url).current.liveConversion == false)
        #expect(FileSettingsStore(fileURL: url).current.yenKey == .alwaysYen)
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        #endif
    }

    @Test("学習の一時停止は設定のファイルに書かず，ファイルを読み直しても残り，再起動で戻る")
    func learningPauseIsNotStored() throws {
        let url = temporaryFile()
        let store = FileSettingsStore(fileURL: url)
        try store.update { $0.liveConversion = false }
        let written = try Data(contentsOf: url)
        var changes = 0
        store.observe { _ in changes += 1 }
        try store.update { $0.learningPaused = true }
        #expect(store.current.learningPaused)
        #expect(changes == 1)
        // 一時停止だけが変わったときは，ファイルを書き換えない
        #expect(try Data(contentsOf: url) == written)
        // 別の設定を変えて書いても，ファイルには一時停止が入らず，止めたままにする
        try store.update { $0.yenKey = .alwaysYen }
        store.reload()
        #expect(store.current.learningPaused)
        #expect(FileSettingsStore(fileURL: url).current.learningPaused == false)
        #expect(FileSettingsStore(fileURL: url).current.yenKey == .alwaysYen)
    }

    @Test("カスタムテーマの色を変えて保存すると，settings.json の customThemes に #RRGGBB で書き，読み直せる")
    func customThemeColor() throws {
        let url = temporaryFile()
        let store = FileSettingsStore(fileURL: url)
        let white = HexColor("#FFFFFF")!
        let theme = CustomTheme(id: "sunset", name: "夕焼け", base: .automatic, surface: white, text: HexColor("#000000")!,
                                textMuted: HexColor("#767676")!, selection: HexColor("#0057D9")!, selectionText: white,
                                correction: HexColor("#808080")!, line: HexColor("#CCCCCC")!)
        var next = store.current
        try next.saveCustomTheme(theme)
        try store.update { $0 = next }

        // 編集の画面で文字の色を選び直して保存する(CustomThemeEditor と同じ手順)
        var edited = try #require(store.current.activeCustomTheme)
        edited.text = HexColor(srgbRed: 0.2, green: 0.4, blue: 0.6)
        next = store.current
        try next.saveCustomTheme(edited)
        try store.update { $0 = next }

        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let themes = try #require(json["customThemes"] as? [[String: Any]])
        #expect(themes.count == 1)
        #expect(themes.first?["text"] as? String == "#336699")
        #expect(themes.first?["surface"] as? String == "#FFFFFF")
        #expect(json["customThemeID"] as? String == "sunset")
        #expect(FileSettingsStore(fileURL: url).current.activeCustomTheme?.text == HexColor("#336699"))
    }

    @Test("設定のファイルが無いとき，初めて使う人は今の既定，前から使っている人は前の既定で始め，次の起動でも変わらない", arguments: [false, true])
    func firstUse(hasUsedBefore: Bool) {
        let url = temporaryFile()
        let store = FileSettingsStore(fileURL: url)
        store.prepareFirstUse(hasUsedBefore: hasUsedBefore)
        let expected = hasUsedBefore ? SettingsSchema.settingsForReturningUser() : DefaultSettings.settings
        #expect(store.current == expected)
        // 2 度目の起動では学習のデータができているが，書いておいたファイルを使う
        let again = FileSettingsStore(fileURL: url)
        again.prepareFirstUse(hasUsedBefore: true)
        #expect(again.current == expected)
    }

    @Test("設定のファイルがあれば上書きせず，壊れていて脇に置いたときは，今の既定で始めて次の起動でも変わらない")
    func firstUseKeepsFile() throws {
        let saved = temporaryFile()
        try FileSettingsStore(fileURL: saved).update { $0.liveConversion = false }
        let store = FileSettingsStore(fileURL: saved)
        store.prepareFirstUse(hasUsedBefore: true)
        #expect(!store.current.liveConversion)
        let broken = temporaryFile()
        try FileManager.default.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken)
        let restarted = FileSettingsStore(fileURL: broken)
        restarted.prepareFirstUse(hasUsedBefore: true)
        #expect(restarted.current == DefaultSettings.settings)
        #expect(restarted.setAsideFile != nil)
        // 次に起動したときも，前の既定に変わらない
        let again = FileSettingsStore(fileURL: broken)
        again.prepareFirstUse(hasUsedBefore: true)
        #expect(again.current == DefaultSettings.settings)
    }

    @Test("壊れたファイルなら既定値で始める")
    func broken() throws {
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: url)
        #expect(FileSettingsStore(fileURL: url).current == DefaultSettings.settings)
    }

    @Test("大きすぎるファイルは読まない")
    func tooLarge() throws {
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x20, count: DefaultSettings.maximumSettingsFileBytes + 1).write(to: url)
        #expect(FileSettingsStore(fileURL: url).current == DefaultSettings.settings)
    }

    @Test("読めないファイルは脇に置き，既定値で上書きして消さない")
    func unreadableFileIsKept() throws {
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("壊れた設定".utf8).write(to: url)
        let store = FileSettingsStore(fileURL: url)
        #expect(store.current == DefaultSettings.settings)
        let kept = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).filter { $0.contains("unreadable") }
        #expect(kept.count == 1)
    }

    @Test("ユーザー辞書を上限いっぱいに登録しても，保存して読み直せる")
    func largestDictionary() throws {
        let url = temporaryFile()
        let store = FileSettingsStore(fileURL: url)
        let reading = String(repeating: "あ", count: DefaultSettings.maximumUserDictionaryReadingLength - 5)
        let word = String(repeating: "𠀋", count: DefaultSettings.maximumUserDictionaryWordLength)
        try store.update { settings in
            settings.userDictionary = (0..<DefaultSettings.maximumUserDictionaryEntries).map {
                UserDictionaryEntry(reading: reading + String(String($0).map { "あいうえおかきくけこ".map { $0 }[Int(String($0))!] }), word: word)
            }
        }
        #expect(FileSettingsStore(fileURL: url).current.userDictionary.count == DefaultSettings.maximumUserDictionaryEntries)
    }

    @Test("変更を知らせる")
    func observe() throws {
        let store = FileSettingsStore(fileURL: temporaryFile())
        var received: Settings?
        store.observe { received = $0 }
        try store.update { $0.liveConversion = false }
        #expect(received?.liveConversion == false)
    }
}

@Suite("設定の読み込みの強さ")
@MainActor
struct SettingsRobustnessTests {
    @Test("ユーザー辞書の崩れた語だけを飛ばし，ほかの語は残す")
    func lossyDictionary() throws {
        let json = #"{"userDictionary": [{"reading": "あ", "word": "亜"}, {"reading": 1}, {"reading": "い", "word": "井"}]}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(settings.userDictionary.map(\.word) == ["亜", "井"])
    }

    @Test("シンボリックリンクの先が上限を超えるファイルは読まない")
    func symlinkSize() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("big.txt")
        try Data(count: DefaultSettings.maximumUserDictionaryFileBytes + 10).write(to: target)
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: UserDictionaryFile.FileError.fileTooLarge(maximumBytes: DefaultSettings.maximumUserDictionaryFileBytes)) {
            try UserDictionaryFile.read(from: link)
        }
    }

    @Test("読めなかったファイルを脇に置いたことを知らせる")
    func reportsSetAside() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-aside-\(UUID().uuidString)/settings.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try Data("{".utf8).write(to: url)
        #expect(FileSettingsStore(fileURL: url).setAsideFile != nil)
        #expect(FileSettingsStore(fileURL: url).setAsideFile == nil)
    }
}

#if !os(Windows)
@Suite("FIFO を読もうとして止まらない")
@MainActor
struct ProtectedFileFIFOTests {
    @Test("設定のファイルとユーザー辞書の取り込みで，FIFO は読まずに断る")
    func fifo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-fifo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        #expect(mkfifo(settings.path, 0o600) == 0)
        #expect(FileSettingsStore(fileURL: settings).current == DefaultSettings.settings)
        let dictionary = directory.appendingPathComponent("dictionary.txt")
        #expect(mkfifo(dictionary.path, 0o600) == 0)
        #expect(throws: (any Error).self) { try UserDictionaryFile.read(from: dictionary) }
    }
}
#endif
