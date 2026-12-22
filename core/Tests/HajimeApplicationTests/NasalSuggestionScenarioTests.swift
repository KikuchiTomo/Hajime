import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 「nn」のあとの母音を な行のつもりで打った入力(konnichiha)に，補正の提案を出す(R-02)．
/// 1 番目は必ず打ったとおりの読みから作り，読み替えた読みは「もしかして」と Space の候補の 2 番目(「修正」の印)に出す
@Suite("「nn」を な行に読み替える提案")
@MainActor
struct NasalSuggestionScenarioTests {
    /// 訂正の候補を返さない変換器(言語モデルが無い構成)．読みのもっともらしさだけを持つ
    private func converter() -> FakeConverter {
        let converter = FakeConverter([
            "こんいちは": [("今イチは", nil)], "こんにちは": [("こんにちは", nil)],
            "こんにちはげんき": [("こんにちは元気", nil)], "こんいちはげんき": [("今イチは元気", nil)],
            "みんあ": [("見んあ", nil)], "みんな": [("みんな", nil)],
            "かんえい": [("寛永", nil)], "かんねい": [("甘寧", nil)],
            "きんえん": [("禁煙", nil)], "きんねん": [("近年", nil)],
        ])
        converter.scores = [
            "こんいちは": -22, "こんにちは": -11, "こんいちはげんき": -40, "こんにちはげんき": -20, "みんあ": -27, "みんな": -9,
            "かんえい": -12, "かんねい": -15,
            // 差が「もしかして」の境目より小さく，候補の境目より大きい
            "きんえん": -13, "きんねん": -13 + DefaultSettings.nasalRereadingCandidateGain + 0.1,
        ]
        return converter
    }

