import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@Suite("コマンド(hajime-ime)の結果")
struct ControlCommandRunnerTests {
    private let host = FakeControlHost()

    private func run(_ arguments: String...) -> ControlResult {
        ControlCommandRunner(ports: host.ports, version: "1.2.3").run(arguments)
    }

    // MARK: - 入力モード

    @Test("R-40: 入力モードを読み，切り替え，反転する")
    func mode() {
        #expect(run("mode") == ControlResult(output: ["japanese"]))
        #expect(run("mode", "direct") == ControlResult())
        #expect(run("mode") == ControlResult(output: ["direct"]))
        #expect(run("mode", "toggle") == ControlResult())
        #expect(host.mode == .japanese)
        #expect(run("mode", "toggle") == ControlResult())
        #expect(host.mode == .direct)
    }

    @Test("R-40: 動いていないときと，今の入力先で使われていないときを，終了コードで見分けられる")
    func unavailable() {
        host.mode = nil
        #expect(run("mode").exitCode == .notActive)
        #expect(run("mode", "japanese").exitCode == .notActive)
        #expect(run("mode", "toggle").exitCode == .notActive)
        host.isRunning = false
        for arguments in [["mode"], ["mode", "direct"], ["settings", "list"], ["dictionary", "list"]] {
            let result = ControlCommandRunner(ports: host.ports, version: "").run(arguments)
            #expect(result.exitCode == .notRunning)
            #expect(result.output.isEmpty)
            #expect(!result.errors.isEmpty)
        }
    }

    // MARK: - 動いているか

    @Test("R-40: 状態を，人が読む行と JSON で書く")
    func status() {
        #expect(run("status") == ControlResult(output: ["running\ttrue", "version\t9.9.9", "mode\tjapanese"]))
        #expect(run("status", "--json") == ControlResult(output: [#"{"mode":"japanese","running":true,"version":"9.9.9"}"#]))
        host.mode = nil
        #expect(run("status", "--json") == ControlResult(output: [#"{"mode":null,"running":true,"version":"9.9.9"}"#]))
    }

    @Test("R-40: 動いていないことも，標準出力と終了コードの両方で分かる")
    func statusWhenStopped() {
        host.isRunning = false
        #expect(run("status", "--json") == ControlResult(output: [#"{"mode":null,"running":false,"version":null}"#], exitCode: .notRunning))
    }

    @Test("バージョンと説明は，動いていなくても出す")
    func versionAndHelp() {
        host.isRunning = false
        #expect(run("version") == ControlResult(output: ["1.2.3"]))
        #expect(run("help").exitCode == .success)
        #expect(run().exitCode == .usage)
    }

    // MARK: - 設定

    @Test("R-40: 設定の一覧には，ユーザー辞書の語などの中身を出さない")
    func listsSettings() {
        host.settings = ["theme": .string("glass"), "liveConversion": .bool(true), "candidateFontSize": .number(16),
                         "userDictionary": .array([.object(["word": .string("秘密")])])]
        #expect(run("settings", "list").output == ["candidateFontSize\t16", "liveConversion\ttrue", "theme\tglass", "userDictionary"])
        #expect(run("settings", "list", "--json").output == [#"{"candidateFontSize":16,"liveConversion":true,"theme":"glass"}"#])
    }

    @Test("R-40: 設定を 1 つ読む")
    func readsSetting() {
        host.settings = ["theme": .string("glass"), "candidateFontSize": .number(16)]
        #expect(run("settings", "get", "theme").output == ["glass"])
        #expect(run("settings", "get", "theme", "--json").output == [#"{"theme":"glass"}"#])
        #expect(run("settings", "get", "candidateFontSize").output == ["16"])
        #expect(run("settings", "get", "noSuchSetting").exitCode == .usage)
    }

    @Test("R-40: 今の値と同じ型の値だけを書く", arguments: [
        ("liveConversion", "false", ControlExitCode.success, JSONValue.bool(false)), ("liveConversion", "no", .usage, .bool(true)),
        ("candidateFontSize", "18", .success, .number(18)), ("candidateFontSize", "大", .usage, .number(16)), ("candidateFontSize", "nan", .usage, .number(16)),
        ("theme", "desk", .success, .string("desk")),
    ])
    func writesSetting(name: String, value: String, exitCode: ControlExitCode, stored: JSONValue) {
        host.settings = ["theme": .string("glass"), "liveConversion": .bool(true), "candidateFontSize": .number(16)]
        #expect(run("settings", "set", name, value).exitCode == exitCode)
        #expect(host.settings[name] == stored)
    }

    @Test("R-40: 使えない値は断ったことを，範囲の外の数は収めたことを知らせる")
    func refusedAndLimitedValues() {
        host.settings = ["theme": .string("glass"), "candidateFontSize": .number(16)]
        host.accepts = { name, _ in name == "candidateFontSize" ? .number(24) : nil }
        let refused = run("settings", "set", "theme", "秘密")
        #expect(refused.exitCode == .usage)
        #expect(!refused.errors.joined().contains("秘密"))
        let limited = run("settings", "set", "candidateFontSize", "100")
        #expect(limited.exitCode == .failure)
        #expect(limited.errors.joined().contains("24"))
    }

