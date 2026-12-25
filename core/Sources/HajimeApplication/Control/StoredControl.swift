import HajimeDomain

/// コマンド(hajime-ime)の設定とユーザー辞書の頼みを，同じプロセスの設定に直接行う．メインスレッドから呼ぶ．
/// 変換と設定が 1 つのプロセスにある macOS のアプリが使う(Windows と Linux は，エンジンに IPC で頼む)
public struct StoredControl: SettingsFieldAccess, UserDictionaryAccess {
    private let read: @MainActor () -> Settings
    private let apply: @MainActor ((inout Settings) -> Void) throws -> Void

    @MainActor
    public init(settings: any SettingsStoring) {
        read = { settings.current }
        apply = { try settings.update($0) }
    }

    public func fields(_ names: [String]) throws(ControlFailure) -> [String: JSONValue] {
        guard let all = try? SettingsCoding.object(of: current) else { throw .failed }
        // 値の無い項目(選んでいないカスタムテーマなど)は null にして，頼まれた名前をすべて返す
        let wanted = names.isEmpty ? Settings.fieldNames : Set(names).intersection(Settings.fieldNames)
        let fields = Dictionary(uniqueKeysWithValues: wanted.map { ($0, all[$0] ?? .null) })
        return names.isEmpty ? ControlSettingsFields.summary(of: fields) : fields
    }

    public func write(_ value: JSONValue, to name: String) throws(ControlFailure) -> JSONValue {
        guard ControlSettingsFields.isWritable(name, value) else { throw .failed }
        try update { $0 = ControlSettingsFields.changing(name, to: value, in: $0) ?? $0 }
        guard let stored = try fields([name])[name] else { throw .failed }
        return stored
    }

    public func words() throws(ControlFailure) -> [UserDictionaryEntry] { current.userDictionary }

    public func add(_ word: UserDictionaryEntry) throws(ControlFailure) {
        let result = try update {
            UserDictionaryEditing.add(reading: word.reading, word: word.word, wordClass: word.wordClass, comment: word.comment, to: &$0.userDictionary)
        }
        switch result {
        case .added, .alreadyRegistered: return
        case .invalid, .full: throw .failed
        }
    }

    public func merge(_ words: [UserDictionaryEntry]) throws(ControlFailure) -> Int {
        try update { UserDictionaryEditing.merge(words, into: &$0.userDictionary) }
    }

    public func remove(_ word: UserDictionaryEntry) throws(ControlFailure) {
        try update { UserDictionaryEditing.remove([word], from: &$0.userDictionary) }
    }

    private var current: Settings {
        let read = read
        return MainActor.assumeIsolated { read() }
    }

    /// 起動したときに開けなかった設定のファイルは settings.update が先に読むので，change は渡された設定を変える
    private func update<Value: Sendable>(_ change: @MainActor (inout Settings) -> Value) throws(ControlFailure) -> Value {
        let apply = apply
        let value = try? MainActor.assumeIsolated {
            var value: Value?
            try apply { value = change(&$0) }
            return value
        }
        guard let value else { throw .failed }
        return value
    }
}
