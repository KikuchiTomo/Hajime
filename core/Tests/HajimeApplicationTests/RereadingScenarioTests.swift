import Foundation
@testable import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 打鍵が止まったら複数の変換器の結果を比べ，変換が分かれた所に別の候補を示す(設定の rereading)．
/// 打つ → 止まる → 示す → Tab で入れ替える → Enter・Esc・Space・Backspace・打ち足し・確定の取り消し の流れで，見えている文と確定する文がそろうことを確かめる
@MainActor
@Suite("読み直しの筋書き")
struct RereadingScenarioTests {
    private static let keys = "itousanhaidoushimasu"
    private static let reading = "いとうさんはいどうします"
    private static let shown = "伊藤さんは移動します"
    private static let replaced = "伊藤さんは異動します"

    private static func words(_ pairs: [(String, Int)]) -> [Candidate.Word] {
        pairs.map { Candidate.Word(text: $0.0, readingCount: $0.1) }
    }

    /// 見えている文は「伊藤さんは移動します」．相手のモデルは「伊藤さんは異動します」を僅差で退けられている
    /// hasWords が false なら，見えている文は語の区切りを持たない(Zenzai が書き換えた文)
    private static func converter(hasWords: Bool = true) -> FakeConverter {
        let head = [("伊藤", 3), ("さん", 2), ("は", 1)]
        let converter = FakeConverter(
            [reading: [(shown, nil)], "いとうさんはいどうしま": [("伊藤さんは移動しま", nil)], reading + "と": [(shown + "と", nil)]],
            clauses: ["いとうさんは": [("伊藤さんは", 6), ("伊東さんは", 6)], "いどうします": [("移動します", 6), ("異動します", 6)],
                      "いどうしますと": [("移動しますと", 7), ("異動しますと", 7)]])
        converter.candidateWords[shown] = words(head + [("移動", 3), ("します", 3)])
        converter.candidateWords[replaced] = words(head + [("異動", 3), ("します", 3)])
        converter.candidateWords["伊藤さんは移動しま"] = words(head + [("移動", 3), ("しま", 2)])
        converter.candidateWords[shown + "と"] = words(head + [("移動", 3), ("します", 3), ("と", 1)])
        for reading in [reading, reading + "と"] { converter.words[reading] = converter.candidateWords[converter.table[reading]?.first?.text ?? ""] }
        if !hasWords { for text in [shown, "伊藤さんは移動しま", shown + "と"] { converter.candidateWords[text] = nil } }
        converter.words["いとうさんはいどうしま"] = words(head + [("移動", 3), ("しま", 2)])
        return converter
    }

