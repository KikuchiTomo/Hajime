import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 開き括弧を打つと閉じ括弧も入力位置の右に置き，括弧の中に続けて打てる．閉じ括弧は読みに入れず，確定するときに後ろへ付ける
@MainActor
@Suite("閉じ括弧の自動入力(R-28)")
struct BracketPairScenarioTests {
    private static func converter() -> FakeConverter {
        FakeConverter([
            "「きょう": [("「今日", nil)], "きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil), ("飴", nil)], "「きょうあめ": [("「今日雨", nil)],
            "は": [("は", nil)], "あす": [("明日", nil)],
        ])
    }

    private func harness(live: Bool = false, _ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.liveConversion = live
        settings.autoClosingBrackets = true
        change(&settings)
        return Harness(converter: Self.converter(), settings: settings)
    }

    @Test("R-28: 開き括弧を打つと閉じ括弧を入力位置の右に置く", arguments: [("[", "「」"), ("(", "（）"), ("{", "｛｝"), ("z[", "『』")])
    func placesCloser(keys: String, shown: String) {
        let harness = harness()
        harness.type(keys)
        #expect(harness.marked.text == shown)
        #expect(harness.marked.caret == 1)
        harness.press(.enter)
        #expect(harness.committed == shown)
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
    }

    @Test("R-28: 括弧の中に打って変換し，確定すると閉じ括弧まで入る(ライブ変換のオン・オフ)", arguments: [false, true])
    func convertsInside(live: Bool) {
        let harness = harness(live: live)
        harness.type("[kyou")
        harness.settle()
        #expect(harness.marked.text == (live ? "「今日」" : "「きょう」"))
        #expect(harness.marked.textBeforeCaret == (live ? "「今日" : "「きょう"))
        harness.press(.space)
        #expect(harness.marked.text == "「今日」")
        #expect(harness.marked.caret == 3)
        harness.press(.enter)
        #expect(harness.committed == "「今日」")
        #expect(harness.marked.isEmpty)
    }

    @Test("R-28: 自分で閉じ括弧を打ったら二重にせず，置いてある閉じ括弧を消す", arguments: [false, true])
    func typedCloserReplacesPlacedOne(live: Bool) {
        let harness = harness(live: live)
        harness.type("[kyou]")
        #expect(harness.marked.caret == nil)
        #expect(harness.marked.text.filter { $0 == "」" }.count == 1)
        harness.press(.enter)
        #expect(harness.committed.filter { $0 == "」" }.count == 1)
        #expect(harness.committed.hasSuffix("」"))
    }

    @Test("R-28: 開き括弧の直後の Backspace は組を両方消す．文字を消して開き括弧に戻ったときも")
    func backspaceRemovesPair() {
        let harness = harness()
        harness.type("[")
        harness.press(.backspace)
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
        harness.type("[a")
        harness.press(.backspace)
        #expect(harness.marked.text == "「」")
        harness.press(.backspace)
        #expect(harness.marked.isEmpty)
        harness.press(.enter)
        #expect(!harness.lastResult.handled)
        #expect(harness.committed.isEmpty)
    }

    @Test("R-28: Esc で取り消したら閉じ括弧も消える．変換をやめる Esc では残す", arguments: [false, true])
    func escapeRemovesCloser(live: Bool) {
        let harness = harness(live: live)
        harness.type("[kyou")
        harness.press(.space)
        harness.press(.escape)
        #expect(harness.marked.text.hasSuffix("」"))
        harness.press(.escape)
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
        harness.press(.enter)
        #expect(harness.committed.isEmpty)
    }

    @Test("R-28: 入れ子の括弧は内側から順に閉じる")
    func nestedPairs() {
        let harness = harness()
        harness.type("[z[")
        #expect(harness.marked.text == "「『』」")
        #expect(harness.marked.caret == 2)
        harness.type("a")
        #expect(harness.marked.text == "「『あ』」")
        harness.type("z]")
        #expect(harness.marked.text == "「『あ』」")
        #expect(harness.marked.caret == 4)
        harness.type("]")
        #expect(harness.marked.text == "「『あ』」")
        #expect(harness.marked.caret == nil)
        harness.press(.enter)
        #expect(harness.committed == "「『あ』」")
        // 内側を閉じる前に外側の閉じ括弧を打ったときも，置いてある外側の閉じ括弧の代わりにする
        harness.type("[z[a]")
        #expect(harness.marked.text == "「『あ」』")
        #expect(harness.marked.caret == 4)
    }

    @Test("R-28: 入れ子の内側の開き括弧を Backspace で消すと，内側の組だけ消える")
    func backspaceInNestedPair() {
        let harness = harness()
        harness.type("[z[")
        harness.press(.backspace)
        #expect(harness.marked.text == "「」")
        #expect(harness.marked.caret == 1)
    }

