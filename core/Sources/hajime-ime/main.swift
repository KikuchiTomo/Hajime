import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimePersistence

// コマンド hajime-ime の入り口(R-40)．具象を組み立て，結果を書いて終わる

// エンジン・設定の画面と同じ場所に置く．/usr/bin などのシンボリックリンクから動かしても，元の場所を使う
let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
let layout = InstallationLayout(program: executable.deletingLastPathComponent())
#if os(Windows)
let settingsApp = layout.root.appendingPathComponent("hajime-settings.exe")
let selectMode: ((InputMode) -> Bool)? = { ForegroundInputMode.select($0, timeout: DefaultSettings.controlModeChangeTimeout) }
#else
let settingsApp = layout.root.appendingPathComponent("hajime-settings")
let selectMode: ((InputMode) -> Bool)? = nil
#endif

let engine = EngineControl(
    limits: .init(response: DefaultSettings.controlResponseTimeout, modeChange: DefaultSettings.controlModeChangeTimeout,
                  modePoll: DefaultSettings.controlModePollInterval, words: DefaultSettings.controlDictionaryPage),
    selectMode: selectMode, connect: EngineControl.connectToEngine
)
let runner = ControlCommandRunner(
    ports: .init(mode: engine, version: engine, settings: engine, dictionary: engine, lines: StandardInputWords(input: .standardInput),
                 screens: SettingsAppOpener(application: settingsApp, watch: DefaultSettings.controlOpenWatch)),
    version: layout.version
)
let result = runner.run(Array(CommandLine.arguments.dropFirst()))
StandardStreams.write(result)
exit(result.exitCode.rawValue)
