import Foundation
import Testing

@testable import HajimeDomain

/// 初期設定ウィザードのデータと，場面をコマに直す処理．コマの正解(design/onboarding/frames.json)は Rust のテストが書き出し，
/// Windows と Linux の処理も同じファイルと比べる
struct OnboardingPlayerTests {
    private struct Golden: Decodable {
        struct Case: Decodable {
            let page: String
            let values: [String: JSONValue]
            let stills: [Int]
            /// 前のコマから変わった項目だけ
            let frames: [[String: JSONValue]]
        }

        let pace: OnboardingPlayer.Pace
        let cases: [Case]
    }

    private static func data(_ name: String) throws -> Data {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appending(path: "design/onboarding/\(name)"))
    }

    private static func fields(_ frame: OnboardingFrame) -> [String: JSONValue] {
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        return [
            "c": .string(frame.committed), "m": .string(frame.marked), "p": frame.panel ?? .null, "cur": .number(Double(frame.cursor)),
            "mode": text(frame.mode), "app": text(frame.app),
            "sel": frame.selection.map { .array([.number(Double($0.lowerBound)), .number(Double($0.upperBound))]) } ?? .null,
            "after": .string(frame.after), "cap": .string(frame.caption), "hit": text(frame.hit), "keys": .array(frame.keys.map(JSONValue.string)),
            "down": .bool(frame.isDown), "typed": text(frame.typed), "meter": .bool(frame.isMeter), "ms": .number(frame.duration),
        ]
    }

    @Test("コマの並びは Windows・Linux と同じ")
    func framesMatchRust() throws {
        let golden = try JSONDecoder().decode(Golden.self, from: Self.data("frames.json"))
        let guide = try OnboardingGuide.load()
        #expect(Set(golden.cases.map(\.page)) == Set(guide.pages.filter { !$0.scenes.isEmpty }.map(\.id)))
        for item in golden.cases {
            let page = try #require(guide.pages.first { $0.id == item.page })
            let frames = OnboardingPlayer(page: page, pace: golden.pace).frames { item.values[$0] }
            #expect(OnboardingPlayer.stills(frames) == item.stills, "\(item.page)")
            try #require(frames.count == item.frames.count, "\(item.page)")
            var expected = Self.fields(OnboardingFrame())
            for (index, frame) in frames.enumerated() {
                expected.merge(item.frames[index]) { $1 }
                let actual = Self.fields(frame)
                for (name, value) in expected where actual[name] != value {
                    Issue.record("\(item.page) のコマ \(index) の \(name) が違います(読み \(frame.marked))")
                }
            }
        }
    }

    @Test("埋め込んだデータの章とページ")
    func guideLoads() throws {
        let guide = try OnboardingGuide.load()
        #expect(guide.chapters.count == 11)
        #expect(guide.pages.count == 76)
        #expect(guide.pages(in: guide.chapters[0]) == 0..<9 && guide.contentsPage == 8)
        #expect(guide.macKeyLabel("Opt", single: false) == "⌥")
        #expect(guide.macKeyLabel("Enter", single: false) == "Enter")
    }

    private struct Lines: Decodable {
        let text: String
        let width: Double
        let lines: [String]
    }

    @Test("折り返しは Windows・Linux と同じ")
    func linesMatchRust() throws {
        let rows = try JSONDecoder().decode([Lines].self, from: Self.data("lines.json"))
        #expect(!rows.isEmpty)
        for row in rows {
            // 英数字は 0.56，ほかは 1 の幅で数える(lines.json を書いた Rust のテストと同じ)
            let lines = OnboardingLines.lines(row.text, width: row.width) { line in
                line.reduce(0) { $0 + ($1.isASCII ? 0.56 : 1) }
            }
            #expect(lines == row.lines, "\(row.text)")
        }
    }

    /// 既定が OS で違う項目．どれかの OS でオフなら，show を残しておく
    private static let platformDependent: Set<String> = ["showsModeIndicator", "handwriting"]

    @Test("仮に見せる値(show)は，どれも既定の値と違う")
    func assumedValuesDifferFromDefaults() throws {
        let defaults = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(DefaultSettings.settings))
        for page in try OnboardingGuide.load().pages {
            for (name, value) in page.show ?? [:] where !Self.platformDependent.contains(name) {
                let current = try #require(defaults[name], "\(name)")
                #expect(current != value, "\(page.id): \(name) の既定はもう \(OnboardingPlayer.keyText(value)) なので，show は要らない")
            }
        }
    }

    /// 「既定」の印は，エンジンが答える既定値と同じ選択肢に付ける．その値が選択肢と範囲にあり，
    /// Windows と Linux の見本の値(fixtures/sample.json)とも同じかを確かめる
    @Test("選択肢と範囲に DefaultSettings の値がある")
    func defaultsAreAmongOptions() throws {
        struct Sample: Decodable { let defaults: [String: JSONValue] }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sample = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: root.appending(path: "apps/windows/crates/settings/fixtures/sample.json"))).defaults
        let defaults = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(DefaultSettings.settings))
        func value(_ name: String, in values: [String: JSONValue]) -> JSONValue? {
            name.split(separator: ".").reduce(JSONValue.object(values) as JSONValue?) { value, key in
                guard case .object(let object)? = value else { return nil }
                return object[String(key)]
            }
        }
        for (name, setting) in try OnboardingGuide.load().settings where !name.hasPrefix("@") {
            let current = try #require(value(name, in: defaults), "\(name)")
            switch (setting.kind, current) {
            case (.toggle, .bool): break
            case (.pick, .string(let text)): #expect(setting.options?.contains { $0.value == text } == true, "\(name): \(text)")
            case (.num, .number(let number)): #expect((setting.min ?? 0)...(setting.max ?? 0) ~= number, "\(name): \(number)")
            case (.list, _), (.note, _): continue
            default: Issue.record("\(name) の種類が既定の値と合いません")
            }
            // 見本の値は Windows と Linux のもの
            guard !Self.platformDependent.contains(name) else { continue }
            #expect(value(name, in: sample) == current, "\(name): fixtures/sample.json の既定が DefaultSettings と違う")
        }
    }

    private struct Templates: Decodable {
        struct Moment: Decodable {
            let year: Int, month: Int, day: Int, weekday: Int, hour: Int, minute: Int
        }

        let now: Moment
        let values: [String: String]
    }

    @Test("見本の書式は，製品の TextTemplate で今の値になる")
    func templatesExpand() throws {
        let known = try JSONDecoder().decode(Templates.self, from: Self.data("templates.json"))
        let now = CalendarDate(year: known.now.year, month: known.now.month, day: known.now.day, weekday: known.now.weekday,
                               hour: known.now.hour, minute: known.now.minute)
        let values = TextTemplate.Values(now: now)
        for (template, value) in known.values { #expect(TextTemplate.expand(template, values: values) == value, "\(template)") }
        // ページで使う書式は，どれも templates.json に値がある(無ければ，見本の比べで確かめられない)
        for template in try OnboardingGuide.load().pages.flatMap({ ($0.vars ?? [:]).values.compactMap(\.template) }) {
            let replaced = known.values.reduce(template) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
            #expect(replaced == TextTemplate.expand(template, values: values), "\(template)")
        }
    }

    /// パレットのウィンドウが自分で受け取るキー．キー設定の表には無い
    private static let paletteKeys: Set<String> = ["Shift+Enter", "Ctrl+Tab", "Ctrl+D"]

    @Test("案内するキーは，この OS の標準のキー設定の表にある")
    func guidedKeysExist() throws {
        let strokes = Set(KeymapPreset.standard.keymap.entries.map(\.stroke))
        #if os(macOS)
        let platform = ["all", "mac"]
        #else
        let platform = ["all", "win"]
        #endif
        for page in try OnboardingGuide.load().pages {
            let texts = [page.body, page.try?.text ?? ""] + platform.compactMap { page.os?[$0] }
            let written = texts.flatMap { text in text.matches(of: /\{([A-Za-z]+(?:\+[^\s{}]+)+)\}/).map { String($0.1) } }
            for key in written + (page.ops ?? []).map(\.key) where !Self.paletteKeys.contains(key) {
                let names = ["Opt": "Option", "Esc": "Escape"]
                let notation = key.split(separator: "+").map { part in
                    names[String(part)] ?? (part.count == 1 ? part.lowercased() : String(part))
                }.joined(separator: " ")
                let stroke = try #require(KeyStroke(notation: notation), "\(page.id): \(key)")
                #expect(strokes.contains(stroke), "\(page.id): \(key) は標準の表に無い")
            }
        }
    }
}
