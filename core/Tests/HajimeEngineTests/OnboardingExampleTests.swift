import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

private let environment = ProcessInfo.processInfo.environment
/// 本物の AI と同梱の辞書があるときだけ確かめる(どちらかが無いと，変換の結果がアプリと違う)
private let hasProductModels = environment["HAJIME_ZENZAI_MODEL"] != nil && environment["HAJIME_BUNDLED_DICTIONARY"] != nil

/// 初期設定ウィザードの見本の変換の結果(design/onboarding/pages.json)が，本物のエンジンの結果と同じかを確かめる．
/// 変換が良くなって結果が変わったときに，紹介だけ古いまま残るのを防ぐ．流し方:
///   HAJIME_ZENZAI_MODEL=… HAJIME_BUNDLED_DICTIONARY=… swift test --package-path core -c release --filter OnboardingExampleTests
@Suite("初期設定の見本の変換(本物の AI と辞書)", .enabled(if: hasProductModels))
@MainActor
struct OnboardingExampleTests {
    /// 利用者が登録した語・今日の日付・外の状態で決まるので，エンジンだけでは確かめられないページ
    private static let skipped: Set<String> = [
        "date", "commands", "words", "templates", "linked", "learning", "learned", "romaji", "thumb", "symbol-keys", "code", "hand-shift",
    ]

    private struct Expectation {
        let page: String
        let keys: String
        /// 打ち終えて止まったときの文
        var live: String?
        /// Space で変換したときに候補に並ぶ文字
        var candidates: [String] = []
    }

    /// 設定の値．show(既定がオフの機能で仮に見せる値)を重ねる
    private static func values(_ page: OnboardingGuide.Page) throws -> [String: JSONValue] {
        let encoded = try JSONEncoder().encode(DefaultSettings.settings)
        return try JSONDecoder().decode([String: JSONValue].self, from: encoded).merging(page.show ?? [:]) { $1 }
    }

    private static func lookup(_ name: String, in values: [String: JSONValue]) -> JSONValue? {
        if name == "@os" { return .string("mac") }
        return name.split(separator: ".").reduce(JSONValue.object(values) as JSONValue?) { value, key in
            guard case .object(let object)? = value else { return nil }
            return object[String(key)]
        }
    }

    /// 場面の「打つ → 変わる」「打つ → Space → 候補」の組を取り出す
    private static func expectations(_ page: OnboardingGuide.Page) throws -> [Expectation] {
        let values = try values(page)
        let pace = OnboardingPlayer.Pace(keystroke: 1, press: 1, hold: 1, lead: 1, meter: 1)
        var expectations: [Expectation] = []
        var keys = ""
        for frame in OnboardingPlayer(page: page, pace: pace).frames({ lookup($0, in: values) }) {
            if let typed = frame.typed {
                keys += typed
                continue
            }
            if frame.marked.isEmpty { keys = "" }
            guard !keys.isEmpty, !frame.isDown, frame.segments.first?.style != .reading else { continue }
            if frame.keys.isEmpty, frame.panel == nil {
                expectations.append(Expectation(page: page.id, keys: keys, live: frame.segments.map(\.text).joined()))
            } else if frame.keys == ["Space"], frame.segments.count == 1, case .object(let panel)? = frame.panel, case .array(let list)? = panel["a"] {
                let texts = list.compactMap { if case .string(let text) = $0 { text } else { nil } }
                expectations.append(Expectation(page: page.id, keys: keys, candidates: texts))
            }
            keys = ""
        }
        return expectations
    }

    @Test("見本の変換の結果と候補は，本物のエンジンで出るものと同じ")
    func examplesMatchEngine() async throws {
        let guide = try OnboardingGuide.load()
        for page in guide.pages where !Self.skipped.contains(page.id) {
            let expectations = try Self.expectations(page)
            guard !expectations.isEmpty else { continue }
            let settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Self.values(page)))
            let setup = try await SettingsExampleTests().setup(words: ["google", "zoom", "memo"]) { $0 = settings }
            for expected in expectations {
                if let live = expected.live {
                    let shown = Self.settled(setup, typing: expected.keys)
                    #expect(shown == live, "\(expected.page): \(expected.keys)")
                }
                let listed = setup.converter.listCandidates(for: Self.reading(expected.keys)).map(\.text)
                let missing = expected.candidates.filter { !listed.contains($0) }
                // 見本を直せるように，出なかったものと，本物の候補の先頭を出す(どちらも見本の文字で，利用者の入力ではない)
                #expect(missing.isEmpty, "\(expected.page): \(expected.keys) に出ない \(missing)．本物の候補 \(listed.prefix(9))")
            }
            withExtendedLifetime(setup.engine) {}
        }
    }

    private static func reading(_ keys: String) -> String {
        var composition = Composition()
        for key in keys { composition.insertRomaji(key) }
        return composition.displayReading
    }

    /// 打って手を止めたあとの，入力中の文字
    private static func settled(_ setup: SettingsExampleTests.Setup, typing keys: String) -> String {
        let session = InputSession(converter: setup.converter, lexicon: setup.lexicon, settings: setup.settings)
        var shown = ""
        func apply(_ actions: [ClientAction]) {
            for case .setMarkedText(let text) in actions { shown = text.segments.map(\.text).joined() }
        }
        for character in keys {
            apply(session.handle(KeyEvent(character == " " ? .space : .character(character)), context: InputContext()).actions)
            for step in session.followUps(context: InputContext()) { apply(step()) }
        }
        apply(session.settle(context: InputContext()))
        for step in session.followUps(context: InputContext()) { apply(step()) }
        return shown
    }
}
