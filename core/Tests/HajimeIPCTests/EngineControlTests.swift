import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeIPC
import HajimeTestSupport
import Testing

/// 本物のエンジンの要求の扱い(EngineService)と，メモリーの中の接続でつないで確かめる
@Suite("コマンド(hajime-ime)からエンジンへの頼み")
struct EngineControlTests {
    /// 両側が同じプロセスの中にいる接続．書いたものが相手に届く
    private final class Pipe: EngineByteStream, @unchecked Sendable {
        private let condition = NSCondition()
        private var bytes: [UInt8] = []
        private var isClosed = false
        weak var peer: Pipe?

        static func pair() -> (Pipe, Pipe) {
            let pair = (Pipe(), Pipe())
            pair.0.peer = pair.1
            pair.1.peer = pair.0
            return pair
        }

        func readBytes() throws -> [UInt8] {
            condition.lock()
            defer { condition.unlock() }
            while bytes.isEmpty, !isClosed { condition.wait() }
            defer { bytes = [] }
            return bytes
        }

        func writeBytes(_ bytes: [UInt8]) throws { peer?.receive(bytes) }

        func close() {
            end()
            peer?.end()
        }

        private func receive(_ new: [UInt8]) {
            condition.lock()
            bytes += new
            condition.signal()
            condition.unlock()
        }

        private func end() {
            condition.lock()
            isClosed = true
            condition.broadcast()
            condition.unlock()
        }
    }

    /// ほかの試験とメインアクターを分け合うので，混んだ機械では応答が何十秒も遅れる．応答を待つ試験は，それより長く待つ
    private static let patience: TimeInterval = 300
    private static let limits = EngineControl.Limits(response: patience, modeChange: patience, modePoll: 0.001, words: 2)