    @Test("R-28: 句読点までの確定では閉じ括弧を残し，続きを括弧の中に打てる")
    func punctuationCommitKeepsCloser() {
        let harness = harness { $0.punctuationCommits = true }
        harness.type("[kyou.")
        #expect(harness.committed == "「きょう。")
        #expect(harness.marked.text == "」")
        #expect(harness.marked.caret == 0)
        #expect(harness.session.isComposing)
        harness.type("asu")
        #expect(harness.marked.text == "あす」")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "「きょう。明日」")
        #expect(harness.marked.isEmpty)
    }

    @Test("R-28: 閉じ括弧だけが残っているとき，Enter と → は閉じ括弧を確定し，Backspace と Esc は消す")
    func loneCloserKeys() {
        for (key, committed) in [(KeyEvent.Key.enter, "「あ。」"), (.right, "「あ。」"), (.backspace, "「あ。"), (.escape, "「あ。")] {
            let harness = harness { $0.punctuationCommits = true }
            harness.type("[a.")
            harness.press(key)
            #expect(harness.lastResult.handled)
            #expect(harness.committed == committed)
            #expect(harness.marked.isEmpty)
            #expect(!harness.session.isComposing)
        }
        // 自分で閉じ括弧を打てば，置いてある閉じ括弧の代わりにそれが入る
        let typed = harness { $0.punctuationCommits = true }
        typed.type("[a.]")
        #expect(typed.marked.text == "」")
        #expect(typed.marked.caret == nil)
        typed.press(.enter)
        #expect(typed.committed == "「あ。」")
        // アプリに渡すキー(↑)の前に，閉じ括弧を確定する
        let passed = harness { $0.punctuationCommits = true }
        passed.type("[a.")
        passed.press(.up)
        #expect(!passed.lastResult.handled)
        #expect(passed.committed == "「あ。」")
        #expect(passed.marked.isEmpty)
    }

    @Test("R-28: 変換を確定して打ち続けるときは，閉じ括弧を続きの後ろに置いたままにする", arguments: [false, true])
    func typingOnKeepsCloser(live: Bool) {
        let harness = harness(live: live)
        harness.type("[kyou")
        harness.press(.space)
        harness.type("ha")
        #expect(harness.committed == "「今日")
        #expect(harness.marked.text == "は」")
        #expect(harness.marked.caret == 1)
        harness.press(.enter)
        #expect(harness.committed == "「今日は」")
    }

    @Test("R-28: 先頭の文節だけ確定しても，文節を移動・伸縮しても，閉じ括弧は最後の確定まで残る")
    func segmentsKeepCloser() throws {
        let harness = harness()
        harness.type("[kyou")
        harness.press(.space, .option)
        harness.type("ame")
        harness.press(.space)
        #expect(harness.marked.text == "「今日雨」")
        #expect(harness.marked.caret == 4)
        harness.press(.right)
        #expect(harness.marked.text == "「今日雨」")
        harness.press(.left, .shift)
        #expect(harness.marked.text.hasSuffix("」"))
        #expect(harness.marked.caret == harness.marked.text.count - 1)
        harness.press(.right, .shift)
        #expect(harness.marked.text == "「今日雨」")
        harness.press(.left)
        // 先頭の文節だけ確定するキーは，Windows のキー設定にある
        try harness.settings.update { $0.keymap = KeymapPreset.windows.keymap }
        harness.press(.down, .control)
        #expect(harness.committed == "「今日")
        #expect(harness.marked.text == "雨」")
        harness.press(.enter)
        #expect(harness.committed == "「今日雨」")
        #expect(harness.marked.isEmpty)
    }

    @Test("R-28: 予測を Tab で確定しても閉じ括弧は残り，Enter で閉じ括弧を確定する")
    func predictionKeepsCloser() {
        let converter = FakeConverter(["「えぴ": [("「エピ", nil)], "えぴ": [("エピ", nil)], "「えぴそーど": [("「エピソード", nil)]])
        converter.predictionTexts["「えぴ"] = ["「エピソード"]
        converter.predictionTexts["えぴ"] = ["エピソード"]
        var settings = DefaultSettings.settings
        settings.predictionDisplay = .always
        settings.predictionKeepsComposing = false
        settings.autoClosingBrackets = true
        let harness = Harness(converter: converter, settings: settings)
        harness.type("[epi")
        #expect(harness.prediction != nil)
        harness.press(.tab)
        #expect(harness.committed.hasPrefix("「エピソード"))
        #expect(!harness.committed.contains("」"))
        #expect(harness.marked.text == "」")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("ソード」"))
        #expect(harness.marked.isEmpty)
    }

