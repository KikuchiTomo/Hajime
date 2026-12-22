import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 打った内容を覚えないよう，アプリが求めている入力欄(ブラウザーのシークレットウィンドウなど)．変換はふつうにでき，学習も記録もしない
@MainActor
@Suite("打った内容を覚えない入力欄")
struct PrivateFieldScenarioTests {
    private static let privateField = InputContext(isPrivate: true)

    private static func converter() -> FakeConverter {
        FakeConverter(["きょうあめ": [("今日雨", nil)], "きょう": [("今日", nil), ("京", nil)], "あめ": [("雨", nil), ("飴", nil)]])
    }

    /// 「今日｜雨」を変換し，後ろの文節を「飴」に選び直して確定する
    private static func commitReselected(_ harness: Harness) {
        harness.type("kyou")
        harness.press(.space, .option)
        harness.type("ame")
        harness.press(.space)
        harness.press(.right)
        harness.press(.space)
        harness.press(.enter)
    }

    @Test("変換と候補の選び直しはふつうにできるが，確定した語も直した変換も覚えない")
    func convertsWithoutLearning() {
        let converter = Self.converter()
        let harness = Harness(converter: converter, calendar: FakeCalendar())
        harness.context = Self.privateField
        Self.commitReselected(harness)
        #expect(harness.committed == "今日飴")
        #expect(harness.corrections.ledger.records.isEmpty)
        // 確定した語は，学習を止めているあいだに変換器に渡るので学ばない(取り消せる学習が無い)
        #expect(converter.forgetLastCommit() == false)
        // 2 回目の入力でも止めたまま
        harness.type("kyou")
        #expect(converter.learningSuspended)
        harness.press(.enter)
        #expect(converter.forgetLastCommit() == false)
    }

    @Test("入力の途中で覚えない欄だと分かったときも，その入力から覚えない")
    func becomesPrivateWhileTyping() {
        let converter = Self.converter()
        let harness = Harness(converter: converter, calendar: FakeCalendar())
        harness.type("kyou")
        harness.context = Self.privateField
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "今日")
        #expect(converter.forgetLastCommit() == false)
    }

    @Test("何も組み立てずに覚えない欄を離れたら，次の入力欄ではふつうに学ぶ")
    func learnsAgainAfterLeaving() {
        let converter = Self.converter()
        // 選び直した語を変換エンジンにもすぐ学ばせる設定で，学習が戻ったことを見る(文脈学習では，違う場面でそろうまで学ばせない)
        var settings = DefaultSettings.settings
        settings.contextLearning = false
        let harness = Harness(converter: converter, settings: settings, calendar: FakeCalendar())
        harness.context = Self.privateField
        harness.type("kyou")
        harness.press(.enter)
        harness.press(.left)
        harness.context = InputContext()
        #expect(!converter.learningSuspended)
        Self.commitReselected(harness)
        #expect(harness.corrections.ledger.records.count == 1)
        #expect(converter.forgetLastCommit())
    }

    @Test("文脈学習でも，覚えない欄で確定した文は語句としても学ばず，直しも記録しない．離れたら学ぶ")
    func contextLearning() {
        let converter = Self.converter()
        let harness = Harness(converter: converter, calendar: FakeCalendar(), learnsContext: true)
        harness.context = Self.privateField
        harness.type("kyou")
        harness.press(.enter)
        Self.commitReselected(harness)
        #expect(converter.learnedPhrases.isEmpty)
        #expect(converter.forgetLastCommit() == false)
        #expect(harness.corrections.ledger.isEmpty)
        harness.context = InputContext()
        harness.type("kyou")
        harness.press(.enter)
        #expect(converter.learnedPhrases.count == 1)
    }

    @Test("再変換でも覚えない")
    func reconversion() {
        let converter = Self.converter()
        let harness = Harness(converter: converter)
        harness.context = Self.privateField
        #expect(!harness.session.reconvert("今日", reading: "きょう", context: Self.privateField).isEmpty)
        harness.press(.enter)
        #expect(converter.forgetLastCommit() == false)
    }

    @Test("自動修正のキャンセルを学習がオンでも，Esc で戻して確定した語句を覚えない", arguments: [true, false])
    func correctionRejection(isPrivate: Bool) {
        let converter = FakeConverter()
        converter.corrections["youdesune"] = [
            ReadingCorrection(keys: "yoidesune", reading: "ヨイデスネ", score: -1, cost: 1),
            ReadingCorrection(keys: "youdesune", reading: "ヨウデスネ", score: -40, cost: 0),
        ]
        converter.words["ようですね"] = [
            Candidate.Word(text: "様", readingCount: 2), Candidate.Word(text: "です", readingCount: 2, startsWithPredicate: true),
            Candidate.Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ]
        var settings = DefaultSettings.settings
        settings.remembersRejectedCorrections = true
        let harness = Harness(converter: converter, settings: settings, remembersRejections: true)
        harness.context = InputContext(isPrivate: isPrivate)
        harness.type("youdesune")
        harness.settle()
        #expect(harness.marked.text == "よいですね")
        harness.press(.escape)
        #expect(harness.marked.text == "ようですね")
        harness.press(.enter)
        #expect(harness.settings.current.correction.exceptions.isEmpty == isPrivate)
    }

    @Test("パレットで入れた文字も，使った文字として覚えない", arguments: [true, false])
    func palette(isPrivate: Bool) {
        let usage = FakePaletteUsageStore()
        let harness = Harness(palette: { _ in
            PaletteServices(catalog: FakePaletteCatalog(PaletteScenarioTests.table), usage: usage, now: { Date(timeIntervalSince1970: 1_800_000_000) },
                            showsSelectionInClient: false)
        })
        harness.context = InputContext(isPrivate: isPrivate)
        harness.press(.character("e"), [.control, .option])
        harness.press(.enter)
        #expect(harness.committed == "😀")
        #expect(usage.usage.scores(at: Date(timeIntervalSince1970: 1_800_000_000)).isEmpty == isPrivate)
    }
}