    /// サービスはメインアクターで動くので，コマンドの側は別のスレッドで動かす
    private static func onThread<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in Thread { continuation.resume(returning: body()) }.start() }
    }

    @MainActor
    private static func makeService(_ settings: FakeSettings, ui: @escaping (WireUiCommand) -> Void = { _ in }) -> EngineService {
        let makeSession = { InputSession(converter: FakeConverter([:]), lexicon: FakeLexicon(), settings: settings) }
        return EngineService(makeSession: makeSession, settings: settings, ui: { _ in }, openSettings: { _ in },
                             services: SettingsServices(version: "1.2.3"),
                             clientDisplay: EngineService.ClientDisplay(makeSession: makeSession, makeWindowSession: makeSession, ui: ui))
    }

    /// つないだエンジンに，コマンドの引数で頼む
    private static func run(_ arguments: [String], service: EngineService, limits: EngineControl.Limits = limits) async -> ControlResult {
        await onThread {
            let engine = EngineControl(limits: limits) {
                let (command, host) = Pipe.pair()
                Thread { EngineRequestLoop.serve(host, service: service, isCandidateWindow: false, isCommand: true) }.start()
                return command
            }
            let rest = FakeControlHost()
            let ports = ControlCommandRunner.Ports(mode: engine, version: engine, settings: engine, dictionary: engine, lines: rest, screens: rest)
            return ControlCommandRunner(ports: ports, version: "1.2.3").run(arguments)
        }
    }

    @Test("R-40: 設定を読み，変え，範囲の外の値は収まった値を知らせる")
    @MainActor
    func settings() async {
        let settings = FakeSettings(DefaultSettings.settings)
        let service = Self.makeService(settings)
        let old = settings.current.liveConversion
        #expect(await Self.run(["settings", "get", "liveConversion"], service: service).output == ["\(old)"])
        #expect(await Self.run(["settings", "set", "liveConversion", "\(!old)"], service: service) == ControlResult())
        #expect(settings.current.liveConversion == !old)
        #expect(await Self.run(["settings", "set", "checksForUpdates", "true"], service: service).exitCode == .usage)
        #expect(!settings.current.checksForUpdates)
        let names = await Self.run(["settings", "list"], service: service).output.compactMap { $0.split(separator: "\t").first.map(String.init) }
        #expect(Set(names) == Settings.fieldNames)
    }

    @Test("R-40: 使えない値は断り，既定から変えてある設定を既定値に戻さない")
    @MainActor
    func refusedSettings() async {
        var initial = DefaultSettings.settings
        initial.theme = .desk
        initial.listCandidatesPerPage = DefaultSettings.candidatesPerPageRange.lowerBound
        let settings = FakeSettings(initial)
        let service = Self.makeService(settings)
        for (name, value) in [("theme", "nosuch"), ("listCandidatesPerPage", "2.5")] {
            let result = await Self.run(["settings", "set", name, value], service: service)
            #expect(result.exitCode == .usage && result.errors == ["この設定では使えない値です．変更していません．"], "\(name) \(value)")
        }
        #expect(settings.current == initial)
        // 範囲の外の整数は範囲に収め，収まった値を知らせる
        let upper = DefaultSettings.candidatesPerPageRange.upperBound
        for value in ["\(upper + 1)", "1e30"] {
            settings.current = initial
            let limited = await Self.run(["settings", "set", "listCandidatesPerPage", value], service: service)
            #expect(limited.exitCode == .failure && limited.errors == ["範囲の外の値なので，\(upper) にしました．"], "\(value)")
            #expect(settings.current.listCandidatesPerPage == upper)
        }
    }

    @Test("R-40: 起動したときに開けなかった設定のファイルを，コマンドと設定の画面からの変更で既定値に戻さない")
    @MainActor
    func lateSettingsFile() async {
        var file = DefaultSettings.settings
        file.userDictionary = [UserDictionaryEntry(reading: "はじめ", word: "一")]
        let settings = FakeSettings(DefaultSettings.settings)
        let service = Self.makeService(settings)
        settings.lateFile = file
        #expect(await Self.run(["settings", "set", "candidateFontSize", "20"], service: service) == ControlResult())
        #expect(settings.current.candidateFontSize == 20 && settings.current.userDictionary == file.userDictionary)
        settings.lateFile = file
        let window = service.connect(isSettingsApp: true, hasGreeted: true)
        _ = service.handle(WireRequest(id: 1, body: .writeSettingsFields(values: #"{"candidateFontSize":16}"#)), from: window)
        #expect(settings.current.candidateFontSize == 16 && settings.current.userDictionary == file.userDictionary)
    }

    @Test("R-17: コマンドと設定の画面で設定を変えても，学習の一時停止は続く")
    @MainActor
    func keepsPause() async {
        let settings = FakeSettings(DefaultSettings.settings)
        let service = Self.makeService(settings)
        settings.current.learningPaused = true
        #expect(await Self.run(["settings", "set", "liveConversion", "\(!settings.current.liveConversion)"], service: service) == ControlResult())
        #expect(settings.current.learningPaused)
        let window = service.connect(isSettingsApp: true, hasGreeted: true)
        _ = service.handle(WireRequest(id: 1, body: .writeSettingsFields(values: #"{"candidateFontSize":20}"#)), from: window)
        #expect(settings.current.candidateFontSize == 20 && settings.current.learningPaused)
    }

    @Test("R-40: ユーザー辞書を，1 通に入る数ずつに分けてすべて読み，足し，消す")
    @MainActor
    func dictionary() async {
        let settings = FakeSettings(DefaultSettings.settings)
        let service = Self.makeService(settings)
        for word in ["一", "二", "三", "四", "五"] {
            #expect(await Self.run(["dictionary", "add", "すう", word], service: service) == ControlResult())
        }
        #expect(await Self.run(["dictionary", "list"], service: service).output.count == 5)
        #expect(await Self.run(["dictionary", "remove", "すう", "三"], service: service) == ControlResult())
        #expect(settings.current.userDictionary.map(\.word) == ["一", "二", "四", "五"])
    }

    @Test("R-40: 一度に送れない大きさの設定は，動いていないのではなく，大きすぎると知らせる")
    @MainActor
    func tooLarge() async {
        var initial = DefaultSettings.settings
        initial.userDictionary = (0..<DefaultSettings.maximumUserDictionaryEntries).map { UserDictionaryEntry(reading: "よみ", word: "語\($0)") }
        let service = Self.makeService(FakeSettings(initial))
        let result = await Self.run(["settings", "get", "userDictionary"], service: service)
        #expect(result.output.isEmpty && result.exitCode == .failure)
        #expect(result.errors == ["一度に扱える大きさを超えています．"])
        #expect(await Self.run(["settings", "list"], service: service).exitCode == .success)
    }

    @Test("R-40: 入力モードは，入力欄の側が変えたのを確かめてから終わる")
    @MainActor
    func mode() async throws {
        let settings = FakeSettings(DefaultSettings.settings)
        final class Reference { weak var service: EngineService?; var input: (EngineService.ConnectionID, UInt32)? }
        let reference = Reference()
        let service = Self.makeService(settings) { command in
            // 入力欄の側(Fcitx 5 のアドオンと IBus のエンジン)が，あとから変える
            guard case .selectMode(let mode) = command, let (id, session) = reference.input else { return }
            Task { @MainActor in _ = reference.service?.handle(WireRequest(id: 1, body: .setMode(session: session, mode: mode)), from: id) }
        }
        reference.service = service
        #expect(await Self.run(["mode"], service: service).exitCode == .notActive)
        #expect(await Self.run(["mode", "direct"], service: service).exitCode == .notActive)
        let id = service.connect(hasGreeted: true)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 1, body: .openSession), from: id).body else { throw CancellationError() }
        reference.input = (id, session)
        let field = WireFieldContext(applicationId: "editor", isSecure: false, caret: nil)
        _ = service.handle(WireRequest(id: 1, body: .activate(session: session, context: field)), from: id)
        #expect(await Self.run(["mode"], service: service).output == ["japanese"])
        #expect(await Self.run(["mode", "eisu"], service: service) == ControlResult())
        #expect(await Self.run(["mode"], service: service).output == ["direct"])
        #expect(await Self.run(["mode", "toggle"], service: service) == ControlResult())
        #expect(await Self.run(["status", "--json"], service: service).output == [#"{"mode":"japanese","running":true,"version":"1.2.3"}"#])
        // 入力欄の側が応えなければ，変わったことにしない
        reference.input = nil
        let short = EngineControl.Limits(response: Self.patience, modeChange: 0.05, modePoll: 0.001, words: 2)
        #expect(await Self.run(["mode", "direct"], service: service, limits: short).exitCode == .failure)
    }

    @Test("R-40: 入力モードを OS に頼む環境(Windows)では，OS に頼み，エンジンの答えで変わったのを確かめる．もうそのモードなら頼まない")
    @MainActor
    func modeThroughTheSystem() async throws {
        let service = Self.makeService(FakeSettings(DefaultSettings.settings))
        let id = service.connect(hasGreeted: true)
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 1, body: .openSession), from: id).body else { throw CancellationError() }
        let field = WireFieldContext(applicationId: "editor", isSecure: false, caret: nil)
        _ = service.handle(WireRequest(id: 1, body: .activate(session: session, context: field)), from: id)
        let results = await Self.onThread { () -> [ControlFailure?] in
            let engine = EngineControl(limits: Self.limits, selectMode: { mode in
                guard mode == .direct else { return false }
                Task { @MainActor in _ = service.handle(WireRequest(id: 1, body: .setMode(session: session, mode: .direct)), from: id) }
                return true
            }, connect: {
                let (command, host) = Pipe.pair()
                Thread { EngineRequestLoop.serve(host, service: service, isCandidateWindow: false, isCommand: true) }.start()
                return command
            })
            func select(_ mode: InputMode) -> ControlFailure? {
                do {
                    try engine.setMode(mode)
                    return nil
                } catch {
                    return error
                }
            }
            // 1 つ目はもう日本語なので頼まない(頼むと false が返って失敗になる)．3 つ目は OS に頼めない
            return [select(.japanese), select(.direct), select(.japanese)]
        }
        #expect(results == [nil, nil, .failed])
    }

    @Test("動いていないときと，応答せずに閉じる前のバージョンのエンジンと，応えないエンジンを区別する")
    func failures() async {
        let failure = await Self.onThread { () -> [ControlFailure?] in
            func ask(_ connect: @escaping () throws(ControlFailure) -> any EngineByteStream, response: TimeInterval = Self.patience) -> ControlFailure? {
                let engine = EngineControl(limits: .init(response: response, modeChange: 1, modePoll: 0.001, words: 2), connect: connect)
                do {
                    _ = try engine.runningVersion()
                    return nil
                } catch {
                    return error
                }
            }
            let closing = { () throws(ControlFailure) -> any EngineByteStream in
                let (command, host) = Pipe.pair()
                Thread { _ = try? host.readBytes(); host.close() }.start()
                return command
            }
            let kept = Pipe.pair()
            return [ask { () throws(ControlFailure) in throw .notRunning }, ask(closing), ask({ kept.0 }, response: 0.05)]
        }
        #expect(failure == [.notRunning, .unsupported, .failed])
    }
}