    @Test("R-40: 通信を始める設定・AI モデルの設定・一覧の設定は，コマンドでは変えられない", arguments: [
        ("checksForUpdates", "true"), ("zenzaiModel", "small"), ("jinenModel", "small"), ("aiUsage", "always"), ("userDictionary", "[]"), ("customThemeID", "a"),
    ])
    func readOnlySettings(name: String, value: String) {
        host.settings = ["checksForUpdates": .bool(false), "zenzaiModel": .string("a"), "jinenModel": .string("a"), "aiUsage": .string("a"),
                         "userDictionary": .array([]), "customThemeID": .null]
        #expect(run("settings", "set", name, value).exitCode == .usage)
        #expect(host.writtenFields.isEmpty)
    }

    @Test("変えられない設定の名前は，どれも設定にある名前")
    func readOnlyNamesExist() {
        #expect(DefaultSettings.controlReadOnlyFields.isSubset(of: Settings.fieldNames))
    }

    // MARK: - ユーザー辞書

    @Test("R-40: 語を足し，一覧に出し，消す")
    func dictionary() {
        #expect(run("dictionary", "add", " はじめ ", "Hajime IME") == ControlResult())
        #expect(run("dictionary", "list").output == ["はじめ\tHajime IME\t\(DefaultSettings.userWordClass.partOfSpeechName)"])
        #expect(run("dictionary", "remove", "はじめ", "Hajime IME") == ControlResult())
        #expect(host.dictionary.isEmpty)
        #expect(run("dictionary", "remove", "はじめ", "Hajime IME").exitCode == .failure)
    }

    @Test("R-40: 登録してある語を足しても成功し，品詞とコメントは変えない")
    func addingTwice() {
        let entry = UserDictionaryEntry(reading: "たろう", word: "太郎", wordClass: .givenName, comment: "友人")
        host.dictionary = [entry]
        #expect(run("dictionary", "add", "たろう", "太郎") == ControlResult())
        #expect(host.dictionary == [entry])
        #expect(host.dictionaryChanges == 0)
        #expect(run("dictionary", "remove", "たろう", "太郎") == ControlResult())
        #expect(host.dictionary.isEmpty)
    }

    @Test("R-40: 登録できない語は断り，文に語を出さない")
    func invalidWord() {
        let result = run("dictionary", "add", "漢字の読み", "秘密")
        #expect(result.exitCode == .usage)
        #expect(!result.errors.joined().contains("秘密"))
        #expect(host.dictionaryChanges == 0)
    }

    @Test("R-40: 標準入力の行をまとめて足し，消す．読めない行の数を知らせる")
    func standardInput() {
        let words = [UserDictionaryEntry(reading: "いち", word: "一"), UserDictionaryEntry(reading: "に", word: "二")]
        host.lines = (words, 0)
        #expect(run("dictionary", "add", "-") == ControlResult())
        #expect(host.dictionary == words)
        #expect(run("dictionary", "add", "-") == ControlResult())
        #expect(host.dictionary == words)
        host.lines = ([words[0]], 2)
        let removed = run("dictionary", "remove", "-")
        #expect(removed.exitCode == .failure)
        #expect(removed.errors.joined().contains("2"))
        #expect(host.dictionary == [words[1]])
    }

    @Test("R-40: 語の数の上限を超える分は足さず，知らせる")
    func fullDictionary() {
        host.dictionary = (0..<(DefaultSettings.maximumUserDictionaryEntries - 1)).map { UserDictionaryEntry(reading: "あ", word: "語\($0)") }
        host.lines = ([UserDictionaryEntry(reading: "いち", word: "一"), UserDictionaryEntry(reading: "に", word: "二")], 0)
        #expect(run("dictionary", "add", "-").exitCode == .failure)
        #expect(host.dictionary.count == DefaultSettings.maximumUserDictionaryEntries)
        #expect(run("dictionary", "add", "さん", "三").exitCode == .failure)
    }

    @Test("端末の制御の文字と，行と列を崩す文字を，そのまま出さない")
    func controlCharacters() {
        host.dictionary = [UserDictionaryEntry(reading: "あ", word: "\u{1B}[31m赤\n次", wordClass: .noun)]
        let output = run("dictionary", "list").output.joined()
        #expect(!output.contains("\u{1B}"))
        #expect(!output.contains("\n"))
        #expect(!run("dictionary", "list", "--json").output.joined().contains("\u{1B}"))
    }

    @Test("R-40: 設定の画面と初期設定を開く")
    func opens() {
        #expect(run("open", "settings") == ControlResult())
        #expect(run("open", "setup") == ControlResult())
        #expect(host.opened == [.settings, .setup])
    }
}
