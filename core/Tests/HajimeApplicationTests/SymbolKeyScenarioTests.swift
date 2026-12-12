import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 記号のキーの文字を 1 つずつ変える設定(R-10)で，打つ・変換・取り消し・確定の流れを確かめる
@MainActor
@Suite("記号のキーの文字")
struct SymbolKeyScenarioTests {
    /// keys を半角にした入力欄
    private func harness(halfwidth keys: [String], live: Bool = false, _ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.liveConversion = live
        for key in keys { SymbolRuleEditing.save(SymbolRule(kind: .key, input: key, output: key), in: &settings) }
        change(&settings)
        return Harness(converter: FakeConverter(["きょう": [("今日", nil), ("京", nil)], "きょう!": [("今日!", nil)], "す": [("酢", nil)]]), settings: settings)
    }

    @Test("何も打っていないときの半角の記号は，Enter を待たずに入る．続けて打った日本語はふつうに変換できる")
    func commitsWhenIdle() {
        let harness = harness(halfwidth: ["#", "*", "["])
        harness.type("#")
        #expect(harness.lastResult.handled)
        #expect(harness.committed == "#")
        #expect(!harness.session.isComposing)
        harness.type("*[")
        #expect(harness.committed == "#*[")
        harness.type("kyou")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "#*[今日")
    }

    @Test("日本語のあとの半角の記号は読みに入り，変換しても Esc で戻しても半角のまま．Backspace では 1 文字ずつ消える", arguments: [false, true])
    func keepsWidthWhileComposing(live: Bool) {
        let harness = harness(halfwidth: ["!"], live: live)
        harness.type("kyou!")
        harness.settle()
        #expect(harness.marked.text == (live ? "今日!" : "きょう!"))
        harness.press(.space)
        #expect(harness.marked.text == "今日!")
        harness.press(.escape)
        harness.press(.backspace)
        harness.settle()
        #expect(harness.marked.text == (live ? "今日" : "きょう"))
        harness.type("!")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "今日!")
    }

    @Test("確定の取り消しで，半角の記号ごと確定する前に戻る")
    func undoCommit() {
        let harness = harness(halfwidth: ["!"])
        harness.context.precedingText = ""
        harness.type("kyou!")
        harness.press(.space)
        harness.press(.enter)
        harness.context.precedingText = harness.committed
        harness.press(.backspace, .control)
        #expect(harness.committed.isEmpty)
        #expect(harness.marked.text == "今日!")
    }

    @Test("変えていない記号は今までどおり全角．エディタとターミナルでは，半角の記号をアプリに渡す")
    func leavesOthers() {
        let harness = harness(halfwidth: ["#"])
        harness.type("?")
        #expect(harness.marked.text == "？")
        harness.press(.escape)
        harness.context.profile = .programming
        harness.type("#")
        #expect(!harness.lastResult.handled)
        #expect(harness.committed.isEmpty)
    }

    @Test("半角にした「？」でも「？と！で確定」が働き，句読点を変えても「句読点で確定」が働く")
    func commitSettings() {
        let question = harness(halfwidth: ["?"]) { $0.questionExclamationCommits = true }
        question.type("kyou?")
        #expect(question.committed == "きょう?")
        let comma = harness(halfwidth: []) {
            $0.punctuationCommits = true
            SymbolRuleEditing.save(SymbolRule(kind: .key, input: ",", output: "，"), in: &$0)
        }
        comma.type("kyou,")
        #expect(comma.committed == "きょう，")
    }

    @Test("数字のあいだの「:」「/」は，記号のキーの文字を変えても区切りになる")
    func digitSeparators() {
        let harness = harness(halfwidth: []) { SymbolRuleEditing.save(SymbolRule(kind: .key, input: ":", output: "︰"), in: &$0) }
        harness.type("12:30")
        #expect(harness.marked.text == "12:30")
    }

    @Test("変換している途中に半角の記号を打つと，選んでいる候補を確定してから半角の記号が入る")
    func whileConverting() {
        let harness = harness(halfwidth: ["#"])
        harness.type("kyou")
        harness.press(.space)
        harness.type("#")
        #expect(harness.committed == "今日#")
        #expect(!harness.session.isComposing)
    }

    @Test("閉じ括弧だけが残っているときに半角の記号を打つと，括弧の中に入り，閉じ括弧は見えたまま")
    func insideBrackets() {
        let harness = harness(halfwidth: ["#"]) {
            $0.autoClosingBrackets = true
            $0.punctuationCommits = true
        }
        harness.type("[a.")
        #expect(harness.committed == "「あ。")
        #expect(harness.marked.text == "」")
        harness.type("#")
        #expect(harness.committed == "「あ。#")
        #expect(harness.marked.text == "」")
        harness.press(.enter)
        #expect(harness.committed == "「あ。#」")
        #expect(!harness.session.isComposing)
    }
}
