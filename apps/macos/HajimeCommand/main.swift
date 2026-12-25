import Foundation
import HajimeApplication
import HajimeDomain
import HajimePersistence

// コマンド hajime-ime の入り口(R-40)．Hajime.app の Contents/Helpers に入れ，/usr/local/bin のリンクから使う．
// 具象を組み立て，結果を書いて終わる．
//
// 入力モードは OS の入力ソースなので，サンドボックスの外で動くこのコマンドが読み，切り替える(アプリの中からは，OS と共有の一覧が見えない)．
// 設定・ユーザー辞書・画面は，動いているアプリに頼む．頼みはアプリのコンテナの中のファイルで渡すので，
// アプリ自身の実行ファイルに渡させる(ここから直接読み書きすると，ほかのアプリのデータへのアクセスとして OS が確認を出す)

let arguments = Array(CommandLine.arguments.dropFirst())
let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()

func run() -> ControlResult {
    guard let app = InstalledApp(containing: executable) else { return ControlResult(failure: .notRunning) }
    if (try? ControlCommandParser.parse(arguments))?.needsHost == true {
        guard app.isRunning else { return ControlResult(failure: .notRunning) }
        return app.relay(arguments)
    }
    let mode = InputSourceMode(app: app, timeout: DefaultSettings.controlModeChangeTimeout, poll: DefaultSettings.controlModePollInterval)
    return ControlCommandRunner(ports: .init(mode: mode, version: app), version: app.version).run(arguments)
}

let result = run()
StandardStreams.write(result)
exit(result.exitCode.rawValue)
