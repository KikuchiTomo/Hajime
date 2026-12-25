import Testing
@testable import HajimeDomain

@Suite("コマンド(hajime-ime)の引数の読み方")
struct ControlCommandParserTests {
    @Test("R-40: 引数の列をコマンドにする", arguments: [
        (["help"], ControlCommand.help), (["--help"], .help), (["-h"], .help),
        (["version"], .version), (["--version"], .version),
        (["status"], .status(format: .text)), (["status", "--json"], .status(format: .json)),
        (["mode"], .readMode), (["mode", "toggle"], .toggleMode),
        (["mode", "japanese"], .setMode(.japanese)), (["mode", "kana"], .setMode(.japanese)),
        (["mode", "direct"], .setMode(.direct)), (["mode", "eisu"], .setMode(.direct)),
        (["settings", "list"], .listSettings(format: .text)),
        (["settings", "get", "theme"], .readSetting(name: "theme", format: .text)),
        (["settings", "--json", "get", "theme"], .readSetting(name: "theme", format: .json)),
        (["settings", "set", "theme", "glass"], .writeSetting(name: "theme", value: "glass")),
        (["settings", "set", "theme", "--", "-1"], .writeSetting(name: "theme", value: "-1")),
        (["dictionary", "list", "--json"], .listWords(format: .json)),
        (["dictionary", "add", "はじめ", "Hajime IME"], .addWords(.word(reading: "はじめ", word: "Hajime IME"))),
        (["dictionary", "add", "-"], .addWords(.standardInput)),
        (["dictionary", "add", "よこぼう", "-"], .addWords(.word(reading: "よこぼう", word: "-"))),
        (["dictionary", "remove", "--", "おぷしょん", "--json"], .removeWords(.word(reading: "おぷしょん", word: "--json"))),
        (["open", "settings"], .open(.settings)), (["open", "setup"], .open(.setup)),
    ])
    func parses(arguments: [String], expected: ControlCommand) throws {
        #expect(try ControlCommandParser.parse(arguments) == expected)
    }

    @Test("R-40: 使い方の誤りを断る", arguments: [
        ([], ControlCommandParser.Failure.missingCommand),
        (["modes"], .unknownCommand), (["settings", "delete"], .unknownCommand), (["dictionary", "clear"], .unknownCommand),
        (["status", "--yaml"], .unknownOption), (["mode", "--json"], .unknownOption), (["mode", "direct", "--json"], .unknownOption),
        (["settings", "set", "liveConversion", "true", "--json"], .unknownOption),
        (["settings"], .missingArgument), (["settings", "get"], .missingArgument), (["settings", "set", "theme"], .missingArgument),
        (["dictionary", "add"], .missingArgument), (["dictionary", "add", "はじめ"], .missingArgument), (["open"], .missingArgument),
        (["version", "1"], .tooManyArguments), (["mode", "direct", "japanese"], .tooManyArguments),
        (["dictionary", "add", "はじめ", "Hajime", "IME"], .tooManyArguments),
        (["mode", "katakana"], .unknownMode), (["open", "palette"], .unknownScreen),
    ])
    func refuses(arguments: [String], expected: ControlCommandParser.Failure) {
        #expect(throws: expected) { try ControlCommandParser.parse(arguments) }
    }

    @Test("ログに出しても，語と設定の値は見えない")
    func redacted() {
        #expect("\(ControlCommand.addWords(.word(reading: "ひみつ", word: "秘密")))" == "addWords(word(readingLength: 3, wordLength: 2))")
        #expect(String(reflecting: ControlCommand.writeSetting(name: "theme", value: "秘密")) == "writeSetting")
    }

    @Test("終了コードの番号は変えない")
    func exitCodes() {
        #expect(ControlExitCode.allCases.map(\.rawValue) == [0, 1, 2, 3, 4])
    }
}
