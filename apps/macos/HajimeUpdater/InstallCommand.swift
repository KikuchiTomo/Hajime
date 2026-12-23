import AppKit
import Carbon
import HajimeDomain
import os

/// 自分自身を引数 --install-package <配布物のパス> で起動したときの処理．管理者の権限で OS のインストーラーを動かして終わる．
///
/// 管理者のパスワードのウィンドウには，頼んだプロセスの名前とアイコンが出る．OS の osascript に任せると「osascript が変更を加えようとしています」と
/// 出て，何が頼んでいるのか分からない．このアプリの中で頼むと，このアプリの名前(Hajime IME Updater)とアイコンになる．
/// NSAppleScript はメインスレッドで動かし，終わるまで戻らない．進み具合のウィンドウを止めないよう，別のプロセスにする
@MainActor
enum InstallCommand {
    static let argument = "--install-package"

    /// 終了コード．PackageInstaller が読む
    enum Status: Int32 {
        case installed = 0
        case failed = 1
        /// パスワードのウィンドウでキャンセルを押した
        case cancelled = 2
    }

    /// AppleScript の「利用者がキャンセルした」
    private static let userCancelledError = -128

    /// 起動の引数にあるパスを入れる．引数に無ければ nil(ふつうの起動)
    static func run(_ arguments: [String]) -> Status? {
        guard let index = arguments.firstIndex(of: argument) else { return nil }
        guard arguments.indices.contains(index + 1) else { return .failed }
        return install(arguments[index + 1])
    }

    private static func install(_ path: String) -> Status {
        let logger = Logger(subsystem: UpdaterIdentity.subsystem, category: "update")
        // パスはスクリプトに埋め込まず，ハンドラーの引数で渡して quoted form of でシェルに渡す
        let source = """
        on installPackage(packagePath, promptText)
            do shell script "/usr/sbin/installer -pkg " & quoted form of packagePath & " -target /" with prompt promptText with administrator privileges
        end installPackage
        """
        guard let script = NSAppleScript(source: source) else { return .failed }
        var error: NSDictionary?
        script.executeAppleEvent(call("installPackage", [path, UIStrings.installPrompt]), error: &error)
        guard let error else { return .installed }
        let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
        if number == userCancelledError { return .cancelled }
        logger.error("インストールに失敗しました: error=\(number, privacy: .public)")
        return .failed
    }

    /// スクリプトの中のハンドラーを呼ぶ Apple event．ハンドラーの名前は小文字で渡す
    private static func call(_ handler: String, _ arguments: [String]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                           targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setDescriptor(NSAppleEventDescriptor(string: handler.lowercased()), forKeyword: AEKeyword(keyASSubroutineName))
        let list = NSAppleEventDescriptor.list()
        for (index, argument) in arguments.enumerated() { list.insert(NSAppleEventDescriptor(string: argument), at: index + 1) }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        return event
    }
}
