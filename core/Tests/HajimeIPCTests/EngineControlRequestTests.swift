import Foundation
import HajimeApplication
import HajimeDomain
@testable import HajimeIPC
import HajimeTestSupport
import Testing

@MainActor
@Suite("コマンド(hajime-ime)の要求の扱い")
struct EngineControlRequestTests {
    private let settings: FakeSettings
    private let service: EngineService
    private let sent: Box<[WireUiCommand]>

    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        initial.userDictionary = [UserDictionaryEntry(reading: "はじめ", word: "一")]
        let settings = FakeSettings(initial)
        let sent = Box<[WireUiCommand]>([])
        let makeSession = { InputSession(converter: FakeConverter([:]), lexicon: FakeLexicon(), settings: settings) }
        self.settings = settings
        self.sent = sent
        service = EngineService(
            makeSession: makeSession, settings: settings, ui: { _ in }, openSettings: { _ in },
            services: SettingsServices(version: "1.2.3"),
            clientDisplay: EngineService.ClientDisplay(makeSession: makeSession, makeWindowSession: makeSession, ui: { sent.value.append($0) })
        )
    }

    private static let field = WireFieldContext(applicationId: "editor", isSecure: false, caret: nil)

    private func ask(_ body: WireRequestBody, from id: EngineService.ConnectionID) -> WireResponseBody {
        service.handle(WireRequest(id: 1, body: body), from: id).body
    }

    /// 入力欄の側の接続と，そのセッション
    private func openSession() throws -> (id: EngineService.ConnectionID, session: UInt32) {
        let id = service.connect(hasGreeted: true)
        guard case .sessionOpened(let session, _) = ask(.openSession, from: id) else { throw CancellationError() }
        return (id, session)
    }

    @Test("R-40: 今の入力先の入力モードを答え，入力先から外れたら答えない")
    func followsTheFocusedSession() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: nil))
        let first = try openSession()
        let second = try openSession()
        _ = ask(.activate(session: first.session, context: Self.field), from: first.id)
        _ = ask(.setMode(session: first.session, mode: .direct), from: first.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: .direct))
        // 次の入力先に入ったあとで，前の入力先から外れた知らせが遅れて届いても，今の入力先を忘れない
        _ = ask(.activate(session: second.session, context: Self.field), from: second.id)
        _ = ask(.setMode(session: second.session, mode: .japanese), from: second.id)
        _ = ask(.deactivate(session: first.session, leaves: nil), from: first.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
        _ = ask(.deactivate(session: second.session, leaves: nil), from: second.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: nil))
    }

    @Test("R-40: IBus は入力先から外れたことを abandon で知らせる．組み立てをやめただけなら，入力先のまま")
    func abandonEndsOnlyWhenItLeaves() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        let input = try openSession()
        _ = ask(.activate(session: input.session, context: Self.field), from: input.id)
        for leaves in [nil, false] as [Bool?] {
            _ = ask(.abandon(session: input.session, shown: "", leaves: leaves), from: input.id)
            #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
        }
        _ = ask(.abandon(session: input.session, shown: "", leaves: true), from: input.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: nil))
    }

    /// 前のバージョンの Fcitx 5 の GTK の部品は，Hajime IME が使わなかったキー(Return や Esc)のたびに reset を送る．アドオンはそれを deactivate で知らせる
    /// Windows の DLL は，同じアプリの別の欄に移ったときも，activate を送り直さずに deactivate だけを送る
    @Test("R-40: まだ入力先のまま組み立てをやめた deactivate では，今の入力先のまま．外れたあとに戻ったときも入力先になる")
    func resettingKeepsTheFocusedSession() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        let input = try openSession()
        _ = ask(.activate(session: input.session, context: Self.field), from: input.id)
        _ = ask(.deactivate(session: input.session, leaves: false), from: input.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
        _ = ask(.deactivate(session: input.session, leaves: true), from: input.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: nil))
        _ = ask(.deactivate(session: input.session, leaves: false), from: input.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
    }

    @Test("R-40: 入力欄の側のプロセスが終わったら，今の入力先は無い")
    func disconnecting() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        let input = try openSession()
        _ = ask(.activate(session: input.session, context: Self.field), from: input.id)
        service.disconnect(input.id)
        #expect(ask(.readControlStatus, from: command) == .controlStatus(version: "1.2.3", mode: nil))
    }

    @Test("R-40: 入力モードの切り替えは入力欄の側に頼む．入力先が無いときと，もうそのモードのときは頼まない")
    func selectMode() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        #expect(ask(.selectMode(mode: .direct), from: command) == .controlStatus(version: "1.2.3", mode: nil))
        #expect(sent.value.isEmpty)
        let input = try openSession()
        _ = ask(.activate(session: input.session, context: Self.field), from: input.id)
        sent.value = []
        #expect(ask(.selectMode(mode: .japanese), from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
        #expect(sent.value.isEmpty)
        // 変えるのは入力欄の側なので，答えた時点ではまだ前のモード
        #expect(ask(.selectMode(mode: .direct), from: command) == .controlStatus(version: "1.2.3", mode: .japanese))
        #expect(sent.value == [.selectMode(mode: .direct)])
    }

    @Test("コマンドの要求は，入力先のアプリの接続では受けない")
    func refusesApplications() {
        let application = service.connect(hasGreeted: true)
        for body in [WireRequestBody.readControlStatus, .selectMode(mode: .direct)] {
            #expect(ask(body, from: application) == .error(code: .malformed))
        }
    }

    @Test("コマンドの接続では，コマンドが使う要求だけを受ける", arguments: [
        WireRequestBody.openSession, .importUserDictionary(path: "/tmp/a"), .exportUserDictionary(path: "/tmp/a"), .resetLearning, .syncNow,
        .setSyncFolder(path: "/tmp/a"), .readLearned(offset: 0, limit: 1), .readUsage, .takeWordRegistration, .readTargets,
    ])
    func acceptsOnlyItsOwn(body: WireRequestBody) {
        let command = service.connect(isCommand: true, hasGreeted: true)
        #expect(ask(body, from: command) == .error(code: .malformed))
    }

    @Test("すべての設定を読むとき，コマンドには一覧の中身(登録した語など)を渡さない．名前を指せば渡す")
    func summary() throws {
        let command = service.connect(isCommand: true, hasGreeted: true)
        guard case .settingsFields(let all) = ask(.readSettingsFields(names: [], defaults: false), from: command),
              case .settingsFields(let named) = ask(.readSettingsFields(names: ["userDictionary"], defaults: false), from: command) else {
            Issue.record("設定を読めない")
            return
        }
        let fields = try JSONDecoder().decode([String: JSONValue].self, from: Data(all.utf8))
        #expect(fields["userDictionary"] == .array([]))
        #expect(fields["liveConversion"] == .bool(false))
        #expect(named.contains("はじめ"))
    }

    @Test("コマンドからは，通信と AI モデルの設定と，一覧の設定を変えられない．設定の画面からは変えられる")
    func readOnlyFields() {
        let command = service.connect(isCommand: true, hasGreeted: true)
        let window = service.connect(isSettingsApp: true, hasGreeted: true)
        for values in [#"{"checksForUpdates":true}"#, #"{"liveConversion":true,"checksForUpdates":true}"#, #"{"userDictionary":[]}"#] {
            #expect(ask(.writeSettingsFields(values: values), from: command) == .error(code: .malformed))
        }
        #expect(!settings.current.checksForUpdates && !settings.current.liveConversion && settings.current.userDictionary.count == 1)
        #expect(ask(.writeSettingsFields(values: #"{"checksForUpdates":true}"#), from: window) == .settingsFields(values: #"{"checksForUpdates":true}"#))
        #expect(ask(.writeSettingsFields(values: #"{"liveConversion":true}"#), from: command) == .settingsFields(values: #"{"liveConversion":true}"#))
    }
}