    @Test("R-28: 確定の取り消しで，閉じ括弧ごと確定する前に戻る")
    func undoCommitRestoresCloser() {
        let harness = harness()
        harness.context.precedingText = ""
        harness.type("[kyou")
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "「今日」")
        harness.context.precedingText = harness.committed
        harness.press(.backspace, .control)
        #expect(harness.committed.isEmpty)
        #expect(harness.marked.text == "「今日」")
        #expect(harness.marked.caret == 3)
        harness.press(.enter)
        #expect(harness.committed == "「今日」")
    }

    @Test("R-28: エディタとターミナルでは閉じ括弧を置かない(アプリが補うため)", arguments: [AppProfile.programming, .terminal])
    func notInCodeProfiles(profile: AppProfile) {
        let harness = harness()
        harness.context.profile = profile
        harness.type("a[")
        #expect(harness.marked.text == "あ[")
        #expect(harness.marked.caret == nil)
    }

    @Test("R-28: 英数のモードでは閉じ括弧を置かない")
    func notInDirectMode() {
        let harness = harness()
        _ = harness.session.setMode(.direct)
        harness.type("[")
        #expect(!harness.lastResult.handled)
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
    }

    @Test("R-28: 英数に切り替えると，置いてある閉じ括弧も確定する")
    func modeSwitchCommitsCloser() {
        let harness = harness { $0.punctuationCommits = true }
        harness.type("[a.")
        harness.press(.eisu)
        #expect(harness.committed == "「あ。」")
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
    }

    @Test("R-28: かな入力でも，開き括弧で閉じ括弧を置き，自分で打った閉じ括弧と二重にしない")
    func kanaInput() {
        let harness = harness { $0.inputStyle = .kana }
        harness.press(.character("{"), .shift, keyLabel: "[")
        #expect(harness.marked.text == "「」")
        #expect(harness.marked.caret == 1)
        harness.press(.character("t"), keyLabel: "t")
        #expect(harness.marked.text == "「か」")
        harness.press(.character("}"), .shift, keyLabel: "]")
        #expect(harness.marked.text == "「か」")
        #expect(harness.marked.caret == nil)
        harness.press(.enter)
        #expect(harness.committed == "「か」")
        // 直後の Backspace は組を両方消す
        harness.press(.character("{"), .shift, keyLabel: "[")
        harness.press(.backspace)
        #expect(harness.marked.isEmpty)
    }

    @Test("R-28: 不等号は組にしない(「<-」の矢印もそのまま)")
    func lessThanIsNotPaired() {
        let harness = harness()
        harness.type("<")
        #expect(harness.marked.text == "＜")
        harness.type("-")
        #expect(harness.marked.text == "←")
    }

    @Test("R-28: 既定(オフ)では閉じ括弧を置かない")
    func settingOff() {
        #expect(!DefaultSettings.settings.autoClosingBrackets)
        let harness = Harness(converter: Self.converter())
        harness.type("[")
        #expect(harness.marked.text == "「")
        #expect(harness.marked.caret == nil)
        harness.type("kyou]")
        harness.press(.enter)
        #expect(harness.committed.hasSuffix("」") && harness.committed.filter { $0 == "」" }.count == 1)
    }

    @Test("R-28: 自分で閉じ括弧を打つ打ち方では，設定のオン・オフで確定する文字が変わらない", arguments: ["[kyou]", "[z[a]z]", "(a)[i]", "[a]i"])
    func sameResultWhenTypingClosers(keys: String) {
        let on = harness()
        on.type(keys)
        on.press(.enter)
        let off = harness { $0.autoClosingBrackets = false }
        off.type(keys)
        off.press(.enter)
        #expect(on.committed == off.committed)
    }

    @Test("R-28: 秘密の欄に変わったら，置いてある閉じ括弧も含めて見えているとおりに入れて終える")
    func secureField() {
        let harness = harness()
        harness.type("[kyou")
        harness.context = InputContext(isSecure: true)
        harness.press(.character("p"))
        #expect(harness.committed == "「きょう」")
        #expect(harness.marked.isEmpty)
        #expect(!harness.session.isComposing)
    }

    @Test("R-28: 入力先から外れるとき，置いてある閉じ括弧も確定する", arguments: ["[kyou", "[a."])
    func focusLost(keys: String) {
        let harness = harness { $0.punctuationCommits = true }
        harness.type(keys)
        let before = harness.committed + harness.marked.text
        let actions = harness.session.deactivate()
        let committed = actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
        #expect(harness.committed + committed == before)
        #expect(!harness.session.isComposing)
        #expect(harness.session.deactivate().allSatisfy { if case .commit = $0 { false } else { true } })
    }

    @Test("R-28: 入力欄の側が，閉じ括弧まで見えていたとおりに残して組み立てを終えたら，学習する")
    func abandonedAsShown() {
        let harness = harness()
        harness.type("[kyou")
        harness.press(.space)
        #expect(harness.marked.text == "「今日」")
        _ = harness.session.abandon(shown: "「今日」")
        #expect(harness.converter.forgetLastCommit())
    }
}
