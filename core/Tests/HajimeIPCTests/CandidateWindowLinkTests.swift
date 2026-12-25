import Dispatch
import Foundation
@testable import HajimeIPC
import Testing

/// 候補ウィンドウへの指示の送り先(送り方によらない部分)
@Suite("候補ウィンドウへの指示の送り先")
struct CandidateWindowLinkTests {
    /// 書かれた指示を順に覚える相手．送る側のスレッドが書き，テストが読むので，中身は lock を取って扱う
    private final class RecordingStream: EngineByteStream, @unchecked Sendable {
        private let lock = NSLock()
        private var reader = MessageFraming.Reader()
        private let written = DispatchSemaphore(value: 0)

        func readBytes() throws -> [UInt8] { [] }
        func writeBytes(_ bytes: [UInt8]) throws {
            lock.withLock { reader.append(bytes) }
            written.signal()
        }
        func close() {}

        /// 次に書かれた指示．書かれるまで待つ
        func next() throws -> WireUiCommand? {
            guard written.wait(timeout: .now() + 5) == .success else { return nil }
            return try lock.withLock { try reader.next(WireUiCommand.self) }
        }
    }

    private static func presentation(_ theme: String) -> WireUiCommand {
        .setPresentation(presentation: WirePresentation(theme: theme, fontSize: 14, modeIndicatorMilliseconds: 800))
    }

    @Test("つなぎ直した相手には，起動したときの見た目ではなく，最後に送った見た目を伝える")
    func reattachesWithLatestPresentation() throws {
        let link = CandidateWindowLink()
        let greeting: [WireUiCommand] = [.hello(protocolVersion: WireProtocol.version), Self.presentation("glass")]
        let first = RecordingStream()
        link.attach(first, greeting: greeting)
        #expect(try first.next() == greeting[0])
        #expect(try first.next() == greeting[1])
        link.send(Self.presentation("desk"))
        #expect(try first.next() == Self.presentation("desk"))
        let second = RecordingStream()
        link.attach(second, greeting: greeting)
        #expect(try second.next() == greeting[0])
        #expect(try second.next() == Self.presentation("desk"))
    }

    @Test("相手がいないあいだに変わった見た目も，次につながった相手に伝える")
    func remembersPresentationWithoutPeer() throws {
        let link = CandidateWindowLink()
        link.send(Self.presentation("platinum"))
        // 見た目のほかの指示は，つながっていなければ捨てる
        link.send(.hide)
        let stream = RecordingStream()
        link.attach(stream, greeting: [Self.presentation("glass")])
        #expect(try stream.next() == Self.presentation("platinum"))
        link.send(.hide)
        #expect(try stream.next() == .hide)
    }
}
