import Foundation
import HajimeApplication
import HajimeDomain

/// コマンド(hajime-ime)の頼みと，動いているアプリの答えを，ファイルで受け渡しするフォルダ(macOS．R-40)．
///
/// macOS のアプリはサンドボックスの中で動き，通信の権限も，名前を登録して待ち受ける権限も持たない．どれも足さずに済むよう，
/// アプリのコンテナの中のフォルダで受け渡しする．コンテナは，ほかの利用者から読めず，ほかのアプリからは OS が守っている．
///
/// 頼み 1 つにつきフォルダを 1 つ作り，頼んだ側が終わるときにフォルダごと消す．語が残らないよう，
/// 頼みは行う前に消し，頼んだ側が先に終わっていれば答えを書かない
public struct ControlRequestFolder: ControlRequestSending, Sendable {
    /// 待つ時間と確かめる間隔(秒)，頼み・答え 1 つの大きさの上限
    public struct Limits: Sendable {
        let response: TimeInterval
        let poll: TimeInterval
        let bytes: Int

        public init(response: TimeInterval, poll: TimeInterval, bytes: Int) {
            self.response = response
            self.poll = poll
            self.bytes = bytes
        }
    }

    private static let requestName = "request.json"
    private static let replyName = "reply.json"
    /// 頼みを書き終えるまでフォルダの名前の前に付ける印．受ける側は見ない
    private static let preparingPrefix = "."

    public let url: URL
    private let limits: Limits

    public init(url: URL, limits: Limits) {
        self.url = url
        self.limits = limits
    }

    // MARK: - 頼む側

    public func send(_ request: ControlRequest) throws(ControlFailure) -> ControlResult {
        // フォルダは，頼みを受けるアプリが起動したときに作る．無ければ，受け付けないバージョンが動いている
        guard FileManager.default.fileExists(atPath: url.path) else { throw .unsupported }
        guard let data = try? JSONEncoder().encode(request) else { throw .failed }
        guard data.count <= limits.bytes else { throw .tooLarge }
        let name = UUID().uuidString
        let preparing = url.appendingPathComponent(Self.preparingPrefix + name, isDirectory: true)
        let exchange = url.appendingPathComponent(name, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: preparing)
            try? FileManager.default.removeItem(at: exchange)
        }
        do {
            try ProtectedFile.write(data, to: preparing.appendingPathComponent(Self.requestName))
            // 書き終えてから，受ける側に見える名前にする
            try FileManager.default.moveItem(at: preparing, to: exchange)
        } catch {
            throw .failed
        }
        return try waitForReply(in: exchange)
    }

    private func waitForReply(in exchange: URL) throws(ControlFailure) -> ControlResult {
        let reply = exchange.appendingPathComponent(Self.replyName)
        let deadline = ContinuousClock.now + .seconds(limits.response)
        while ContinuousClock.now < deadline {
            // 答えは書き終えてから置かれるので，あれば全部読める
            if let data = try? ProtectedFile.read(from: reply, maximumBytes: limits.bytes) {
                guard let result = try? JSONDecoder().decode(ControlResult.self, from: data) else { throw .unsupported }
                return result
            }
            Thread.sleep(forTimeInterval: limits.poll)
        }
        throw .failed
    }

    // MARK: - 受ける側

    /// 頼みを受けられるようにフォルダを作り，途中で止められたコマンドが残したものを消す
    public func prepare() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        discardAbandoned()
    }

    /// 置かれている頼みをすべて行い，答えを置く
    public func answerPending(_ answer: (ControlRequest) -> ControlResult) {
        for exchange in exchanges(prefix: "") {
            let file = exchange.appendingPathComponent(Self.requestName)
            guard let data = try? ProtectedFile.read(from: file, maximumBytes: limits.bytes) else { continue }
            // 行う前に消し，同じ頼みを 2 度行わない．消せなければ，頼んだ側がもう終わっている
            guard (try? FileManager.default.removeItem(at: file)) != nil else { continue }
            let request = try? JSONDecoder().decode(ControlRequest.self, from: data)
            reply(request.map(answer) ?? ControlResult(failure: .unsupported), in: exchange)
        }
        discardAbandoned()
    }

    private func reply(_ result: ControlResult, in exchange: URL) {
        guard var data = try? JSONEncoder().encode(result) else { return }
        if data.count > limits.bytes, let refusal = try? JSONEncoder().encode(ControlResult(failure: .tooLarge)) { data = refusal }
        // フォルダが無ければ，頼んだ側がもう終わっている．作り直すと語が残るので，ProtectedFile.write は使わない
        let temporary = ProtectedFile.temporaryURL(in: exchange)
        guard (try? ProtectedFile.create(temporary, contents: data)) != nil else { return }
        if (try? ProtectedFile.moveIntoPlace(temporary, at: exchange.appendingPathComponent(Self.replyName))) == nil {
            try? FileManager.default.removeItem(at: temporary)
        }
    }

    /// 頼んだ側が待つ時間を過ぎても残っているフォルダを消す(強制的に終わらせたコマンドが残したもの)
    private func discardAbandoned() {
        let limit = Date(timeIntervalSinceNow: -limits.response)
        for exchange in exchanges(prefix: "") + exchanges(prefix: Self.preparingPrefix) {
            guard let date = (try? FileManager.default.attributesOfItem(atPath: exchange.path))?[.modificationDate] as? Date, date < limit else { continue }
            try? FileManager.default.removeItem(at: exchange)
        }
    }

    /// 頼みのフォルダ．名前が prefix と UUID の組でないものには触れない
    private func exchanges(prefix: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && UUID(uuidString: String($0.dropFirst(prefix.count))) != nil }
            .map { url.appendingPathComponent($0, isDirectory: true) }
    }
}
