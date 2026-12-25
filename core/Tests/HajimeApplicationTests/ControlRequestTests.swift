import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 頼みを，フォルダを通さずにそのまま受ける側に渡す
private final class DirectDestination: ControlRequestSending {
    let handler: ControlRequestHandler
    private(set) var requests: [ControlRequest] = []
    init(_ handler: ControlRequestHandler) { self.handler = handler }
    func send(_ request: ControlRequest) throws(ControlFailure) -> ControlResult {
        requests.append(request)
        return handler.answer(request)
    }
}

@MainActor
@Suite("コマンド(hajime-ime)を，動いているアプリに行ってもらう")
struct ControlRequestTests {
    private let settings = FakeSettings(DefaultSettings.settings)
    /// 標準入力と画面だけを使う
    private let host = FakeControlHost()
    private let destination: DirectDestination

    init() {
        destination = DirectDestination(ControlRequestHandler(store: StoredControl(settings: settings), screens: host, version: "1.2.3"))
    }

    private func run(_ arguments: String...) -> ControlResult {
        ControlCommandRelay(lines: host, destination: destination).run(arguments)
    }

    @Test("R-40: 設定を読み，変える．使えない値と，変えられない設定は断る")
    func changesSettings() {
        settings.current.theme = .desk
        settings.current.learningPaused = true
        let old = settings.current.liveConversion
        #expect(run("settings", "get", "liveConversion").output == ["\(old)"])
        #expect(run("settings", "set", "liveConversion", "\(!old)") == ControlResult())
        #expect(settings.current.liveConversion == !old && settings.current.learningPaused)
        #expect(run("settings", "set", "theme", "nosuch").exitCode == .usage)
        #expect(settings.current.theme == .desk)
        #expect(run("settings", "set", "checksForUpdates", "true").exitCode == .usage)
        #expect(!settings.current.checksForUpdates)
        let names = run("settings", "list").output.compactMap { $0.split(separator: "\t").first.map(String.init) }
        #expect(Set(names) == Settings.fieldNames)
    }

    @Test("R-40: 設定の一覧には，登録した語を入れない")
    func hidesWords() {
        settings.current.userDictionary = [UserDictionaryEntry(reading: "はじめ", word: "一")]
        for result in [run("settings", "list"), run("settings", "list", "--json")] {
            #expect(result.exitCode == .success && !result.output.joined().contains("はじめ"))
        }
        #expect(run("settings", "get", "userDictionary").output.joined().contains("はじめ"))
    }

    @Test("R-40: ユーザー辞書の語を読み，足し，消す．標準入力の語も一緒に渡す")
    func changesDictionary() {
        #expect(run("dictionary", "add", "はじめ", "一") == ControlResult())
        #expect(destination.requests.last?.words.isEmpty == true)
        host.lines = ([UserDictionaryEntry(reading: "にほん", word: "日本")], 1)
        #expect(run("dictionary", "add", "-") == ControlResult(errors: ["読めない行が 1 行ありました．"], exitCode: .failure))
        #expect(settings.current.userDictionary.map(\.word) == ["一", "日本"])
        #expect(run("dictionary", "list").output.count == 2)
        #expect(run("dictionary", "remove", "-").exitCode == .failure)
        #expect(settings.current.userDictionary.map(\.word) == ["一"])
        #expect(run("dictionary", "remove", "はじめ", "一") == ControlResult())
        #expect(settings.current.userDictionary.isEmpty)
    }

    @Test("起動したときに開けなかった設定のファイルを，コマンドからの変更で既定値に戻さない")
    func lateSettingsFile() {
        var file = DefaultSettings.settings
        file.userDictionary = [UserDictionaryEntry(reading: "はじめ", word: "一")]
        for arguments in [["settings", "set", "candidateFontSize", "20"], ["dictionary", "add", "にほん", "日本"]] {
            settings.current = DefaultSettings.settings
            settings.lateFile = file
            #expect(ControlCommandRelay(lines: host, destination: destination).run(arguments) == ControlResult())
            #expect(settings.current.userDictionary.first == file.userDictionary.first)
        }
    }

    @Test("R-40: 画面を開き，動いているアプリのバージョンを答える．入力モードは受けない")
    func opensAndAnswersVersion() {
        #expect(run("open", "setup") == ControlResult() && run("open", "settings") == ControlResult())
        #expect(host.opened == [.setup, .settings])
        #expect(run("version").output == ["1.2.3"])
        #expect(run("mode", "direct").exitCode == .failure)
    }

    @Test("標準入力を読めなければ，頼まずに断る")
    func unreadableInput() {
        struct Unreadable: WordLinesSource {
            func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int) { throw .unreadableInput }
        }
        let result = ControlCommandRelay(lines: Unreadable(), destination: destination).run(["dictionary", "add", "-"])
        #expect(result == ControlResult(failure: .unreadableInput) && result.exitCode == .failure)
        #expect(destination.requests.isEmpty)
    }

    @Test("ログには，引数と語を出さない")
    func hidesInput() {
        let request = ControlRequest(arguments: ["dictionary", "add", "ひみつ", "秘密"], words: [UserDictionaryEntry(reading: "ひみつ", word: "秘密")])
        #expect(!"\(request) \(String(reflecting: request))".contains("ひみつ"))
    }

    @Test("入力モードとバージョンだけの伝え先は，ほかの頼みを断る")
    func modeOnlyPorts() {
        let runner = ControlCommandRunner(ports: .init(mode: host, version: host), version: "1.2.3")
        #expect(runner.run(["mode", "direct"]) == ControlResult() && host.mode == .direct)
        #expect(runner.run(["settings", "list"]) == ControlResult(failure: .unsupported))
        #expect(runner.run(["open", "settings"]) == ControlResult(failure: .unsupported))
        #expect(runner.run(["dictionary", "add", "-"]) == ControlResult(failure: .unsupported))
    }
}
