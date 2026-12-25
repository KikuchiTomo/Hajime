import Dispatch
import Foundation
import HajimeApplication
import HajimeDomain

/// コマンド(hajime-ime)の側から，エンジンに 1 つずつ頼んで応答を待つ 1 本の接続．
/// エンジンが応えないときにコマンドが終わらなくならないよう，timeout 秒で打ち切る
final class EngineRequester {
    private let line: Line
    private let timeout: TimeInterval
    private var lastID: UInt32 = 0

    init(stream: any EngineByteStream, timeout: TimeInterval) throws(ControlFailure) {
        line = Line(stream: stream)
        self.timeout = timeout
        guard case .hello(WireProtocol.version) = try ask(.hello(protocolVersion: WireProtocol.version)) else { throw .unsupported }
    }

    func ask(_ body: WireRequestBody) throws(ControlFailure) -> WireResponseBody {
        lastID += 1
        let request = WireRequest(id: lastID, body: body)
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Thread { [line] in
            answer.set(line.exchange(request))
            done.signal()
        }.start()
        // 打ち切ったあとは，待っているスレッドを残したままコマンドを終える
        guard done.wait(timeout: .now() + timeout) == .success, let result = answer.get() else { throw .failed }
        switch try result.get() {
        case .error(.unsupportedVersion): throw .unsupported
        case .error(.tooLarge): throw .tooLarge
        case .error: throw .failed
        case let response: return response
        }
    }

    /// 読み書きする側．ask が 1 つの応答を受け取るまで次を頼まないので，同時に触るスレッドは 1 つだけ．
    /// 打ち切ったときはスレッドが残るが，そのあとは頼まずにコマンドを終える
    private final class Line: @unchecked Sendable {
        private let stream: any EngineByteStream
        private var reader = MessageFraming.Reader()

        init(stream: any EngineByteStream) {
            self.stream = stream
        }

        func exchange(_ request: WireRequest) -> Result<WireResponseBody, ControlFailure> {
            do {
                try stream.writeBytes(MessageFraming.encode(request))
                while true {
                    if let response = try reader.next(WireResponse.self) {
                        guard response.id == request.id else { continue }
                        return .success(response.body)
                    }
                    let bytes = try stream.readBytes()
                    // 知らない要求を受けた前のバージョンのエンジンは，応答せずに閉じる(protocol/README.md)
                    guard !bytes.isEmpty else { return .failure(.unsupported) }
                    reader.append(bytes)
                }
            } catch {
                return .failure(.failed)
            }
        }
    }

    /// スレッドをまたいで応答を受け渡す入れ物(macOS 14 でも使えるよう NSLock で守る)
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<WireResponseBody, ControlFailure>?

        func set(_ result: Result<WireResponseBody, ControlFailure>) {
            lock.lock()
            value = result
            lock.unlock()
        }

        func get() -> Result<WireResponseBody, ControlFailure>? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
}