    @Test("打って止まると「もしかして」と示す．表示は打ったとおりのまま．Tab で採用し，続けて打って Enter で確定する")
    func suggestsAtPause() {
        let harness = Harness(converter: converter())
        harness.type("konnichiha")
        #expect(harness.marked.text == "今イチは")
        harness.settle()
        #expect(harness.marked.text == "今イチは")
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "こんにちは")
        harness.type("genki")
        #expect(harness.marked.text == "こんにちは元気")
        harness.press(.enter)
        #expect(harness.committed == "こんにちは元気")
    }

    @Test("Tab で採用した読みは，続けて打って止まっても Space で変換しても，打ったとおりに戻らない．Esc では戻せる")
    func acceptedSurvivesReview() {
        let paused = Harness(converter: converter())
        paused.type("konnichiha")
        paused.settle()
        paused.press(.tab)
        paused.type("genki")
        paused.settle()
        #expect(paused.marked.text == "こんにちは元気")
        paused.press(.space)
        #expect(paused.marked.text == "こんにちは元気")
        paused.press(.enter)
        #expect(paused.committed == "こんにちは元気")
        let converted = Harness(converter: converter())
        converted.type("konnichiha")
        converted.settle()
        converted.press(.tab)
        converted.settle()
        #expect(converted.marked.text == "こんにちは")
        converted.press(.space)
        #expect(converted.marked.text == "こんにちは")
        converted.press(.enter)
        #expect(converted.committed == "こんにちは")
        let reverted = Harness(converter: converter())
        reverted.type("konnichiha")
        reverted.settle()
        reverted.press(.tab)
        reverted.type("genki")
        reverted.settle()
        reverted.press(.escape)
        #expect(reverted.marked.text == "今イチは元気")
    }

    @Test("採用したあと Esc で打ったとおりに戻せる．採用せずに Esc を押すと取り下げ，同じ入力では示し直さない")
    func escape() {
        let accepted = Harness(converter: converter())
        accepted.type("konnichiha")
        accepted.settle()
        accepted.press(.tab)
        accepted.press(.escape)
        #expect(accepted.marked.text == "今イチは")
        let dismissed = Harness(converter: converter())
        dismissed.type("konnichiha")
        dismissed.settle()
        dismissed.press(.escape)
        #expect(dismissed.marked.text == "今イチは")
        dismissed.settle()
        #expect(dismissed.note?.contains("もしかして") != true)
        // 取り下げたあとも，Space の候補には出る
        dismissed.press(.space)
        #expect(dismissed.lattice?.columns.first(where: \.isFocused)?.alternatives.prefix(2) == ["今イチは", "こんにちは"])
    }

    @Test("止まらずに Space を押しても，1 番目は打ったとおりで，2 番目に「修正」の印付きで出る．選んで確定しても学習しない")
    func candidateAtSpace() {
        let fake = converter()
        let harness = Harness(converter: fake, calendar: FakeCalendar())
        harness.type("konnichiha")
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(harness.marked.text == "今イチは")
        #expect(column?.alternatives.prefix(2) == ["今イチは", "こんにちは"])
        #expect(column?.alternativeNotes.prefix(2) == [nil, "修正"])
        harness.press(.character("2"))
        harness.press(.enter)
        #expect(harness.committed == "こんにちは")
        // 読み替えた候補は，エンジンにも直した変換の記録にも覚えさせない(次も 1 番目は打ったとおり)
        #expect(fake.committed.isEmpty)
        #expect(harness.corrections.ledger.records.isEmpty)
        harness.type("konnichiha")
        #expect(harness.marked.text == "今イチは")
        harness.press(.space)
        #expect(harness.marked.text == "今イチは")
    }

    @Test("文全体の一覧でも，2 番目に「修正」の印付きで出る")
    func candidateInList() {
        let harness = Harness(converter: converter(), settings: .listPresentation)
        harness.type("konnichiha")
        harness.press(.space)
        #expect(harness.panel?.entries.prefix(2).map(\.text) == ["今イチは", "こんにちは"])
        #expect(harness.panel?.entries.prefix(2).map(\.annotation) == [nil, "修正"])
        harness.press(.down)
        harness.press(.enter)
        #expect(harness.committed == "こんにちは")
    }

    @Test("「もしかして」を出さない設定では示さないが，Space の候補には出る")
    func withoutSuggestions() {
        var settings = DefaultSettings.settings
        settings.showsSuggestions = false
        let harness = Harness(converter: converter(), settings: settings)
        harness.type("konnichiha")
        harness.settle()
        #expect(harness.note == nil)
        #expect(harness.marked.text == "今イチは")
        harness.press(.space)
        #expect(harness.lattice?.columns.first(where: \.isFocused)?.alternatives.prefix(2) == ["今イチは", "こんにちは"])
    }

    @Test("打ち間違いの補正を切った設定では，示さず候補にも出さない")
    func withoutCorrection() {
        var settings = DefaultSettings.settings
        settings.typoCorrection = .off
        let harness = Harness(converter: converter(), settings: settings)
        harness.type("konnichiha")
        harness.settle()
        #expect(harness.note == nil)
        harness.press(.space)
        #expect(harness.lattice?.columns.first(where: \.isFocused)?.alternatives.contains("こんにちは") == false)
    }

    @Test("打ったとおりの読みのほうがもっともらしければ，示さず候補にも出さない")
    func keepsTypedReading() {
        let harness = Harness(converter: converter())
        harness.type("kannei")
        harness.settle()
        #expect(harness.marked.text == "寛永")
        #expect(harness.note == nil)
        harness.press(.space)
        #expect(harness.lattice?.columns.first(where: \.isFocused)?.alternatives.contains("甘寧") == false)
    }

    @Test("差が小さいときは「もしかして」とは示さず，Space の候補にだけ出す")
    func smallGainOnlyInCandidates() {
        let harness = Harness(converter: converter())
        harness.type("kinnenn")
        harness.settle()
        #expect(harness.marked.text == "禁煙")
        #expect(harness.note == nil)
        harness.press(.space)
        let column = harness.lattice?.columns.first(where: \.isFocused)
        #expect(column?.alternatives.prefix(2) == ["禁煙", "近年"])
        #expect(column?.alternativeNotes.prefix(2) == [nil, "修正"])
    }

    @Test("英単語として読まれた語(donna)も，な行に読み替えた読みを示す．採用したあと Esc で英単語に戻せる")
    func englishWord() {
        let fake = FakeConverter(["どんな": [("どんな", nil)]])
        fake.scores = ["どんな": -9]
        // 打ったもの全体がかなに読めるので，利用者が英語にした語でなければ日本語のまま
        var settings = DefaultSettings.settings
        settings.wordLanguage.englishWords = ["donna"]
        let harness = Harness(converter: fake, lexicon: FakeLexicon(words: ["donna"]), settings: settings)
        harness.type("donna")
        harness.settle()
        #expect(harness.marked.text == "donna")
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "どんな")
        harness.press(.escape)
        #expect(harness.marked.text == "donna")
    }

    @Test("言語モデルの訂正より読み替えた読みのほうがもっともらしければ，訂正で直さずに読み替えを示す．訂正のほうがもっともらしければ訂正で直す")
    func prefersRereadingOverLessPlausibleCorrection() {
        let fake = converter()
        fake.table["こんちは"] = [("紺地は", nil)]
        fake.scores["こんちは"] = -18
        // 言語モデルは「i」を余分な 1 打とみなして直そうとする
        fake.corrections["konnichiha"] = [
            ReadingCorrection(keys: "konchiha", reading: "コンチハ", score: 40, cost: 1),
            ReadingCorrection(keys: "konnichiha", reading: "コンイチハ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: fake)
        harness.type("konnichiha")
        harness.settle()
        #expect(harness.marked.text == "今イチは")
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "こんにちは")
        // 訂正の読みのほうがもっともらしいときは，今までどおり訂正で直す
        fake.scores["こんちは"] = 5
        let corrected = Harness(converter: fake)
        corrected.type("konnichiha")
        corrected.settle()
        #expect(corrected.marked.text == "紺地は")
    }

    @Test("Tab で採用した読みを，言語モデルの訂正が採用する前の読みに直し戻さない")
    func acceptedIsNotCorrectedBack() {
        let fake = converter()
        // 言語モデルは，採用した読みの「n」を余分な 1 打とみなして，打ったとおりの読みに直そうとする
        fake.corrections["konnnichiha"] = [
            ReadingCorrection(keys: "konnichiha", reading: "コンイチハ", score: 40, cost: 1),
            ReadingCorrection(keys: "konnnichiha", reading: "コンニチハ", score: -9, cost: 0),
        ]
        let harness = Harness(converter: fake)
        harness.type("konnichiha")
        harness.settle()
        harness.press(.tab)
        harness.settle()
        #expect(harness.marked.text == "こんにちは")
        harness.press(.space)
        #expect(harness.marked.text == "こんにちは")
        // 採用していなければ，この訂正は効く(テストの前提)
        fake.scores["こんいちは"] = 20
        let typed = Harness(converter: fake)
        typed.type("konnnichiha")
        typed.settle()
        #expect(typed.marked.text == "今イチは")
    }

    @Test("短い語(minna)も見直す．読み替えるところの無い短い語は，今までどおり見直さない")
    func shortWords() {
        let harness = Harness(converter: converter())
        harness.type("minna")
        #expect(harness.session.awaitsReview == false)
        harness.settle()
        #expect(harness.note?.contains("もしかして") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "みんな")
        let plain = Harness(converter: converter())
        plain.type("mika")
        #expect(plain.session.correctionRequest == nil)
        plain.settle()
        #expect(plain.note == nil)
    }
}
