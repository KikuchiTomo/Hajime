import Foundation
import HajimeApplication
import HajimeDomain

/// コマンド(hajime-ime．R-40)の頼みを，動いているエンジンに伝える．最初に頼むときにつなぎ，終わるまで同じ接続を使う
public final class EngineControl {
    /// 待つ時間(秒)と，1 度に送る語の数
    public struct Limits: Sendable {
        let response: TimeInterval
        let modeChange: TimeInterval
        let modePoll: TimeInterval
        let words: Int

        public init(response: TimeInterval, modeChange: TimeInterval, modePoll: TimeInterval, words: Int) {
            self.response = response
            self.modeChange = modeChange
            self.modePoll = modePoll
            self.words = words
        }
    }

    private let limits: Limits
    private let selectMode: ((InputMode) -> Bool)?
    private let connect: () throws(ControlFailure) -> any EngineByteStream
    private var connected: EngineRequester?

    /// selectMode は，エンジンを通さずに OS に入力モードの切り替えを頼む(Windows)．頼めなければ false を返す．
    /// nil なら，エンジンから入力欄を受け持つ側に頼んでもらう(Linux)．connect はエンジンにつなぐ．動いていなければ notRunning を投げる
    public init(limits: Limits, selectMode: ((InputMode) -> Bool)? = nil, connect: @escaping () throws(ControlFailure) -> any EngineByteStream) {
        self.limits = limits
        self.selectMode = selectMode
        self.connect = connect
    }

    private func ask(_ body: WireRequestBody) throws(ControlFailure) -> WireResponseBody {
        if let connected { return try connected.ask(body) }
        let requester = try EngineRequester(stream: connect(), timeout: limits.response)
        connected = requester
        return try requester.ask(body)
    }

    private func status() throws(ControlFailure) -> (version: String?, mode: InputMode?) {
        guard case .controlStatus(let version, let mode) = try ask(.readControlStatus) else { throw .unsupported }
        return (version, mode.map(InputMode.init))
    }
}

extension EngineControl: RunningVersionSource {
    public func runningVersion() throws(ControlFailure) -> String? { try status().version }
}

extension EngineControl: InputModeControl {
    public func currentMode() throws(ControlFailure) -> InputMode {
        guard let mode = try status().mode else { throw .notActive }
        return mode
    }

    /// 変えるのは入力欄を受け持つ側なので，変わったことを確かめてから返る(続けて動かしたコマンドや送ったキーが，前のモードで扱われないように)
    public func setMode(_ mode: InputMode) throws(ControlFailure) {
        if try currentMode() == mode { return }
        if let selectMode {
            guard selectMode(mode) else { throw .failed }
        } else {
            guard case .controlStatus = try ask(.selectMode(mode: WireInputMode(mode))) else { throw .unsupported }
        }
        let deadline = Date(timeIntervalSinceNow: limits.modeChange)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: limits.modePoll)
            if try currentMode() == mode { return }
        }
        throw .failed
    }
}

extension EngineControl: SettingsFieldAccess {
    public func fields(_ names: [String]) throws(ControlFailure) -> [String: JSONValue] {
        try Self.values(in: ask(.readSettingsFields(names: names, defaults: false)))
    }

    public func write(_ value: JSONValue, to name: String) throws(ControlFailure) -> JSONValue {
        guard let data = try? JSONEncoder().encode([name: value]) else { throw .failed }
        guard let stored = try Self.values(in: ask(.writeSettingsFields(values: String(decoding: data, as: UTF8.self))))[name] else { throw .failed }
        return stored
    }

    private static func values(in response: WireResponseBody) throws(ControlFailure) -> [String: JSONValue] {
        guard case .settingsFields(let text) = response,
              let values = try? JSONDecoder().decode([String: JSONValue].self, from: Data(text.utf8)) else { throw .failed }
        return values
    }
}

extension EngineControl: UserDictionaryAccess {
    public func words() throws(ControlFailure) -> [UserDictionaryEntry] {
        var words: [UserDictionaryEntry] = []
        while true {
            let request = WireRequestBody.readUserDictionary(offset: UInt32(clamping: words.count), limit: UInt32(clamping: limits.words))
            guard case .userDictionary(let page, let total) = try ask(request) else { throw .failed }
            words += page.map(\.entry)
            if page.isEmpty || words.count >= Int(total) { return words }
        }
    }

    public func add(_ word: UserDictionaryEntry) throws(ControlFailure) {
        guard case .dictionaryAdded(let result) = try ask(.addUserDictionaryEntry(entry: WireDictionaryEntry(word))),
              result == .added || result == .alreadyRegistered else { throw .failed }
    }

    public func merge(_ words: [UserDictionaryEntry]) throws(ControlFailure) -> Int {
        var count = 0
        for start in stride(from: 0, to: words.count, by: limits.words) {
            let page = words[start..<min(start + limits.words, words.count)]
            guard case .dictionaryMerged(let added) = try ask(.mergeUserDictionary(entries: page.map { WireDictionaryEntry($0) })) else { throw .failed }
            count += Int(added)
        }
        return count
    }

    public func remove(_ word: UserDictionaryEntry) throws(ControlFailure) {
        guard case .done = try ask(.removeUserDictionaryEntry(entry: WireDictionaryEntry(word))) else { throw .failed }
    }
}

extension EngineControl {
    /// この OS で動いているエンジンにつなぐ
    public static func connectToEngine() throws(ControlFailure) -> any EngineByteStream {
        #if os(Windows)
        do {
            return try NamedPipeClient.connect(name: NamedPipeName.engine())
        } catch {
            throw error.isNotListening ? .notRunning : .failed
        }
        #else
        do {
            return try UnixSocketConnection.connect(path: UnixSocketPath.engine())
        } catch {
            throw error.isNotListening ? .notRunning : .failed
        }
        #endif
    }
}