    private static func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        settings.rereading = true
        change(&settings)
        return settings
    }

    private static func harness(_ converter: FakeConverter = converter(), settings: Settings = settings(), margin: Double = -1, adopted: Bool = false) -> Harness {
        let fuser = FakeCandidateFuser(converter: converter, results: [reading: (replaced, adopted)])
        fuser.margins[reading] = margin
        let harness = Harness(converter: converter, settings: settings, fusing: fuser)
        // 合議が第 1 候補を入れ替えたら，アプリと同じく表示を出し直す
        harness.rerenderOnArrival()
        return harness
    }

    private static func paused(_ harness: Harness = harness()) -> Harness {
        harness.type(keys)
        harness.pause()
        return harness
    }

    @Test("止まったら，変換が分かれた所だけに下線を付け，その頭に別の候補を出す．文の字は変えない")
    func showsDisagreement() {
        let harness = Self.paused()
        #expect(harness.marked.segments == [.init("伊藤さんは", style: .converted), .init("移動", style: .focused), .init("します", style: .converted)])
        #expect(harness.session.showsRereadingChip)
        #expect(harness.panel?.entries.map(\.text) == ["異動"])
        #expect(harness.panel?.selectedEntry == nil)
        #expect(harness.panel?.showsNumbers == false)
        #expect(harness.panel?.anchor == 5)
        #expect(harness.panel?.position == 0)
        #expect(harness.panel?.note?.key == "Tab")
        #expect(harness.committed.isEmpty)
    }

    @Test("設定がオフなら動かず，見えている文も今までどおり 1 つの区間のまま")
    func settingOff() {
        let harness = Self.harness(settings: Self.settings { $0.rereading = false })
        harness.type(Self.keys)
        harness.settle()
        harness.warm()
        #expect(!harness.session.awaitsRereading)
        #expect(harness.reread() == 0)
        #expect(harness.marked.segments == [.init(Self.shown, style: .converted)])
        #expect(!harness.session.showsRereadingChip)
    }

    @Test("変換が分かれなければ何も出し直さず，同じ読みを 2 回読み直さない")
    func agreesSilently() {
        let converter = Self.converter()
        let harness = Harness(converter: converter, settings: Self.settings(), fusing: FakeCandidateFuser(converter: converter, results: [:]))
        harness.type(Self.keys)
        harness.settle()
        harness.warm()
        #expect(harness.session.awaitsRereading)
        #expect(harness.reread() == 0)
        #expect(harness.marked.segments == [.init(Self.shown, style: .converted)])
        #expect(!harness.session.awaitsRereading)
    }

    @Test("Tab で別の候補に替え，もう一度押すと元に戻る．Enter は見えている文を確定する．語の区切りが無い文でも同じ", arguments: [1, 2, 3], [true, false])
    func tabCycles(presses: Int, hasWords: Bool) {
        let harness = Self.paused(Self.harness(Self.converter(hasWords: hasWords)))
        for _ in 0..<presses { harness.press(.tab) }
        let expected = presses % 2 == 1 ? Self.replaced : Self.shown
        #expect(harness.marked.text == expected)
        #expect(harness.panel?.entries.map(\.text) == (presses % 2 == 1 ? ["異動", "移動"] : ["異動"]))
        #expect(harness.panel?.selectedEntry == (presses % 2 == 1 ? 0 : nil))
        harness.press(.enter)
        #expect(harness.committed == expected)
    }

    @Test("入れ替えた文の確定では，選んだ表記を学習に渡す．替える前の表記は渡さない．候補を一覧で出す設定でも同じ", arguments: [CandidatePresentation.automatic, .list])
    func learnsReplacement(presentation: CandidatePresentation) {
        let harness = Self.paused(Self.harness(settings: Self.settings { $0.candidatePresentation = presentation }))
        harness.press(.tab)
        harness.press(.enter)
        let learned = harness.converter.committed.map(\.text)
        #expect(learned.contains("異動します"))
        #expect(!learned.contains { $0.contains("移動") })
    }

    @Test("R-33: 入れ替えたまま確定した文節の違う語を，直した変換として記録する．入れ替えなければ記録しない", arguments: [true, false])
    func recordsReplacement(replaces: Bool) {
        let converter = Self.converter()
        let fuser = FakeCandidateFuser(converter: converter, results: [Self.reading: (Self.replaced, false)])
        fuser.margins[Self.reading] = -1
        let harness = Harness(converter: converter, settings: Self.settings(), calendar: FakeCalendar(), fusing: fuser)
        harness.type(Self.keys)
        harness.pause()
        if replaces { harness.press(.tab) }
        harness.press(.enter)
        let expected = CorrectionRecord(source: .card, reading: "いどう", rejected: "移動", chosen: "異動", ending: "し", previous: .weak("伊藤さんは"))
        #expect(harness.corrections.ledger.records.map { [$0.source.rawValue, $0.reading, $0.rejected, $0.chosen] }
            == (replaces ? [[expected.source.rawValue, expected.reading, expected.rejected, expected.chosen]] : []))
        #expect(harness.corrections.ledger.records.allSatisfy { $0.previous == expected.previous })
    }

    @Test("Esc は読みを消さずに別の候補を片付け，入れ替えも戻す．この入力ではもう出さない．次の Esc で読みを消す", arguments: [false, true])
    func escape(replaces: Bool) {
        let harness = Self.paused()
        if replaces { harness.press(.tab) }
        harness.press(.escape)
        #expect(harness.marked.segments == [.init(Self.shown, style: .converted)])
        #expect(!harness.session.showsRereadingChip)
        harness.pause()
        #expect(harness.marked.segments == [.init(Self.shown, style: .converted)])
        harness.press(.escape)
        #expect(harness.marked.text.isEmpty)
        #expect(harness.committed.isEmpty)
    }

    @Test("入れ替えたあとに打ち足しても，選んだ表記を残す．止まっても Enter でも同じ", arguments: [true, false])
    func keepsReplacementWhileTyping(hasWords: Bool) {
        let harness = Self.paused(Self.harness(Self.converter(hasWords: hasWords)))
        harness.press(.tab)
        harness.type("to")
        #expect(harness.marked.text == Self.replaced + "と")
        #expect(!harness.session.showsRereadingChip)
        harness.pause()
        #expect(harness.marked.text == Self.replaced + "と")
        harness.press(.enter)
        #expect(harness.committed == Self.replaced + "と")
    }

    @Test("Backspace で入れ替えた所にかかる字を消したら，入れ替えを捨てる．見えている文と確定する文はそろう", arguments: [true, false])
    func backspaceDropsReplacement(hasWords: Bool) {
        let harness = Self.paused(Self.harness(Self.converter(hasWords: hasWords)))
        harness.press(.tab)
        harness.press(.backspace)
        #expect(harness.marked.text == "伊藤さんは移動しま")
        harness.pause()
        harness.press(.enter)
        #expect(harness.committed == "伊藤さんは移動しま")
    }

    @Test("Space は，示していた文節に注目した分岐図を出す．別の表記は 2 番目．入れ替えていれば選んだ形で引き継ぐ", arguments: [false, true], [true, false])
    func spaceOpensLattice(replaces: Bool, hasWords: Bool) {
        let harness = Self.paused(Self.harness(Self.converter(hasWords: hasWords)))
        if replaces { harness.press(.tab) }
        harness.press(.space)
        let column = harness.lattice?.columns.first { $0.isFocused }
        #expect(column?.text == (replaces ? "異動します" : "移動します"))
        #expect(harness.lattice?.columns.map(\.text).joined() == (replaces ? Self.replaced : Self.shown))
        #expect(column?.alternatives.prefix(2) == ["移動します", "異動します"])
        harness.press(.enter)
        #expect(harness.committed == (replaces ? Self.replaced : Self.shown))
    }

    @Test("一覧で出す設定でも，入れ替えた文が 1 番目になる")
    func listKeepsReplacement() {
        let harness = Self.paused(Self.harness(settings: Self.settings { $0.candidatePresentation = .list }))
        harness.press(.tab)
        harness.press(.space)
        #expect(harness.panel?.entries.first?.text == Self.replaced)
        harness.press(.enter)
        #expect(harness.committed == Self.replaced)
    }

    @Test("確定を取り消すと，入れ替えた表記のまま戻る")
    func undoCommitKeepsReplacement() {
        let harness = Self.paused()
        harness.press(.tab)
        harness.press(.enter)
        harness.context = InputContext(precedingText: Self.replaced, canReplacePrecedingText: true)
        harness.press(.backspace, .control)
        #expect(harness.marked.text == Self.replaced)
    }

    @Test("打ち足して文節の切り方が大きくなっても，入れ替えた表記を今の文節に移し，Space でも Enter でも残す", arguments: [false, true])
    func movesReplacementToWiderClause(converts: Bool) {
        let converter = Self.converter(hasWords: false)
        let reading = Self.reading + "それ", shown = Self.shown + "それ"
        converter.table[reading] = [(shown, nil)]
        // 打ち足した文は「伊藤さんは移動します｜それ」の 2 つに切れる
        converter.words[reading] = Self.words([("伊藤さんは移動します", 12), ("それ", 2)])
        let harness = Self.paused(Self.harness(converter))
        harness.press(.tab)
        harness.type("sore")
        harness.pause()
        #expect(harness.marked.text == Self.replaced + "それ")
        if converts { harness.press(.space) }
        #expect(harness.marked.text == Self.replaced + "それ")
        harness.press(.enter)
        #expect(harness.committed == Self.replaced + "それ")
    }

    @Test("同じ表記が 2 か所あるときは，入れ替えた所だけを替える")
    func replacesOnlyChosenOccurrence() {
        let clauses = [ClauseDisagreement.Clause(start: 0, count: 2, text: "角が"), .init(start: 2, count: 2, text: "丸い"), .init(start: 4, count: 2, text: "角が")]
        var state = RereadingState()
        state.finish("あああああい", clauses: clauses, marks: [
            .init(clauseIndex: 2, clause: clauses[2], alternatives: [.init(text: "核が", readers: [.otherModel])], differingRange: 0..<1),
        ])
        state.cycle()
        let sentence = Candidate(text: "角が丸い角が", readingCount: 6, origin: .engine(id: 0))
        #expect(state.applied(to: sentence, reading: "あああああい").text == "角が丸い核が")
        #expect(state.applied(to: sentence, reading: "あああああいう").text == "角が丸い核が")
        #expect(state.applied(to: sentence, reading: "ああああああ").text == "角が丸い角が")
    }

    @Test("読み直しの途中で次のキーが来たら，何も示さない")
    func keyCancels() {
        let harness = Self.harness()
        harness.converter.segmentationPreparationDelay = 2
        harness.type(Self.keys)
        harness.settle()
        harness.warm()
        guard case .waiting = harness.session.advanceRereading(context: harness.context) else { return #expect(Bool(false)) }
        harness.type("to")
        #expect(!harness.session.awaitsRereading)
        #expect(!harness.session.showsRereadingChip)
        #expect(harness.marked.segments.allSatisfy { $0.style != .correction && $0.style != .focused })
    }

    @Test("設定でそろった所を薄くすると，別の候補を出しているあいだだけ，そろった所に印を付ける．下線だけのときと設定がオフのときは付けない")
    func dimsAgreedText() {
        var settings = Self.settings()
        settings.dimsAgreedText = true
        let dimmed = Self.paused(Self.harness(settings: settings))
        #expect(dimmed.session.showsRereadingChip)
        #expect(dimmed.marked.segments.map(\.mark) == [.agreed, nil, .agreed])
        // 字は変わらない
        #expect(dimmed.marked.text == "伊藤さんは移動します")
        // Esc で片付けたら，印は残らない
        dimmed.press(.escape)
        #expect(dimmed.marked.segments.allSatisfy { $0.mark != .agreed })
        let plain = Self.paused()
        #expect(plain.marked.segments.map(\.mark) == [nil, nil, nil])
    }

    @Test("一度示した所は，打ち足して戻っても下線だけにし，別の候補のウィンドウは出さない")
    func showsChipOnce() {
        let harness = Self.paused()
        harness.type("to")
        harness.press(.backspace)
        harness.pause()
        #expect(harness.marked.segments.map(\.style) == [.converted, .correction, .converted])
        #expect(!harness.session.showsRereadingChip)
        // 注目していない割れには「割れた所」の印を付け，対応する OS が打ち間違いを直した所と別の下線にできるようにする
        #expect(harness.marked.segments.map(\.mark) == [nil, .disputed, nil])
    }

    @Test("相手のモデルの点数が離れているときは示さない")
    func gatedByMargin() {
        let harness = Self.paused(Self.harness(margin: -DefaultSettings.rereadingFusionMargin - 1))
        #expect(harness.marked.segments == [.init(Self.shown, style: .converted)])
    }

    @Test("合議が第 1 候補を入れ替えたときは，入れ替える前の表記を自動では添えない(正しい文に余計に出ることが多い)")
    func hidesReplacedMain() {
        let harness = Self.paused(Self.harness(margin: 3, adopted: true))
        #expect(harness.marked.segments == [.init(Self.replaced, style: .converted)])
        #expect(!harness.session.showsRereadingChip)
    }

    @Test("別の表記に替えた文が，言語モデルの表の点でずっと低ければ示さない．表が無いときも示さない", arguments: [(0.0, true), (-1.5, true), (-3.0, false), (nil, false)])
    func gatedBySentence(score: Double?, expected: Bool) {
        let converter = Self.converter()
        converter.sentenceScoreTable = score.map { [Self.replaced: $0] }
        #expect(Self.paused(Self.harness(converter)).session.showsRereadingChip == expected)
    }

    @Test("ほかの 2 つの変換方式がそろって，見えているかなを漢字にした所も示す")
    func showsNotation() {
        let reading = "なんのもんだい"
        let converter = FakeConverter([reading: [("なんの問題", nil)]])
        converter.candidateWords["なんの問題"] = Self.words([("なんの", 3), ("問題", 4)])
        converter.candidateWords["何の問題"] = Self.words([("何の", 3), ("問題", 4)])
        converter.words[reading] = converter.candidateWords["何の問題"]
        // 点数はどちらも示す条件に届かない
        converter.sentenceScoreTable = ["何の問題": -20]
        let fuser = FakeCandidateFuser(converter: converter, results: [reading: ("何の問題", false)])
        fuser.margins[reading] = -9
        let harness = Harness(converter: converter, settings: Self.settings(), fusing: fuser)
        harness.type("nannnomonndai")
        harness.pause()
        #expect(harness.panel?.entries.map(\.text) == ["何の"])
        harness.press(.tab)
        harness.press(.enter)
        #expect(harness.committed == "何の問題")
    }

    @Test("マウスで押しても入れ替わる")
    func clickReplaces() {
        let harness = Self.paused()
        harness.click(.entry(0))
        #expect(harness.marked.text == Self.replaced)
        harness.click(.entry(1))
        #expect(harness.marked.text == Self.shown)
    }

    @Test("時間がたったらウィンドウを閉じ，下線は残す．閉じたあとの Tab は文を変えない")
    func closesChip() {
        let harness = Self.paused()
        let actions = harness.session.closeRereadingChip(context: harness.context)
        #expect(actions.contains(.hideCandidates))
        #expect(!harness.session.showsRereadingChip)
        harness.press(.tab)
        harness.press(.enter)
        #expect(harness.committed == Self.shown)
    }

    @Test("時間内に終わらなければ，この読みでは示さない")
    func skips() {
        let harness = Self.harness()
        harness.type(Self.keys)
        harness.settle()
        harness.warm()
        harness.session.skipRereading()
        #expect(!harness.session.awaitsRereading)
        #expect(harness.reread() == 0)
    }

    @Test("ライブ変換をオフにしているとき，読みのまま見せているときは読み直さない")
    func needsLiveConversion() {
        let harness = Self.harness(settings: Self.settings { $0.liveConversion = false })
        harness.type(Self.keys)
        harness.settle()
        harness.warm()
        #expect(!harness.session.awaitsRereading)
    }

    @Test("見直しより前には読み直さない．待ち時間は見直しまでの待ち時間より短くならない")
    func delayFollowsReview() {
        var settings = Self.settings()
        settings.correctionDelay = 2
        settings.rereadingDelay = 0.5
        settings.clampToValidRanges()
        #expect(settings.rereadingDelay == 2)
        settings.correctionDelay = DefaultSettings.liveCorrectionDelay
        settings.rereadingDelay = .nan
        settings.clampToValidRanges()
        #expect(settings.rereadingDelay == DefaultSettings.rereadingDelay)
    }

    @Test("違う所の切り出しは漢字の途中で切らず，1 字だけにしない", arguments: [
        (["移動します", "異動します"], ["移動", "異動"]),
        (["機械を", "機会を"], ["機械", "機会"]),
        (["聞いて", "効いて"], ["聞いて", "効いて"]),
        (["おいしく", "美味しく"], ["おいしく", "美味しく"]),
        (["子どもが", "子供が"], ["子ども", "子供"]),
        (["お礼に", "お令に", "お例に"], ["礼に", "令に", "例に"]),
    ])
    func differingText(texts: [String], expected: [String]) {
        let tag = RereadingState.Tag(clause: .init(start: 0, count: 3, text: texts[0]), texts: texts)
        #expect(texts.indices.map(tag.differingText) == expected)
    }

    // MARK: - 2 か所以上と，移るキー

    @Test("→ と ← で分かれた所を移り，端で止まる．移っても文の字は変えない")
    func arrowsMove() {
        // 2 つの文節とも分かれるので，半分を超えたら示さない決まりに掛からないよう，文節の多い文にする
        let converter = Self.converter()
        let tail = [("今日", 3), ("決まる", 3), ("予定", 3), ("です", 2)]
        let reading = Self.reading + "きょうきまるよていです"
        let head: [(String, Int)] = [("伊藤", 3), ("さん", 2), ("は", 1), ("移動", 3), ("します", 3)]
        let otherHead: [(String, Int)] = [("伊東", 3), ("さん", 2), ("は", 1), ("異動", 3), ("します", 3)]
        let shown = Self.words(head + tail), other = Self.words(otherHead + tail)
        let shownText = shown.map(\.text).joined(), otherText = other.map(\.text).joined()
        converter.table[reading] = [(shownText, nil)]
        converter.candidateWords[shownText] = shown
        converter.candidateWords[otherText] = other
        converter.words[reading] = shown
        let fuser = FakeCandidateFuser(converter: converter, results: [reading: (otherText, false)])
        fuser.margins[reading] = -1
        let harness = Harness(converter: converter, settings: Self.settings(), fusing: fuser)
        harness.type(Self.keys + "kyoukimaruyoteidesu")
        harness.pause()
        func focused() -> String? { harness.marked.segments.first { $0.style == .focused }?.text }
        #expect(focused() == "伊藤")
        // 何か所目かと，次の所へ移るキーを足元に出す．最後の所では次の案内を出さない
        #expect(harness.panel?.position == 1 && harness.panel?.total == 2)
        #expect(harness.panel?.note?.title == "→ 次へ")
        harness.press(.left)
        #expect(focused() == "伊藤")
        harness.press(.right)
        #expect(focused() == "移動")
        #expect(harness.panel?.entries.map(\.text) == ["異動"])
        #expect(harness.panel?.position == 2)
        #expect(harness.panel?.note?.title == "")
        harness.press(.right)
        #expect(focused() == "移動")
        #expect(harness.marked.text == shownText)
        harness.press(.tab)
        harness.press(.left)
        harness.press(.enter)
        #expect(harness.committed == shownText.replacingOccurrences(of: "移動", with: "異動"))
    }

    @Test("Shift+Tab で入れ替えを戻す．入れ替えていなければ何もしない")
    func shiftTabReverts() {
        let harness = Self.paused()
        harness.press(.tab, .shift)
        #expect(harness.marked.text == Self.shown)
        #expect(harness.session.showsRereadingChip)
        harness.press(.tab)
        harness.press(.tab, .shift)
        #expect(harness.marked.text == Self.shown)
        harness.press(.enter)
        #expect(harness.committed == Self.shown)
    }

    @Test("下線だけのときも，→ で別の候補を出せる")
    func arrowReopensChip() {
        let harness = Self.paused()
        _ = harness.session.closeRereadingChip(context: harness.context)
        harness.press(.right)
        #expect(harness.session.showsRereadingChip)
        #expect(harness.panel?.entries.map(\.text) == ["異動"])
        harness.press(.tab)
        harness.press(.enter)
        #expect(harness.committed == Self.replaced)
    }

    @Test("予測を出しているあいだは下線だけにし，Tab は予測を選ぶ．→ を押すと，予測を消して別の候補を出す", arguments: [false, true])
    func predictionKeepsTab(moves: Bool) {
        let converter = Self.converter()
        for reading in [Self.reading, "いどうします"] { converter.predictionTexts[reading] = ["移動しますので"] }
        let harness = Self.paused(Self.harness(converter, settings: Self.settings {
            $0.predictionDisplay = .always
            $0.predictionKeepsComposing = false
        }))
        #expect(harness.prediction != nil)
        #expect(!harness.session.showsRereadingChip)
        #expect(harness.marked.segments.map(\.style) == [.converted, .correction, .converted])
        if moves {
            harness.press(.right)
            #expect(harness.session.showsRereadingChip)
            #expect(harness.prediction == nil)
            harness.press(.tab)
            #expect(harness.marked.text == Self.replaced)
            harness.press(.enter)
            #expect(harness.committed == Self.replaced)
        } else {
            harness.press(.tab)
            #expect(harness.committed.hasSuffix("移動しますので"))
        }
    }

    @Test("分かれた所が無いときの → ← Shift+Tab は，今までどおり何も変えない")
    func keysDoNothingWithoutTags() {
        let harness = Self.harness(settings: Self.settings { $0.rereading = false })
        harness.type(Self.keys)
        harness.settle()
        let before = harness.marked
        for key in [KeyEvent.Key.left, .right] { harness.press(key) }
        harness.press(.tab, .shift)
        #expect(harness.marked == before)
        #expect(harness.lastResult.handled)
        harness.press(.enter)
        #expect(harness.committed == Self.shown)
    }
}
