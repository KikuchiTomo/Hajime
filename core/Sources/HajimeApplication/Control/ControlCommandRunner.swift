import Foundation
import HajimeDomain

/// コマンド(hajime-ime)の頼みを，動いている Hajime IME に伝えて結果を作る(R-40)．
/// 伝え方は OS ごとに違うので，ポートの実装を渡してもらう
public struct ControlCommandRunner {
    /// 頼みごとの伝え先
    public struct Ports {
        let mode: any InputModeControl
        let version: any RunningVersionSource
        let settings: any SettingsFieldAccess
        let dictionary: any UserDictionaryAccess
        let lines: any WordLinesSource
        let screens: any ControlScreenOpener

        public init(mode: any InputModeControl, version: any RunningVersionSource, settings: any SettingsFieldAccess,
                    dictionary: any UserDictionaryAccess, lines: any WordLinesSource, screens: any ControlScreenOpener) {
            self.mode = mode
            self.version = version
            self.settings = settings
            self.dictionary = dictionary
            self.lines = lines
            self.screens = screens
        }

        /// 入力モードとバージョンだけの伝え先．ほかは，ControlCommand.needsHost で分けて別のプログラムに任せる
        public init(mode: any InputModeControl, version: any RunningVersionSource) {
            self.init(mode: mode, version: version, settings: Unhandled(), dictionary: Unhandled(), lines: Unhandled(), screens: Unhandled())
        }

        /// 設定・ユーザー辞書・画面の伝え先．入力モードとバージョンは扱わない
        public init(settings: any SettingsFieldAccess, dictionary: any UserDictionaryAccess, lines: any WordLinesSource, screens: any ControlScreenOpener) {
            self.init(mode: Unhandled(), version: Unhandled(), settings: settings, dictionary: dictionary, lines: lines, screens: screens)
        }
    }

