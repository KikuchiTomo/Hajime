#if os(Linux) || os(macOS)
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation

/// Unix ドメインソケットで待ち受けるエンジンのサーバー(Linux．macOS では試すときだけ使う)．
/// つないできたのが同じユーザーのプロセスのときだけ話す(Windows の「同じセッション」に当たる．docs/dev/SECURITY-MODEL.md)
public enum EngineSocketServer {
    /// candidateWindowPath は候補ウィンドウの実行ファイル．その接続からだけ手書きのウィンドウで選んだ文字を受ける．
    /// settingsAppPath は設定の画面の実行ファイル．その接続からだけ設定・辞書・ファイルの要求を受ける(WireRequestBody.isForSettingsApp)．
    /// commandPath はコマンド(hajime-ime)の実行ファイル．その接続からは，コマンドが使う要求だけを受ける(WireRequestBody.isForCommand)
    public static func start(listener: UnixSocketListener, service: EngineService, candidateWindowPath: String?, settingsAppPath: String? = nil, commandPath: String? = nil,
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

    static func serve(_ connection: UnixSocketConnection, service: EngineService, candidateWindowPath: String?, settingsAppPath: String?, commandPath: String? = nil,
                      noteActivity: (@MainActor @Sendable () -> Void)? = nil) {
        guard let user = try? connection.peerUserID(), user == getuid() else {
            connection.close()
            return
        }
        let executable = connection.peerProcessID().flatMap(UnixSocketPeer.executablePath(processID:))
        let isPeer = { (expected: String?) in executable.map { path in expected.map { UnixSocketPeer.isSameExecutable(path, as: $0) } ?? false } ?? false }
        EngineRequestLoop.serve(connection, service: service, isCandidateWindow: isPeer(candidateWindowPath), isSettingsApp: isPeer(settingsAppPath),
                                isCommand: isPeer(commandPath), noteActivity: noteActivity)
    }
}
extension CandidateWindowLink {
    /// Unix ドメインソケットで，候補の指示の送り先(候補ウィンドウか，候補を自分で出す Fcitx 5 のアドオン)を待ち受ける．
    /// 同じユーザーのプロセスだけを相手にする．expectedExecutable を渡すと，その実行ファイルのプロセスだけを相手にする(候補ウィンドウ)．
    /// アドオンは Fcitx 5 のプロセスの中で動くので，実行ファイルでは確かめられない
    public func start(listener: UnixSocketListener, expectedExecutable: String? = nil, greeting: @escaping @Sendable () -> [WireUiCommand]) {
        let thread = Thread { [self] in
            while true {
                guard let connection = try? listener.accept() else {
                    Thread.sleep(forTimeInterval: 0.1)
                    continue
                }
                guard let user = try? connection.peerUserID(), user == getuid() else {
                    connection.close()
                    continue
                }
                if let expectedExecutable, connection.peerProcessID().flatMap(UnixSocketPeer.executablePath(processID:)) != expectedExecutable {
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
