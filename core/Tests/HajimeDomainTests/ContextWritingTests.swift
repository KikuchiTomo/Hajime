import HajimeDomain
import Testing

@Suite("前後の文字で書き方が決まる語の直し")
struct ContextWritingTests {
    @Test("前後の文字が一覧と同じときだけ当たる")
    func matchesOnlyInContext() {
        #expect(ContextWriting.matches(in: "道をとおりぬける").map(\.replacement) == ["通"])
        #expect(ContextWriting.matches(in: "道をとおるひと").isEmpty)
        #expect(ContextWriting.matches(in: "業社の人").map(\.replacement) == ["者"])
    }

    @Test("文の先頭と終わりを前後の文字として扱う")
    func sentenceEdges() {
        #expect(ContextWriting.matches(in: "折、").map(\.replacement) == ["おり"])
        #expect(ContextWriting.matches(in: "折、").first?.range == 0 ..< 1)
        #expect(ContextWriting.matches(in: "この折、").isEmpty)
    }

    @Test("一覧に載る語だけを，調べる語とする")
    func hasRuleOnlyForListedWords() {
        #expect(["折", "し", "とお", "社"].allSatisfy(ContextWriting.hasRule(for:)))
        #expect(!["", "と", "しる", "折る", "社会", "道"].contains(where: ContextWriting.hasRule(for:)))
        // 互換漢字の「社」(U+FA4C)は，普通の「社」と同じ語とみなす
        #expect(ContextWriting.hasRule(for: "\u{FA4C}"))
        #expect(ContextWriting.matches(in: "業\u{FA4C}の人").map(\.replacement) == ["者"])
    }
}