    /// このプログラムでは扱わない頼み
    private struct Unhandled: InputModeControl, RunningVersionSource, SettingsFieldAccess, UserDictionaryAccess, WordLinesSource, ControlScreenOpener {
        func currentMode() throws(ControlFailure) -> InputMode { throw .unsupported }
        func setMode(_ mode: InputMode) throws(ControlFailure) { throw .unsupported }
        func runningVersion() throws(ControlFailure) -> String? { throw .unsupported }
        func fields(_ names: [String]) throws(ControlFailure) -> [String: JSONValue] { throw .unsupported }
        func write(_ value: JSONValue, to name: String) throws(ControlFailure) -> JSONValue { throw .unsupported }
        func words() throws(ControlFailure) -> [UserDictionaryEntry] { throw .unsupported }
        func add(_ word: UserDictionaryEntry) throws(ControlFailure) { throw .unsupported }
        func merge(_ words: [UserDictionaryEntry]) throws(ControlFailure) -> Int { throw .unsupported }
        func remove(_ word: UserDictionaryEntry) throws(ControlFailure) { throw .unsupported }
        func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int) { throw .unsupported }
        func open(_ screen: ControlScreen) throws(ControlFailure) { throw .unsupported }
    }

    private let ports: Ports
    /// このコマンドのバージョン．分からなければ nil
    private let ownVersion: String?

    public init(ports: Ports, version: String?) {
        self.ports = ports
        self.ownVersion = version
    }

    /// arguments はプログラムの名前を除いた引数の列
    public func run(_ arguments: [String]) -> ControlResult {
        let command: ControlCommand
        do {
            command = try ControlCommandParser.parse(arguments)
        } catch {
            return ControlResult(errors: [ControlMessages.text(for: error), ControlMessages.seeHelp], exitCode: .usage)
        }
        do {
            return try perform(command)
        } catch {
            return ControlResult(failure: error)
        }
    }

    private func perform(_ command: ControlCommand) throws(ControlFailure) -> ControlResult {
        switch command {
        case .help: return ControlResult(output: [ControlMessages.help])
        case .version: return ownVersion.map { ControlResult(output: [$0]) } ?? .failure(ControlMessages.unknownVersion)
        case .status(let format): return try status(format)
        case .readMode: return ControlResult(output: [try ports.mode.currentMode().rawValue])
        case .setMode(let mode): try ports.mode.setMode(mode)
        case .toggleMode: try ports.mode.setMode(ports.mode.currentMode() == .japanese ? .direct : .japanese)
        case .listSettings(let format): return try listSettings(format)
        case .readSetting(let name, let format): return try readSetting(name, format)
        case .writeSetting(let name, let value): return try writeSetting(name, value)
        case .listWords(let format): return try listWords(format)
        case .addWords(.word(let reading, let word)): return try add(reading: reading, word: word)
        case .addWords(.standardInput): return try addLines()
        case .removeWords(.word(let reading, let word)): return try remove(reading: reading, word: word)
        case .removeWords(.standardInput): return try removeLines()
        case .open(let screen): try ports.screens.open(screen)
        }
        return ControlResult()
    }

    // MARK: - 動いているか

    /// 動いていないことも答えなので，結果を標準出力に書き，終了コードでも知らせる
    private func status(_ format: ControlFormat) throws(ControlFailure) -> ControlResult {
        let version: String?
        do {
            version = try ports.version.runningVersion()
        } catch .notRunning {
            return ControlResult(output: statusLines(isRunning: false, version: nil, mode: nil, format), exitCode: .notRunning)
        }
        var mode: InputMode?
        do {
            mode = try ports.mode.currentMode()
        } catch .notActive {
            mode = nil
        }
        return ControlResult(output: statusLines(isRunning: true, version: version, mode: mode, format))
    }

    private func statusLines(isRunning: Bool, version: String?, mode: InputMode?, _ format: ControlFormat) -> [String] {
        let values: [(name: String, value: JSONValue)] = [
            ("running", .bool(isRunning)),
            ("version", version.map(JSONValue.string) ?? .null),
            ("mode", mode.map { .string($0.rawValue) } ?? .null),
        ]
        switch format {
        case .text: return values.map { "\($0.name)\t\($0.value.controlText)" }
        case .json: return [JSONValue.object(Dictionary(uniqueKeysWithValues: values.map { ($0.name, $0.value) })).controlJSON]
        }
    }

    // MARK: - 設定

    /// 一覧では，1 つの値で表せる設定だけに値を添える．
    /// ユーザー辞書などの一覧の設定には登録した語が入るので，設定の一覧を見ただけで画面に出ないようにする
    private func listSettings(_ format: ControlFormat) throws(ControlFailure) -> ControlResult {
        let fields = try ports.settings.fields([]).sorted { $0.key < $1.key }
        switch format {
        case .text: return ControlResult(output: fields.map { $0.value.isSingle ? "\($0.key)\t\($0.value.controlText)" : $0.key })
        case .json: return ControlResult(output: [JSONValue.object(Dictionary(uniqueKeysWithValues: fields.filter(\.value.isSingle))).controlJSON])
        }
    }

    private func readSetting(_ name: String, _ format: ControlFormat) throws(ControlFailure) -> ControlResult {
        guard Settings.fieldNames.contains(name) else { return .failure(ControlMessages.unknownSetting, .usage) }
        guard let value = try ports.settings.fields([name])[name] else { throw .failed }
        switch format {
        case .text: return ControlResult(output: [value.controlText])
        case .json: return ControlResult(output: [JSONValue.object([name: value]).controlJSON])
        }
    }

    private func writeSetting(_ name: String, _ text: String) throws(ControlFailure) -> ControlResult {
        guard Settings.fieldNames.contains(name) else { return .failure(ControlMessages.unknownSetting, .usage) }
        guard !DefaultSettings.controlReadOnlyFields.contains(name) else { return .failure(ControlMessages.readOnlySetting, .usage) }
        guard let current = try ports.settings.fields([name])[name] else { throw .failed }
        let wanted: JSONValue
        // 値の型は今の値に合わせる．一覧の設定と，値の無い設定は変えられない
        switch current {
        case .bool:
            guard let value = Bool(text) else { return .failure(ControlMessages.wrongBool, .usage) }
            wanted = .bool(value)
        case .number:
            guard let value = Double(text), value.isFinite else { return .failure(ControlMessages.wrongNumber, .usage) }
            wanted = .number(value)
        case .string:
            wanted = .string(text)
        case .null, .array, .object:
            return .failure(ControlMessages.readOnlySetting, .usage)
        }
        guard wanted != current else { return ControlResult() }
        let stored = try ports.settings.write(wanted, to: name)
        if stored == wanted { return ControlResult() }
        if stored == current { return .failure(ControlMessages.refusedValue, .usage) }
        return .failure(ControlMessages.limitedValue(stored.controlText))
    }

    // MARK: - ユーザー辞書

    private func listWords(_ format: ControlFormat) throws(ControlFailure) -> ControlResult {
        let words = try ports.dictionary.words()
        switch format {
        case .text: return ControlResult(output: words.map(\.controlLine))
        case .json: return ControlResult(output: [JSONValue.array(words.map(\.controlValue)).controlJSON])
        }
    }

    /// もう登録してある語を足すのは成功とする(同じ台本を何度動かしても，同じ結果になるように)
    private func add(reading: String, word: String) throws(ControlFailure) -> ControlResult {
        var words = try ports.dictionary.words()
        let added = UserDictionaryEntry(reading: reading, word: word)
        // 登録してある語の品詞とコメントを，コマンドの既定の値で書き換えない
        if words.contains(where: { $0.isSameWord(as: added) }) { return ControlResult() }
        switch UserDictionaryEditing.add(reading: reading, word: word, to: &words) {
        case .invalid: return .failure(ControlMessages.invalidWord, .usage)
        case .full: return .failure(ControlMessages.dictionaryFull)
        case .alreadyRegistered: return ControlResult()
        case .added:
            // 前後の空白を除いた語を渡す
            guard let entry = words.last else { throw .failed }
            try ports.dictionary.add(entry)
            return ControlResult()
        }
    }

    private func addLines() throws(ControlFailure) -> ControlResult {
        let lines = try ports.lines.readWords()
        var expected = try ports.dictionary.words()
        let count = UserDictionaryEditing.merge(lines.words, into: &expected)
        let registered = Set(expected.map(\.wordKey))
        let isFull = lines.words.contains { !registered.contains($0.wordKey) }
        if count > 0, try ports.dictionary.merge(lines.words) < count { throw .failed }
        return result(skipped: lines.skipped, also: isFull ? [ControlMessages.dictionaryFull] : [])
    }

    private func remove(reading: String, word: String) throws(ControlFailure) -> ControlResult {
        let wanted = UserDictionaryEntry(reading: reading, word: word)
        let found = try ports.dictionary.words().filter { $0.isSameWord(as: wanted) }
        guard !found.isEmpty else { return .failure(ControlMessages.noSuchWord) }
        for entry in found { try ports.dictionary.remove(entry) }
        return ControlResult()
    }

    private func removeLines() throws(ControlFailure) -> ControlResult {
        let lines = try ports.lines.readWords()
        let removed = Set(lines.words.map(\.wordKey))
        for entry in try ports.dictionary.words() where removed.contains(entry.wordKey) { try ports.dictionary.remove(entry) }
        return result(skipped: lines.skipped, also: [])
    }

    private func result(skipped: Int, also messages: [String]) -> ControlResult {
        let errors = (skipped > 0 ? [ControlMessages.skippedLines(skipped)] : []) + messages
        return ControlResult(errors: errors, exitCode: errors.isEmpty ? .success : .failure)
    }
}

