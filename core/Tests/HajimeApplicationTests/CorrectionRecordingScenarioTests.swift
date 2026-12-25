import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 変換で選び直して確定した文節を，直した変換の記録に書く(文脈学習．R-33)
@Suite("直した変換の記録")
@MainActor
struct CorrectionRecordingScenarioTests {
    /// 「きょう｜あめ」の 2 つの文節に分けて変換する変換器
    private static func converter() -> FakeConverter {
        FakeConverter(["きょうあめ": [("今日雨", nil)], "きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil), ("飴", nil)]])
    }

    private static func harness(_ settings: Settings = DefaultSettings.settings, converter: FakeConverter = converter()) -> Harness {
        Harness(converter: converter, settings: settings, calendar: FakeCalendar())
    }

    /// 「今日｜雨」を変換する．convertKey は後ろの文節を打ったあとの変換のキー
    private static func convert(_ harness: Harness, with convertKey: KeyEvent.Key = .space) {
        harness.type("kyou")
        harness.press(.space, .option)
        harness.type("ame")
        harness.press(convertKey)
    }

    /// 「今日｜雨」を変換し，後ろの文節を「飴」に選び直して確定する
    private static func commitReselected(_ harness: Harness, with convertKey: KeyEvent.Key = .space) {
        convert(harness, with: convertKey)
        harness.press(.right)
        harness.press(.space)
        harness.press(.enter)
    }

    private static func standardWithForgetLastCommit() -> Settings {
        var settings = DefaultSettings.settings
        settings.keymap.entries.append(KeymapEntry(.idle, KeyStroke(.function(9)), .forgetLastCommit))
        return settings
    }

    @Test("選び直して確定した文節を，読み・退けた表記・選んだ表記・前の語と一緒に 1 行で記録する")
    func recordsReselectedSegment() {
        let harness = Self.harness()
        Self.commitReselected(harness)
        #expect(harness.committed == "今日飴")
        let records = harness.corrections.ledger.records
        #expect(records.count == 1)
        #expect(records.first?.reading == "あめ")
        #expect(records.first?.rejected == "雨")
        #expect(records.first?.chosen == "飴")
        #expect(records.first?.previous == .word("今日"))
        #expect(records.first?.source == .reselected)
        #expect(records.first?.chosenCount == 1)
        #expect(records.first?.lastDay == FakeCalendar().now().dayNumber)
        #expect(records.first?.next == .edge)
    }

    @Test("選び直さずに確定した文節は記録しない．選んでから元の候補に戻して確定しても記録しない")
    func ignoresUnchangedSegments() {
        let harness = Self.harness()
        Self.convert(harness)
        harness.press(.enter)
        #expect(harness.committed == "今日雨")
        #expect(harness.corrections.ledger.isEmpty)

        Self.convert(harness)
        harness.press(.right)
        harness.press(.space)
        harness.press(.up)
        harness.press(.enter)
        #expect(harness.committed == "今日雨今日雨")
        #expect(harness.corrections.ledger.isEmpty)
    }

    @Test("同じ直しをもう一度すると，同じ行の回数が増える．先頭の文節の直しは文頭として記録する")
    func countsRepeatedCorrections() {
        let harness = Self.harness()
        Self.commitReselected(harness)
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [2])

        Self.convert(harness)
        while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
        harness.press(.space)
        harness.press(.enter)
        let first = harness.corrections.ledger.records.last
        #expect(first?.reading == "きょう")
        #expect(first?.chosen == "京")
        #expect(first?.previous == .edge)
    }

    @Test("確定を取り消すと記録も戻り，選び直して確定し直した直しは「取り消したあとの選び直し」として記録する")
    func undoCommitRevertsRecord() {
        let harness = Self.harness()
        harness.context.precedingText = ""
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.count == 1)
        harness.context.precedingText = harness.committed
        harness.press(.backspace, .control)
        #expect(harness.committed.isEmpty)
        #expect(harness.corrections.ledger.isEmpty)
        // 取り消したあと，先頭の文節も選び直して確定する
        harness.press(.left)
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "京飴")
        let records = harness.corrections.ledger.records
        #expect(records.map(\.chosen).sorted() == ["京", "飴"])
        #expect(records.allSatisfy { $0.source == .afterUndo })
        #expect(records.first { $0.chosen == "飴" }?.previous == .word("京"))
        // 次の入力の直しは，ふつうの選び直しに戻る
        harness.context.precedingText = nil
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.first { $0.previous == .word("今日") }?.source == .reselected)
    }

    @Test("最後の学習を取り消すと，最後の確定で記録した直しだけが戻る")
    func forgetLastCommitRevertsRecord() {
        let harness = Self.harness(Self.standardWithForgetLastCommit())
        Self.commitReselected(harness)
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [2])
        harness.press(.function(9))
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [1])
        #expect(harness.note == "直前の学習を取り消しました")
        // 続けて押しても，その前の確定の分は戻さない
        harness.press(.function(9))
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [1])
    }

    @Test("直さずに確定したあとの「最後の学習を取り消し」は，前の確定で記録した直しを戻さない")
    func forgetLastCommitKeepsOlderRecords() {
        let harness = Self.harness(Self.standardWithForgetLastCommit())
        Self.commitReselected(harness)
        Self.convert(harness)
        harness.press(.enter)
        harness.press(.function(9))
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [1])
    }

    @Test("学習を使わずに変換した入力の直しは記録しない．次の入力からは記録する")
    func ignoresConversionWithoutLearning() {
        var settings = DefaultSettings.settings
        settings.keymap = KeymapPreset.windows.keymap
        let harness = Self.harness(settings)
        Self.commitReselected(harness, with: .function(2))
        #expect(harness.committed == "今日飴")
        #expect(harness.corrections.ledger.isEmpty)
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.count == 1)
    }

    @Test("学習が読むだけ・無効の設定では記録しない", arguments: [LearningMode.readOnly, .disabled])
    func ignoresWhenLearningIsOff(mode: LearningMode) throws {
        var settings = DefaultSettings.settings
        settings.learning = mode
        let harness = Self.harness(settings)
        Self.commitReselected(harness)
        try harness.settings.update { $0.learning = .enabled }
        #expect(harness.corrections.ledger.isEmpty)
    }

    @Test("候補を学習から削除すると，その読みでその表記を選んだ行も消える")
    func forgetCandidateRemovesRecord() {
        let harness = Self.harness()
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.count == 1)
        Self.convert(harness)
        harness.press(.right)
        harness.press(.space)
        #expect(harness.lattice?.columns.last?.text == "飴")
        harness.press(.backspace, .control)
        #expect(harness.corrections.ledger.isEmpty)
        #expect(harness.lattice?.note?.text == "学習から削除しました")
    }

    @Test("候補の一覧で候補を学習から削除しても，その読みでその表記を選んだ行が消える")
    func forgetCandidateInListRemovesRecord() {
        var settings = DefaultSettings.settings
        settings.candidatePresentation = .list
        let harness = Self.harness(settings)
        harness.corrections.update { ledger in
            ledger.record(CorrectionRecord(source: .reselected, reading: "あめ", rejected: "雨", chosen: "飴", previous: .edge), day: 1)
        }
        harness.type("ame")
        harness.press(.space)
        harness.press(.down)
        #expect(harness.marked.text == "飴")
        harness.press(.backspace, .control)
        #expect(harness.corrections.ledger.isEmpty)
        #expect(harness.panel?.note?.text == "学習から削除しました")
    }

    @Test("記録が上限まで埋まっていても，確定のときに記録する時間は短い(打鍵ごとには何もしない)")
    func recordingIsFastWithFullLedger() {
        let harness = Self.harness()
        harness.corrections.update { ledger in
            for index in 0..<DefaultSettings.maximumCorrectionRecords {
                ledger.record(CorrectionRecord(source: .reselected, reading: "よみ\(index)", rejected: "前", chosen: "後", previous: .edge), day: 1)
            }
        }
        // 1 回だけの時間は，機械が混んでいるときに順番を待った分も入る．記録そのものにかかる時間は，何回かのうちいちばん短い回で見る
        let clock = ContinuousClock()
        let elapsed = (0..<5).map { _ in
            Self.convert(harness)
            harness.press(.right)
            harness.press(.space)
            return clock.measure { harness.press(.enter) }
        }
        #expect(harness.corrections.ledger.records.count == DefaultSettings.maximumCorrectionRecords)
        #expect(harness.corrections.ledger.records.contains { $0.chosen == "飴" })
        // デバッグビルドでも 1 フレーム(16 ms)よりずっと短い
        #expect(elapsed.min()! < .milliseconds(50), "\(elapsed)")
    }

    @Test("暦を渡さない入力(日を数えられない)では記録しない")
    func ignoresWithoutCalendar() {
        let harness = Harness(converter: Self.converter())
        Self.commitReselected(harness)
        #expect(harness.committed == "今日飴")
        #expect(harness.corrections.ledger.isEmpty)
    }
}
