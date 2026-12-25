import HajimeApplication
import HajimeDomain

/// コマンド(hajime-ime)の伝え先の代わり．本物のエンジンと同じく，設定は使えない値を断り，範囲の外の数を収める
public final class FakeControlHost: InputModeControl, RunningVersionSource, SettingsFieldAccess, UserDictionaryAccess, WordLinesSource, ControlScreenOpener {
    public var isRunning = true
    /// nil なら，今の入力先で使われていない
    public var mode: InputMode? = .japanese
    public var version: String? = "9.9.9"
    public var settings: [String: JSONValue] = [:]
    /// 書いた値を，残る値に直す．nil なら断る(今の値のまま)
    public var accepts: (String, JSONValue) -> JSONValue? = { $1 }
    public var dictionary: [UserDictionaryEntry] = []
    public var lines: (words: [UserDictionaryEntry], skipped: Int) = ([], 0)
    public private(set) var opened: [ControlScreen] = []
    public private(set) var writtenFields: [String] = []
    public private(set) var dictionaryChanges = 0

    public init() {}

    public var ports: ControlCommandRunner.Ports {
        .init(mode: self, version: self, settings: self, dictionary: self, lines: self, screens: self)
    }

    private func requireRunning() throws(ControlFailure) {
        guard isRunning else { throw .notRunning }
    }

    public func currentMode() throws(ControlFailure) -> InputMode {
        try requireRunning()
        guard let mode else { throw .notActive }
        return mode
    }

    public func setMode(_ mode: InputMode) throws(ControlFailure) {
        _ = try currentMode()
        self.mode = mode
    }

    public func runningVersion() throws(ControlFailure) -> String? {
        try requireRunning()
        return version
    }

    public func fields(_ names: [String]) throws(ControlFailure) -> [String: JSONValue] {
        try requireRunning()
        return names.isEmpty ? settings : settings.filter { names.contains($0.key) }
    }

    public func write(_ value: JSONValue, to name: String) throws(ControlFailure) -> JSONValue {
        try requireRunning()
        writtenFields.append(name)
        if let stored = accepts(name, value) { settings[name] = stored }
        return settings[name] ?? .null
    }

    public func words() throws(ControlFailure) -> [UserDictionaryEntry] {
        try requireRunning()
        return dictionary
    }

    public func add(_ word: UserDictionaryEntry) throws(ControlFailure) {
        try requireRunning()
        dictionaryChanges += 1
        dictionary.append(word)
    }

    public func merge(_ words: [UserDictionaryEntry]) throws(ControlFailure) -> Int {
        try requireRunning()
        dictionaryChanges += 1
        return UserDictionaryEditing.merge(words, into: &dictionary)
    }

    public func remove(_ word: UserDictionaryEntry) throws(ControlFailure) {
        try requireRunning()
        dictionaryChanges += 1
        UserDictionaryEditing.remove([word], from: &dictionary)
    }

    public func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int) { lines }

    public func open(_ screen: ControlScreen) throws(ControlFailure) { opened.append(screen) }
}
