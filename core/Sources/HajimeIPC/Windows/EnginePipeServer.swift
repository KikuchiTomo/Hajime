#if os(Windows)
import CWindowsControl
import Dispatch
import Foundation
import HajimeDomain

public enum EnginePipeServer {
    /// candidateWindowPath は候補ウィンドウの実行ファイル．その接続からだけ手書きのウィンドウで選んだ文字を受ける．
    /// settingsAppPath は設定の画面の実行ファイル．その接続からだけ設定・辞書・ファイルの要求を受ける(WireRequestBody.isForSettingsApp)．
    /// commandPath はコマンド(hajime-ime)の実行ファイル．その接続からは，コマンドが使う要求だけを受ける(WireRequestBody.isForCommand)
    public static func start(listener: NamedPipeListener, service: EngineService, candidateWindowPath: String, settingsAppPath: String = "", commandPath: String = "",
                             noteActivity: (@MainActor @Sendable () -> Void)? = nil) {
        let thread = Thread {
            while true {
                do {
                    let connection = try listener.accept()
                    Thread {
                        serve(connection, service: service, candidateWindowPath: candidateWindowPath, settingsAppPath: settingsAppPath, commandPath: commandPath,
                              noteActivity: noteActivity)
                    }.start()
                } catch {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
        }
        thread.start()
    }

    static func serve(_ connection: NamedPipeConnection, service: EngineService, candidateWindowPath: String, settingsAppPath: String, commandPath: String = "",
                      noteActivity: (@MainActor @Sendable () -> Void)?) {
        guard let process = try? connection.clientProcessID(), NamedPipePeer.isInCurrentSession(processID: process) else {
            connection.close()
            return
        }
        let image = NamedPipePeer.imagePath(processID: process)
        let isCandidateWindow = image.map { NamedPipePeer.isSameImage($0, as: candidateWindowPath) } ?? false
        // 入力先のアプリ(サンドボックスのアプリも DLL を通してつなげる)からは，設定を書き換えさせず，ファイルも読み書きさせない
        let isSettingsApp = !settingsAppPath.isEmpty && (image.map { NamedPipePeer.isSameImage($0, as: settingsAppPath) } ?? false)
        // サンドボックスのアプリもコマンドを起動でき，起動したコマンドもサンドボックスの中で動く．そこからの頼みは，入力先のアプリと同じに断る
        let isCommand = !commandPath.isEmpty && (image.map { NamedPipePeer.isSameImage($0, as: commandPath) } ?? false) && !hajime_control_is_sandboxed(process)
        EngineRequestLoop.serve(connection, service: service, isCandidateWindow: isCandidateWindow, isSettingsApp: isSettingsApp, isCommand: isCommand,
                                noteActivity: noteActivity)
    }
}

extension NamedPipeConnection: EngineByteStream {
    public func readBytes() throws -> [UInt8] { try read() }
    public func writeBytes(_ bytes: [UInt8]) throws { try write(bytes) }
}

extension CandidateWindowLink {
    /// 名前付きパイプで候補ウィンドウを待ち受ける．同じセッションの，決まった実行ファイルのプロセスだけを相手にする
    public func start(listener: NamedPipeListener, expectedImagePath: String, greeting: @escaping @Sendable () -> [WireUiCommand]) {
        let thread = Thread { [self] in
            while true {
                guard let connection = try? listener.accept() else {
                    Thread.sleep(forTimeInterval: 0.1)
                    continue
                }
                guard let process = try? connection.clientProcessID(), NamedPipePeer.isInCurrentSession(processID: process),
                      let path = NamedPipePeer.imagePath(processID: process),
                      NamedPipePeer.isSameImage(path, as: expectedImagePath) else {
                    connection.close()
                    continue
                }
                attach(connection, greeting: greeting())
            }
        }
        thread.start()
    }
}
#endif
