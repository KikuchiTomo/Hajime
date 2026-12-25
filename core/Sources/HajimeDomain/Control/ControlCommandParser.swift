/// hajime-ime の引数の列(プログラムの名前を除く)を ControlCommand に直す
public enum ControlCommandParser {
    /// 引数の誤り．引数には読みや語が入るので，誤った引数そのものは持たない
    public enum Failure: Error, Sendable, Equatable {
        case missingCommand
        case unknownCommand
        case unknownOption
        case missingArgument
        case tooManyArguments
        case unknownMode
        case unknownScreen
    }

    /// 入力モードの名前．先頭が正式な名前で，結果にはこれを書く
    static let modeNames: [(mode: InputMode, names: [String])] = [
        (.japanese, ["japanese", "kana"]),
        (.direct, ["direct", "eisu"]),
    ]

    public static func parse(_ arguments: [String]) throws(Failure) -> ControlCommand {
        guard let command = arguments.first else { throw .missingCommand }
        var rest = try Arguments(arguments.dropFirst())
        switch command {
        case "help", "--help", "-h":
            return .help
        case "version", "--version":
            try rest.finish()
            return .version
        case "status":
            let format = rest.takeFormat()
            try rest.finish()
            return .status(format: format)
        case "mode":
            return try mode(&rest)
        case "settings":
            return try settings(&rest)
        case "dictionary":
            return try dictionary(&rest)
        case "open":
            let name = try rest.take()
            guard let screen = ControlScreen(rawValue: name) else { throw .unknownScreen }
            try rest.finish()
            return .open(screen)
        default:
            throw .unknownCommand
        }
    }

    private static func mode(_ rest: inout Arguments) throws(Failure) -> ControlCommand {
        guard let name = rest.takeIfPresent() else {
            try rest.finish()
            return .readMode
        }
        try rest.finish()
        if name == "toggle" { return .toggleMode }
        guard let mode = modeNames.first(where: { $0.names.contains(name) })?.mode else { throw .unknownMode }
        return .setMode(mode)
    }

    private static func settings(_ rest: inout Arguments) throws(Failure) -> ControlCommand {
        switch try rest.take() {
        case "list":
            let format = rest.takeFormat()
            try rest.finish()
            return .listSettings(format: format)
        case "get":
            let format = rest.takeFormat()
            let name = try rest.take()
            try rest.finish()
            return .readSetting(name: name, format: format)
        case "set":
            let name = try rest.take()
            let value = try rest.take()
            try rest.finish()
            return .writeSetting(name: name, value: value)
        default:
            throw .unknownCommand
        }
    }

    private static func dictionary(_ rest: inout Arguments) throws(Failure) -> ControlCommand {
        switch try rest.take() {
        case "list":
            let format = rest.takeFormat()
            try rest.finish()
            return .listWords(format: format)
        case "add":
            return .addWords(try words(&rest))
        case "remove":
            return .removeWords(try words(&rest))
        default:
            throw .unknownCommand
        }
    }

    /// 「<読み> <語>」か，標準入力から読む「-」
    private static func words(_ rest: inout Arguments) throws(Failure) -> ControlWords {
        let reading = try rest.take()
        if reading == Arguments.standardInput, rest.isEmpty {
            try rest.finish()
            return .standardInput
        }
        let word = try rest.take()
        try rest.finish()
        return .word(reading: reading, word: word)
    }

    /// コマンドの名前より後ろの引数．「--json」はどこに書いてもよく，「--」より後ろは「-」で始まっても引数として読む
    private struct Arguments {
        static let standardInput = "-"
        private var values: [String] = []
        private var wantsJSON = false

        init(_ arguments: ArraySlice<String>) throws(Failure) {
            var readsOptions = true
            for argument in arguments {
                if readsOptions, argument == "--" {
                    readsOptions = false
                } else if readsOptions, argument == "--json" {
                    wantsJSON = true
                } else if readsOptions, argument.hasPrefix("-"), argument != Self.standardInput {
                    throw .unknownOption
                } else {
                    values.append(argument)
                }
            }
        }

        var isEmpty: Bool { values.isEmpty }

        mutating func takeIfPresent() -> String? {
            values.isEmpty ? nil : values.removeFirst()
        }

        mutating func take() throws(Failure) -> String {
            guard let value = takeIfPresent() else { throw .missingArgument }
            return value
        }

        mutating func takeFormat() -> ControlFormat {
            defer { wantsJSON = false }
            return wantsJSON ? .json : .text
        }

        /// 使わなかった引数があれば誤りにする
        func finish() throws(Failure) {
            if wantsJSON { throw .unknownOption }
            if !values.isEmpty { throw .tooManyArguments }
        }
    }
}
