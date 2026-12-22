import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

@MainActor
@Suite("入力の機能(テンキー・切り替えのキー・記号・補正・読み違い・計算・送り仮名)")
struct FeatureScenarioTests {
    @Test("R-08: テンキーの数字は，読みを確定してから半角のまま確定する．設定を切れば読みに入れる")
    func keypad() {
        let harness = Harness(converter: FakeConverter(["か": [("蚊", nil)]]))
        // 短い読みもライブ変換して確かめる(ライブ変換しない文字数を 0 にする)
        harness.settings.current.liveConversionSkipLength = 0
        harness.type("ka")
        harness.press(.character("1"), isKeypad: true)
        #expect(harness.committed == "蚊1")
        #expect(harness.marked.isEmpty)

        var settings = DefaultSettings.settings
        settings.keypadDirect = false
        let off = Harness(settings: settings)
        off.press(.character("1"), isKeypad: true)
        #expect(off.committed.isEmpty)
        #expect(off.marked.text == "1")
    }

    @Test("R-08: Ctrl を押したテンキーのキーは，入力していなければアプリに渡し，入力中は読みに混ぜない", arguments: [(false, false), (true, false), (false, true)])
    func keypadWithControl(direct: Bool, calculation: Bool) {
        var settings = DefaultSettings.settings
        settings.keypadDirect = direct
        settings.keypadCalculation = calculation
        let harness = Harness(settings: settings)
        harness.press(.character("+"), .control, isKeypad: true)
        #expect(!harness.lastResult.handled)
        #expect(harness.committed.isEmpty && harness.marked.isEmpty)
        harness.type("ka")
        harness.press(.character("0"), .control, isKeypad: true)
        #expect(harness.lastResult.handled)
        harness.press(.enter)
        #expect(harness.committed == "か")
    }

    @Test("R-08: 変換中のテンキーの数字は，ほかの数字と同じく候補を選ぶ．その番号の候補が無ければ何もしない")
    func keypadWhileConverting() {
        let converter = FakeConverter(["へんかん": [("変換", nil), ("返還", nil)]])
        let harness = Harness(converter: converter, settings: .listPresentation)
        harness.type("henkan")
        harness.press(.space)
        harness.press(.character("2"), isKeypad: true)
        #expect(harness.committed == "返還")

        let outOfRange = Harness(converter: converter, settings: .listPresentation)
        outOfRange.type("henkan")
        outOfRange.press(.space)
        outOfRange.press(.character("9"))
        #expect(outOfRange.committed.isEmpty)
        #expect(outOfRange.lastResult.handled)
        #expect(outOfRange.session.isComposing)
    }

    @Test("R-09: 半角/全角は日本語と英数を入れ替え，変換を「日本語入力」にすれば英数から日本語にする")
    func modeKeys() {
        var settings = DefaultSettings.settings
        settings.keymap.entries.append(KeymapEntry(.anywhere, KeyStroke(.henkan), .japaneseMode))
        let harness = Harness(settings: settings)
        harness.press(.hankakuZenkaku)
        #expect(harness.session.mode == .direct)
        harness.press(.hankakuZenkaku)
        #expect(harness.session.mode == .japanese)
        harness.press(.eisu)
        #expect(harness.session.mode == .direct)
        harness.press(.henkan)
        #expect(harness.session.mode == .japanese)
    }

