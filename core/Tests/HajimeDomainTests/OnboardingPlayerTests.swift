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
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let golden = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: root.appending(path: "design/onboarding/frames.json")))
        let guide = try OnboardingGuide.load()
        #expect(Set(golden.cases.map(\.page)) == Set(guide.pages.map(\.id)))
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
        #expect(guide.pages.count == 75)
        #expect(guide.pages(in: guide.chapters[0]) == 0..<8)
        #expect(guide.macKeyLabel("Opt", single: false) == "⌥")
        #expect(guide.macKeyLabel("Enter", single: false) == "Enter")
    }
}
