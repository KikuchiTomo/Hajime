import HajimeDomain

/// コマンド(hajime-ime)1 回分を，動いている Hajime IME に丸ごと行ってもらう頼み(macOS)．
/// 1 回の頼みに 1 回の答えで済み，頼んでいる途中に設定が変わることもない
public struct ControlRequest: Codable, Sendable, Equatable {
    /// プログラムの名前を除いた引数の列
    public var arguments: [String]
    /// 標準入力から読んだ語と，形の誤った行の数．標準入力を読まないコマンドでは空
    public var words: [UserDictionaryEntry]
    public var skippedLines: Int

    public init(arguments: [String], words: [UserDictionaryEntry] = [], skippedLines: Int = 0) {
        self.arguments = arguments
        self.words = words
        self.skippedLines = skippedLines
    }
}

extension ControlRequest: CustomStringConvertible, CustomDebugStringConvertible {
    // 引数と語には入力内容が入るので，ログには数だけを出す
    public var description: String { "ControlRequest(arguments: \(arguments.count), words: \(words.count), skippedLines: \(skippedLines))" }
    public var debugDescription: String { description }
}

/// 頼む側．標準入力を読み，動いている Hajime IME に渡して，答えを返す
public struct ControlCommandRelay {
    private let lines: any WordLinesSource
    private let destination: any ControlRequestSending

    public init(lines: any WordLinesSource, destination: any ControlRequestSending) {
        self.lines = lines
        self.destination = destination
    }

    public func run(_ arguments: [String]) -> ControlResult {
        do {
            var request = ControlRequest(arguments: arguments)
            // 標準入力は，読むコマンドのときだけ読む(ほかのコマンドで読むと，端末からの入力を待って止まる)
            if (try? ControlCommandParser.parse(arguments))?.readsStandardInput == true {
                (request.words, request.skippedLines) = try lines.readWords()
            }
            return try destination.send(request)
        } catch {
            return ControlResult(failure: error)
        }
    }
}

/// 受ける側．動いている Hajime IME の中で頼みを行い，答えを作る．入力モードは扱わない(入力ソースは OS が持つ)
public struct ControlRequestHandler {
    private struct ReceivedWords: WordLinesSource {
        let request: ControlRequest
        func readWords() throws(ControlFailure) -> (words: [UserDictionaryEntry], skipped: Int) { (request.words, request.skippedLines) }
    }

    private let store: StoredControl
    private let screens: any ControlScreenOpener
    /// 動いている Hajime IME のバージョン．頼む側は version で尋ねる
    private let version: String?

    public init(store: StoredControl, screens: any ControlScreenOpener, version: String?) {
        self.store = store
        self.screens = screens
        self.version = version
    }

    public func answer(_ request: ControlRequest) -> ControlResult {
        ControlCommandRunner(ports: .init(settings: store, dictionary: store, lines: ReceivedWords(request: request), screens: screens), version: version)
            .run(request.arguments)
    }
}