    @Test("R-09: 左右の Alt の単独押しに割り当てると，英数でも入力中でも変換中でも切り替わる．割り当てていない側は何もしない")
    func soloKeys() {
        var settings = DefaultSettings.settings
        settings.keymap.entries += [
            KeymapEntry(.anywhere, KeyStroke(.leftOption), .directMode), KeymapEntry(.anywhere, KeyStroke(.rightOption), .japaneseMode),
        ]
        let harness = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]), settings: settings)
        harness.press(.leftOption)
        #expect(harness.session.mode == .direct)
        harness.press(.rightOption)
        #expect(harness.session.mode == .japanese)
        harness.type("kana")
        harness.press(.rightCommand)
        #expect(!harness.lastResult.handled)
        #expect(harness.session.isComposing)
        harness.press(.space)
        harness.press(.leftOption)
        #expect(harness.committed == "仮名")
        #expect(harness.session.mode == .direct)
        // 既定では割り当てない
        let standard = Harness()
        standard.type("ka")
        for key in [KeyEvent.Key.leftOption, .rightOption, .leftCommand, .rightCommand] {
            standard.press(key)
            #expect(!standard.lastResult.handled)
        }
        #expect(standard.marked.text == "か")
        #expect(KeymapPreset.allCases.allSatisfy { !$0.keymap.entries.contains { $0.stroke.isSolo } })
    }

    @Test("R-09: CapsLock を切り替えに割り当てると，英数でも入力中でも切り替わる．既定では割り当てず，何もしない")
    func capsLockKey() {
        var settings = DefaultSettings.settings
        #expect(!settings.keymap.assignsCapsLock)
        settings.keymap.entries.append(KeymapEntry(.anywhere, KeyStroke(.capsLock), .toggleMode))
        #expect(settings.keymap.assignsCapsLock)
        let harness = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]), settings: settings)
        harness.press(.capsLock)
        #expect(harness.session.mode == .direct)
        harness.press(.capsLock)
        #expect(harness.session.mode == .japanese)
        harness.type("kana")
        harness.press(.capsLock)
        // 入力中に切り替えると，入力中の文字は確定してから英数になる
        #expect(harness.session.mode == .direct)
        // Shift を押した CapsLock は，割り当てた行の CapsLock ではない
        let shifted = Harness(settings: settings)
        shifted.press(.capsLock, [.shift])
        #expect(!shifted.lastResult.handled)
        #expect(shifted.session.mode == .japanese)
        // 既定では割り当てず，押しても何もしない
        let standard = Harness()
        standard.type("ka")
        standard.press(.capsLock)
        #expect(!standard.lastResult.handled)
        #expect(standard.marked.text == "か")
        #expect(KeymapPreset.allCases.allSatisfy { !$0.keymap.assignsCapsLock })
    }

    @Test("R-09: 切り替えに使わない変換は Space と同じに変換し，無変換はカタカナにする")
    func henkanMuhenkan() {
        let harness = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]), settings: .listPresentation)
        harness.type("kana")
        harness.press(.muhenkan)
        #expect(harness.marked.text == "カナ")
        let convert = Harness(converter: FakeConverter(["かな": [("仮名", nil)]]))
        convert.type("kana")
        convert.press(.henkan)
        #expect(convert.lattice != nil)
    }

    @Test("R-10: 利用者が変えた記号の決まりで「->」をまとめる")
    func symbolRule() {
        var settings = DefaultSettings.settings
        settings.symbolRules = [SymbolRule(kind: .sequence, input: "->", output: "⟶")]
        let harness = Harness(settings: settings)
        harness.type("a->")
        #expect(harness.marked.text.hasSuffix("⟶"))
    }

    @Test("R-02: 英単語の補正を切れば直さず，直さない語は直さない")
    func englishToggle() {
        var settings = DefaultSettings.settings
        settings.correction.english = false
        let off = Harness(lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]), settings: settings)
        off.type("pthon")
        #expect(off.marked.text != "python")

        var exceptions = DefaultSettings.settings
        exceptions.correction.exceptions = ["pthon"]
        let skip = Harness(lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]), settings: exceptions)
        skip.type("pthon")
        #expect(skip.marked.text != "python")
    }

    @Test("R-02: 利用者が足した置き換えの決まりを，綴りの辞書より先に使う")
    func customRule() {
        var settings = DefaultSettings.settings
        settings.correction.rules = [CorrectionRule(typed: "pthon", word: "Python3")]
        let harness = Harness(lexicon: FakeLexicon(suggestions: ["pthon": ["python"]]), settings: settings)
        harness.type("pthon")
        #expect(harness.marked.text == "Python3")
    }

    @Test("R-02: 日本語の打ち間違いの補正を切れば，打鍵が止まっても直さない")
    func japaneseToggle() {
        let converter = FakeConverter()
        converter.corrections["youdesu"] = [
            ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -5, cost: 2),
            ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -9, cost: 0),
        ]
        var settings = DefaultSettings.settings
        settings.correction.japanese = false
        settings.misreadings = false
        let harness = Harness(converter: converter, settings: settings)
        harness.type("youdesu")
        harness.settle()
        #expect(harness.marked.text == "ようです")
    }

    @Test("R-02: よくある読み違いは候補に正しい語を足し，止まれば「もしかして」と示して Tab で直す")
    func misreading() {
        let converter = FakeConverter(["ふいんき": [("ふいんき", nil)], "ふんいき": [("雰囲気", nil)]])
        let harness = Harness(converter: converter, settings: .listPresentation)
        harness.type("fuinnki")
        harness.settle()
        #expect(harness.note?.contains("雰囲気") == true)
        harness.press(.tab)
        #expect(harness.marked.text == "雰囲気")
        let supplemented = SupplementedConverter(FakeConverter(["ふいんき": [("ふいんき", nil)]]), settings: FakeSettings(), calendar: FakeCalendar())
        #expect(supplemented.candidates(for: "ふいんき").map(\.text) == ["ふいんき", "雰囲気"])
    }

    @Test("R-11: 「=」で終わる式は，計算した結果を先頭の候補にする")
    func calculation() {
        let converter = SupplementedConverter(FakeConverter(), settings: FakeSettings(), calendar: FakeCalendar())
        #expect(converter.candidates(for: "1＋2＊3＝").prefix(2).map(\.text) == ["7", "1+2*3=7"])
        var off = DefaultSettings.settings
        off.calculation = false
        #expect(SupplementedConverter(FakeConverter(), settings: FakeSettings(off), calendar: FakeCalendar()).candidates(for: "1＋2＝").isEmpty)
    }

    @Test("R-11: 計算の結果は，Space を押しても 1 つの文節にする(3600 を「3｜600」に分けない)", arguments: [CandidatePresentation.automatic, .segmentList])
    func calculationIsOneSegment(presentation: CandidatePresentation) {
        // Zenzai を使わない変換の語の並びは「1200*｜3=」．「1200*」の候補に「3」があると，結果の頭の「3」がこの文節に当たる
        let converter = FakeConverter(["1200*3=": [("1200*3=", nil)], "1200*": [("3", nil), ("1200*", nil)], "3=": [("600", nil), ("3=", nil)]])
        converter.words["1200*3="] = [
            Candidate.Word(text: "1200*", readingCount: 5, startsWithNoun: true), Candidate.Word(text: "3=", readingCount: 2, startsWithNoun: true),
        ]
        var settings = DefaultSettings.settings
        settings.candidatePresentation = presentation
        let harness = Harness(converter: converter, settings: settings, wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
        harness.type("1200*3=")
        #expect(harness.marked.text == "3600")
        harness.press(.space)
        #expect(harness.marked.segments.map(\.text) == ["3600"])
        #expect(harness.focusedAlternatives?.prefix(2) == ["3600", "1200*3=3600"])
        harness.press(.enter)
        #expect(harness.committed == "3600")
    }

    @Test("R-01: 読み全体で 1 つの日付になる語句は，語の並びが分かれても 1 つの文節にして，日付の候補を出す(あしたのろくよう)")
    func dateExpressionIsOneSegment() {
        let converter = FakeConverter(["あしたのろくよう": [("明日の六曜", nil)], "あしたの": [("明日の", nil)], "ろくよう": [("六曜", nil)]])
        converter.words["あしたのろくよう"] = [
            Candidate.Word(text: "明日", readingCount: 3, startsWithNoun: true), Candidate.Word(text: "の", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Candidate.Word(text: "六曜", readingCount: 4, startsWithNoun: true),
        ]
        let harness = Harness(converter: converter, wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
        harness.type("asitanorokuyou")
        harness.press(.space)
        #expect(harness.marked.segments.map(\.text) == ["明日の六曜"])
        #expect((harness.lattice?.total ?? 0) > 1)
    }

    @Test("R-01: 語の並びが 1 つの文節にまとまるときは，文節の候補で切り直さない(3｜回)")
    func singleClauseIsNotResplit() {
        let converter = FakeConverter(["3かい": [("3回", nil)]], clauses: ["3かい": [("3", 1), ("3回", 3)]])
        converter.words["3かい"] = [Candidate.Word(text: "3", readingCount: 1, startsWithNoun: true), Candidate.Word(text: "回", readingCount: 2, startsWithNoun: true)]
        let harness = Harness(converter: converter)
        harness.type("3kai")
        harness.press(.space)
        #expect(harness.marked.segments.map(\.text) == ["3回"])
    }

    @Test("R-14: 手書きのキーは設定がオンのときだけウィンドウを出す")
    func handwritingKey() {
        let key = KeyEvent(.character("h"), modifiers: [.control, .option])
        var disabled = DefaultSettings.settings
        disabled.handwriting = false
        let off = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(disabled))
        #expect(!off.handle(key, context: InputContext()).actions.contains(.showHandwriting))
        var settings = DefaultSettings.settings
        settings.handwriting = true
        let on = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings), takesToolKeysInDirectMode: true)
        #expect(on.handle(key, context: InputContext()).actions == [.showHandwriting])
        // macOS では，英数のときも効く
        _ = on.setMode(.direct)
        #expect(on.handle(key, context: InputContext()).actions == [.showHandwriting])
    }

    @Test("R-14: 手書きのウィンドウで選んだ文字は，組み立て中の読みを先に確定してから入れる")
    func handwritingInsert() {
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings())
        for character in "ka" { _ = session.handle(KeyEvent(.character(character)), context: InputContext()) }
        #expect(session.isComposing)
        let commits = session.insert("木").compactMap { action -> String? in
            if case .commit(let text) = action { return text }
            return nil
        }
        #expect(commits == ["か", "木"])
        #expect(!session.isComposing)
    }

    @Test("R-23: オンにすると読みから LaTeX のコマンドを候補に出し，第 1 候補は変えない．既定はオフ")
    func latexCommands() {
        let base = FakeConverter(["らむだ": [("ラムダ", nil), ("らむだ", nil)]])
        #expect(!SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "らむだ").map(\.text).contains("\\lambda"))
        var on = DefaultSettings.settings
        on.latexConversion = true
        let candidates = SupplementedConverter(base, settings: FakeSettings(on), calendar: FakeCalendar()).candidates(for: "らむだ").map(\.text)
        #expect(candidates == ["ラムダ", "らむだ", "λ", "Λ", "\\lambda", "\\Lambda"])
    }

    @Test("R-27: 読みが数字だけなら，丸数字・漢数字・ローマ数字を記号と同じ位置に差し込み，第 1 候補は変えない")
    func numberForms() {
        let base = FakeConverter(["21": [("21", nil), ("二十一", nil), ("２１", nil), ("2", 1)]])
        let candidates = SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "21").map(\.text)
        // エンジンの出した二十一は重ねない
        #expect(candidates == ["21", "二十一", "２１", "㉑", "二一", "弐拾壱", "ⅩⅩⅠ", "ⅹⅹⅰ", "2"])
    }

    @Test("R-27: エンジンが出した丸数字などは重ねず，足りない書き方だけを足す")
    func numberFormsWithoutDuplicates() {
        let base = FakeConverter(["1": [("1", nil), ("一", nil), ("①", nil)]])
        let candidates = SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "1").map(\.text)
        #expect(candidates == ["1", "一", "①", "❶", "⑴", "⒈", "壱", "Ⅰ", "ⅰ"])
    }

    @Test("R-27: エンジンが候補を出さない数字の読みでも，第 1 候補は打った数字のまま")
    func numberFormsKeepTypedDigitsFirst() {
        let candidates = SupplementedConverter(FakeConverter(), settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "120").map(\.text)
        #expect(candidates == ["120", "一二〇", "百二十", "壱百弐拾", "ⅭⅩⅩ", "ⅽⅹⅹ"])
    }

    @Test("R-27: 書き換えをオフにすると出さず，書き方を選ぶとその書き方だけを出す")
    func numberFormSettings() {
        let base = FakeConverter(["5": [("5", nil)]])
        var off = DefaultSettings.settings
        off.numberFormConversion = false
        #expect(SupplementedConverter(base, settings: FakeSettings(off), calendar: FakeCalendar()).candidates(for: "5").map(\.text) == ["5"])
        var circledOnly = DefaultSettings.settings
        circledOnly.numberFormParenthesized = false
        circledOnly.numberFormKanji = false
        circledOnly.numberFormRoman = false
        #expect(SupplementedConverter(base, settings: FakeSettings(circledOnly), calendar: FakeCalendar()).candidates(for: "5").map(\.text) == ["5", "⑤", "❺"])
        var withoutCircled = DefaultSettings.settings
        withoutCircled.numberFormCircled = false
        let candidates = SupplementedConverter(base, settings: FakeSettings(withoutCircled), calendar: FakeCalendar()).candidates(for: "5").map(\.text)
        #expect(!candidates.contains("⑤") && !candidates.contains("❺"))
        #expect(candidates.contains("五"))
    }

    @Test("R-27: 4 桁以上の数は 3 桁区切りをほかの書き方より先に出し，設定で切れる")
    func numberFormGrouping() {
        let base = FakeConverter(["1000000": [("1000000", nil)]])
        let candidates = SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "1000000").map(\.text)
        #expect(Array(candidates.prefix(3)) == ["1000000", "1,000,000", "１，０００，０００"])
        var off = DefaultSettings.settings
        off.numberFormGrouped = false
        let without = SupplementedConverter(base, settings: FakeSettings(off), calendar: FakeCalendar()).candidates(for: "1000000").map(\.text)
        #expect(!without.contains("1,000,000"))
        #expect(without.contains("百万"))
    }

    @Test("R-27: 0 で始まる数・小数・符号の付いた数は書き換えない", arguments: ["01", "1.5", "-3", "５０１ー"])
    func numberFormsSkipNonNumbers(reading: String) {
        let base = FakeConverter([reading: [(reading, nil)]])
        #expect(SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: reading).map(\.text) == [reading])
    }

    @Test("R-27: 打っているあいだは数字のままで，一覧と分岐図の文節の候補に丸数字が出る")
    func numberFormsInSession() throws {
        let table: [String: [(text: String, readingCount: Int?)]] = ["21": [("21", nil), ("二十一", nil), ("２１", nil)]]
        let list = Harness(converter: FakeConverter(table), settings: .listPresentation,
                           wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
        list.settings.current.liveConversionSkipLength = 0
        list.type("21")
        list.settle()
        #expect(list.marked.text == "21")
        list.press(.space)
        let entries = try #require(list.panel).entries.map(\.text)
        #expect(entries.prefix(4) == ["21", "二十一", "２１", "㉑"])

        let lattice = Harness(converter: FakeConverter(table, clauses: ["21": [("21", 2), ("二十一", 2)]]),
                              wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
        lattice.type("21")
        lattice.press(.space)
        let column = try #require(lattice.lattice?.columns.first)
        #expect(column.alternatives.contains("㉑"))
    }

    @Test("R-13: 郵便番号は住所を候補に出す．区切りがあれば先頭に，無ければ 2 番目に")
    func postalCode() {
        let postal = FakePostalCodes(["1000001": ["東京都千代田区千代田"]])
        let separated = SupplementedConverter(FakeConverter(["100ー0001": [("100ー0001", nil)]]), settings: FakeSettings(), calendar: FakeCalendar(), postalCodes: postal)
        #expect(separated.candidates(for: "100ー0001").first?.text == "東京都千代田区千代田")
        let plain = SupplementedConverter(FakeConverter(["1000001": [("1000001", nil)]]), settings: FakeSettings(), calendar: FakeCalendar(), postalCodes: postal)
        // 7 桁の数字なので，住所のあとに漢数字(百万一)も並ぶ
        #expect(plain.candidates(for: "1000001").map(\.text).prefix(2) == ["1000001", "東京都千代田区千代田"])
        var off = DefaultSettings.settings
        off.postalCodeConversion = false
        let disabled = SupplementedConverter(FakeConverter(), settings: FakeSettings(off), calendar: FakeCalendar(), postalCodes: postal)
        #expect(disabled.candidates(for: "100-0001").isEmpty)
    }

    @Test("R-12: 送り仮名は既定で本則を先にし，許容を選べば許容を先にする")
    func okurigana() {
        let base = FakeConverter(["おこなう": [("行なう", nil), ("行う", nil)]])
        #expect(SupplementedConverter(base, settings: FakeSettings(), calendar: FakeCalendar()).candidates(for: "おこなう").first?.text == "行う")
        var allowed = DefaultSettings.settings
        allowed.okuriganaStyle = .allowed
        #expect(SupplementedConverter(base, settings: FakeSettings(allowed), calendar: FakeCalendar()).candidates(for: "おこなう").first?.text == "行なう")
    }
}

/// 郵便番号のデータの代わり
@MainActor
final class FakePostalCodes: PostalCodeLooking {
    let table: [String: [String]]
    init(_ table: [String: [String]]) { self.table = table }
    func addresses(for code: String) -> [String] { table[code] ?? [] }

}