extension ControlFailure {
    var exitCode: ControlExitCode {
        switch self {
        case .notRunning: .notRunning
        case .notActive: .notActive
        case .unsupported, .failed, .tooLarge, .unreadableInput, .cannotOpen: .failure
        }
    }
}

extension JSONValue {
    /// 人が読む形．文字列は引用符を付けず，ほかは JSON と同じ
    var controlText: String {
        guard case .string(let text) = self else { return controlJSON }
        return text.controlCharactersReplaced
    }

    var controlJSON: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // JSONValue は有限の数と文字列だけを持つので失敗しない．失敗しても値の無い形で返す
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

extension UserDictionaryEntry {
    /// 同じ語とみなす組(isSameWord と同じ)．多くの行を一度に照らし合わせるのに使う
    var wordKey: [String] { [reading, word] }

    /// ユーザー辞書を書き出すファイルと同じ列(読み・語・品詞・コメント)の行．「dictionary add -」でそのまま読める
    var controlLine: String {
        let columns = [reading, word, wordClass.partOfSpeechName] + (comment.isEmpty ? [] : [comment])
        return columns.map(\.controlCharactersReplaced).joined(separator: "\t")
    }

    var controlValue: JSONValue {
        .object(["reading": .string(reading), "word": .string(word), "wordClass": .string(wordClass.rawValue), "comment": .string(comment)])
    }
}

extension String {
    /// 改行やタブで行と列が崩れず，端末の制御の文字(エスケープシーケンス)も働かないよう，空白に替える
    var controlCharactersReplaced: String {
        String(String.UnicodeScalarView(unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
    }
}
