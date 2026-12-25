import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 入力中の読みの途中へ入力位置を動かして直す(R-38)流れを，打つ・動かす・直す・変換・取り消し・確定で確かめる
@MainActor
@Suite("読みの途中の編集")
struct ReadingCaretScenarioTests {
    private func harness(live: Bool = false, _ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.liveConversion = live
        settings.candidatePresentation = .list
        change(&settings)
        return Harness(converter: FakeConverter([
            "きょうは": [("今日は", nil)], "きょうも": [("今日も", nil)], "きのうは": [("昨日は", nil)], "きょうのは": [("今日のは", nil)],
        ]), settings: settings)
    }

    @Test("R-38: ← で戻って足りない文字を足し，Space で変換して確定する", arguments: [false, true])
    func inserts(live: Bool) {
        let harness = harness(live: live)
        harness.type("kyouha")
        harness.settle()
        harness.press(.left)
        // 動かしているあいだは，ライブ変換をやめて読みと入力位置を見せる
        #expect(harness.marked.text == "きょうは")
        #expect(harness.marked.caret == 3)
        harness.type("no")
        #expect(harness.marked.text == "きょうのは")
        #expect(harness.marked.caret == 4)
        // 打鍵が止まっても，直している途中の表示は変わらない
        harness.settle()
        #expect(harness.marked.text == "きょうのは")
        harness.press(.space)
        #expect(harness.marked.text == "今日のは")
        harness.press(.enter)
        #expect(harness.committed == "今日のは")
    }

    @Test("R-38: 大文字のあとに続けて打った英字は，読みの途中でも末尾で打つときと同じに扱う", arguments: [true, false])
    func capitalRunInTheMiddle(startsAlphabet: Bool) {
        // 末尾で打ったときの読み
        let tail = harness { $0.shiftStartsAlphabet = startsAlphabet }
        tail.type("kyouHello-wo")
        // 途中に入れたときは，同じ文字を入力位置に入れた読み(右に「は」が残る)になる
        let middle = harness { $0.shiftStartsAlphabet = startsAlphabet }
        middle.type("kyouha")
        middle.press(.left)
        middle.type("Hello-wo")
        #expect(middle.marked.text == tail.marked.text + "は")
        if startsAlphabet {
            // 大文字から始めた英字は，英字のまま入る
            #expect(middle.marked.text == "きょうHello-woは")
        }
    }

    @Test("R-38: 入力位置を動かしたら，大文字から始めた英字の続きは終わる(動かした先ではローマ字)")
    func capitalRunEndsWhenTheCaretMoves() {
        let harness = harness { $0.shiftStartsAlphabet = true }
        harness.type("kyouha")
        harness.press(.left)
        harness.type("A")
        harness.press(.left)
        harness.type("ka")
        #expect(harness.marked.text == "きょうかAは")
    }

    @Test("R-38: Backspace は左，Delete は右の 1 文字を消す．消す文字が無ければ何もしない")
    func deletes() {
        let harness = harness()
        harness.type("kyouha")
        harness.press(.left)
        harness.press(.backspace)
        #expect(harness.marked.text == "きょは")
        #expect(harness.marked.caret == 2)
        harness.press(.home)
        harness.press(.backspace)
        #expect(harness.marked.text == "きょは" && harness.marked.caret == 0)
        harness.press(.delete)
        #expect(harness.marked.text == "ょは")
        harness.press(.delete)
        harness.press(.delete)
        // 読みが無くなったら，入力を終える
        #expect(harness.marked.text.isEmpty)
        #expect(!harness.session.isComposing)
        harness.press(.left)
        #expect(!harness.lastResult.handled)
    }

    @Test("R-38: 末尾に戻すと，打っている途中と同じに続けられる．動かしただけなら変換も変わらない", arguments: [KeyEvent.Key.end, .right])
    func returnsToEnd(key: KeyEvent.Key) {
        let harness = harness(live: true)
        harness.type("kyouha")
        harness.settle()
        #expect(harness.marked.text == "今日は")
        harness.press(.left)
        harness.press(key)
        harness.settle()
        #expect(harness.marked.text == "今日は")
        harness.press(.backspace)
        harness.type("mo")
        harness.settle()
        #expect(harness.marked.text == "今日も")
        harness.press(.enter)
        #expect(harness.committed == "今日も")
    }

    @Test("R-38: 途中で Enter を押すと，見えている読みのまま確定する．打ちかけのローマ字も見えているとおり")
    func commits() {
        let harness = harness(live: true)
        harness.type("kyouha")
        harness.press(.left)
        harness.type("k")
        #expect(harness.marked.text == "きょうkは")
        harness.press(.enter)
        #expect(harness.committed == "きょうkは")
        #expect(!harness.session.isComposing)
    }

    @Test("R-38: Esc は編集だけをやめ，直した読みを残す．もう一度押すと，ふつうの取り消しになる")
    func escapes() {
        let harness = harness(live: true)
        harness.type("kyouha")
        harness.press(.left)
        harness.type("no")
        harness.press(.escape)
        harness.settle()
        #expect(harness.marked.text == "今日のは")
        #expect(harness.committed.isEmpty)
    }

    @Test("R-38: 途中で入力欄を離れると，見えている読みを確定する．次の入力は末尾から始まる")
    func leavesField() {
        let harness = harness()
        harness.type("kyouha")
        harness.press(.home)
        harness.type("a")
        #expect(harness.session.deactivate().contains(.commit("あきょうは")))
        harness.type("kyou")
        #expect(harness.marked.text == "きょう")
    }

    @Test("R-38: 変換中と，何も打っていないときの ← は今までどおり")
    func leavesOtherStates() {
        let harness = harness()
        harness.press(.left)
        #expect(!harness.lastResult.handled)
        harness.type("kyouha")
        harness.press(.space)
        harness.press(.left)
        #expect(harness.marked.text == "今日は")
        harness.press(.enter)
        #expect(harness.committed == "今日は")
    }

    @Test("R-38: 途中に記号と数字と大文字を入れられる．句読点で確定する設定でも，途中では確定しない")
    func symbols() {
        let harness = harness { $0.punctuationCommits = true }
        harness.type("kyouha")
        harness.press(.left)
        harness.type(",2A")
        #expect(harness.marked.text == "きょう、2Aは")
        #expect(harness.committed.isEmpty)
    }

    @Test("R-38: 動かしただけで Enter を押しても，見えている読みのまま確定する．打ったキーから読み直さない", arguments: [
        ("hon", "ほん"), ("konya", "こにゃ"),
    ])
    func commitsShownReading(keys: String, shown: String) {
        let harness = Harness(converter: FakeConverter(["こんや": [("今夜", nil)], "ほん": [("本", nil)]]))
        harness.converter.scores = ["こんや": -5, "こにゃ": -40]
        harness.type(keys)
        harness.press(.left)
        #expect(harness.marked.text == shown)
        harness.press(.enter)
        #expect(harness.committed == shown)
        #expect(!harness.session.isComposing)
        // 入力欄を離れたときも同じ
        harness.type(keys)
        harness.press(.left)
        #expect(harness.session.deactivate().contains(.commit(shown)))
    }
}
