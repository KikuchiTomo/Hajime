import Foundation
import HajimeApplication
import HajimeDomain
import HajimePersistence
import os

/// コマンド(hajime-ime)の頼みを，動いているこのアプリで受ける(R-40)．
///
/// 頼みは，このアプリのコンテナの中のフォルダにファイルで置かれる(ControlRequestFolder)．フォルダが変わったら OS に知らせてもらい，その場で行う．
/// 権限を足さず，ネットワークも，ほかのアプリから呼べる口も作らない
@MainActor
final class CommandRequests {
    private let folder: ControlRequestFolder
    private let handler: ControlRequestHandler
    private let source: any DispatchSourceFileSystemObject

    /// 受けられるようにできなければ失敗する．入力には要らないので，呼ぶ側は記録して続ける
    init(folder: ControlRequestFolder, handler: ControlRequestHandler) throws {
        self.folder = folder
        self.handler = handler
        try folder.prepare()
        let descriptor = open(folder.url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.answerPending() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        // 見始める前に置かれた頼み
        answerPending()
    }

    private func answerPending() {
        folder.answerPending(handler.answer)
    }

    deinit { source.cancel() }
}

/// コマンドから開く画面
struct CommandScreens: ControlScreenOpener {
    let openSettings: @MainActor () -> Void
    let openSetup: @MainActor () -> Void

    func open(_ screen: ControlScreen) throws(ControlFailure) {
        // 頼みはメインスレッドで受ける(CommandRequests)
        MainActor.assumeIsolated {
            switch screen {
            case .settings: openSettings()
            case .setup: openSetup()
            }
        }
    }
}

/// コマンドの頼みを，動いているアプリに渡す役．コマンド(HajimeCommand)が，このアプリの実行ファイルをこの役で起動する．
/// 同じアプリなので，同じコンテナの中のフォルダを，確認の表示なしに読み書きできる
enum CommandRelay {
    /// その役で起動されていれば，頼みを渡して終わる．入力メソッドとして動き始める前(ウィンドウも IMKServer も作る前)に呼ぶ
    static func runIfRequested() {
        let arguments = CommandLine.arguments.dropFirst()
        guard arguments.first == DefaultSettings.controlRelayArgument else { return }
        let result = relay(Array(arguments.dropFirst()))
        StandardStreams.write(result)
        // 書き終えているので，読み込んだだけのライブラリの後片付けをせずに終わる
        _exit(result.exitCode.rawValue)
    }

    private static func relay(_ arguments: [String]) -> ControlResult {
        guard let support = try? AppIdentity.supportDirectory() else { return ControlResult(failure: .failed) }
        return ControlCommandRelay(lines: StandardInputWords(input: .standardInput), destination: folder(in: support)).run(arguments)
    }

    /// 頼みを受け渡しするフォルダ．受ける側(CompositionRoot)と同じ場所
    static func folder(in support: URL) -> ControlRequestFolder {
        ControlRequestFolder(url: support.appendingPathComponent(DefaultSettings.controlRequestDirectoryName, isDirectory: true),
                             limits: .init(response: DefaultSettings.controlResponseTimeout, poll: DefaultSettings.controlReplyPollInterval,
                                           bytes: DefaultSettings.maximumControlRequestBytes))
    }
}
