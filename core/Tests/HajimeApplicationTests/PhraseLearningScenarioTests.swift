import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 確定した語句を学ぶかを，次の入力が始まるときに決める(R-33)
@Suite("R-33: 確定してすぐ消した語句を学ばない")
@MainActor
struct PhraseLearningScenarioTests {
    private static func harness() -> Harness {
        let harness = Harness(converter: FakeConverter(["きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil)]]), calendar: FakeCalendar(), learnsContext: true)
        harness.context.precedingText = "前の文．"
        return harness
    }

    /// 「今日」を確定し，アプリの文字を合わせる
    private static func commit(_ harness: Harness) {
        harness.type("kyou")
        harness.press(.space)
        harness.press(.enter)
        harness.context.precedingText = "前の文．今日"
        #expect(harness.converter.settledPhrases.isEmpty)
    }

    @Test("続けて打てば学ぶ")
    func keepsTyping() {
        let harness = Self.harness()
        Self.commit(harness)
        harness.type("a")
        #expect(harness.converter.settledPhrases == [false])
    }

    @Test("確定した直後の Backspace で，学ばない")
    func backspace() {
        let harness = Self.harness()
        Self.commit(harness)
        harness.press(.backspace)
        #expect(harness.converter.settledPhrases == [true])
    }

    @Test("Backspace がこちらに届かないアプリでも，次に打つときに確定した文字の終わりが消えていれば学ばない", arguments: ["前の文．今", "前の文．"])
    func erasedText(remaining: String) {
        let harness = Self.harness()
        Self.commit(harness)
        harness.context.precedingText = remaining
        harness.type("a")
        #expect(harness.converter.settledPhrases == [true])
    }

    @Test("送信して欄が空になったとき，別の文字の後ろに移ったとき，前の文字が読めないときは学ぶ", arguments: ["", "別の文", "前の", nil])
    func movedAway(preceding: String?) {
        let harness = Self.harness()
        Self.commit(harness)
        harness.context.precedingText = preceding
        harness.type("a")
        #expect(harness.converter.settledPhrases == [false])
    }

    @Test("矢印のキーだけでは決めない")
    func arrows() {
        let harness = Self.harness()
        Self.commit(harness)
        harness.press(.left)
        #expect(harness.converter.settledPhrases.isEmpty)
    }

    @Test("一覧で第 1 候補でないものを選んで確定した語句は，選び直したものとして渡す")
    func chosen() {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = Harness(converter: FakeConverter(["きょう": [("今日", nil), ("京", nil)]]), settings: settings, calendar: FakeCalendar(), learnsContext: true)
        harness.type("kyou")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.converter.learnedPhrases == ["今日"])
        #expect(harness.converter.chosenPhrases.isEmpty)
        harness.type("kyou")
        harness.press(.space)
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.converter.chosenPhrases == ["京"])
    }

    /// 「かえる」の候補を持つ変換器．第 1 候補は「カエル」
    private static func kaeru(_ settings: Settings = DefaultSettings.settings) -> Harness {
        let converter = FakeConverter(["かえる": [("カエル", nil), ("変える", nil), ("帰る", nil), ("買える", nil)]])
        return Harness(converter: converter, settings: settings, calendar: FakeCalendar(), learnsContext: true)
    }

    private static func converted(_ harness: Harness) -> String {
        harness.type("kaeru")
        harness.press(.space)
        return harness.marked.text
    }

    @Test("選び直して確定した語は，語の全体を覚え，次から先に出る．前に別の候補を選んでいても負けない")
    func latestChoiceWins() {
        let harness = Self.kaeru()
        #expect(Self.converted(harness) == "カエル")
        harness.press(.space)
        harness.press(.enter)
        #expect(Self.converted(harness) == "変える")
        for _ in 0..<6 where harness.marked.text != "買える" { harness.press(.space) }
        harness.press(.enter)
        let records = harness.corrections.ledger.records
        #expect(records.map(\.reading) == ["かえる"])
        #expect(records.map(\.chosen) == ["買える"])
        #expect(Self.converted(harness) == "買える")
    }

    @Test("前の版が送りがなを除いて書いた行から出た表記も，選び直せば行が消え，新しい表記が先に出る")
    func replacesPartialRecord() {
        let harness = Self.kaeru()
        harness.converter.table["かえる"] = [("変える", nil), ("買える", nil), ("帰る", nil)]
        harness.corrections.update {
            $0.record(CorrectionRecord(source: .reselected, reading: "か", rejected: "変", chosen: "買", ending: "え"), day: 1)
        }
        #expect(Self.converted(harness) == "買える")
        for _ in 0..<6 where harness.marked.text != "帰る" { harness.press(.space) }
        harness.press(.enter)
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["帰る"])
        #expect(Self.converted(harness) == "帰る")
    }

    @Test("入力欄を離れて確定したときは，選んでいた候補を選び直したものとして覚えない", arguments: [true, false])
    func leavingDoesNotRecord(contextLearning: Bool) {
        var settings = DefaultSettings.settings
        settings.contextLearning = contextLearning
        let harness = Self.kaeru(settings)
        _ = Self.converted(harness)
        harness.press(.space)
        #expect(harness.marked.text == "変える")
        #expect(harness.session.deactivate().contains(.commit("変える")))
        #expect(harness.corrections.ledger.isEmpty)
        #expect(harness.converter.committed.isEmpty)
        #expect(harness.converter.learnedPhrases.isEmpty)
        // 次の入力の選び直しは，ふつうに覚える
        _ = Self.converted(harness)
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["変える"])
    }
}
