import Testing
@testable import HajimeDomain

@Suite("数字と英字に続く記号の表(R-28)")
struct SymbolTableTests {
    @Test("数字のあとの「.」「,」は数字と同じ幅のピリオドとカンマ", arguments: [
        (Character("."), Character("3"), "."), (",", "0", ","), (".", "３", "．"), (",", "９", "，"),
    ] as [(Character, Character, String)])
    func numberSeparator(character: Character, previous: Character, expected: String) {
        #expect(SymbolTable.numberSeparator(for: character, after: previous, settings: DefaultSettings.settings) == expected)
    }

    @Test("数字のあとでなければ句読点のまま(nil)", arguments: [Character("あ"), "a", "ー", "、"])
    func notAfterDigit(previous: Character) {
        #expect(SymbolTable.numberSeparator(for: ".", after: previous, settings: DefaultSettings.settings) == nil)
        #expect(SymbolTable.numberSeparator(for: ".", after: nil, settings: DefaultSettings.settings) == nil)
        #expect(SymbolTable.numberSeparator(for: "/", after: "3", settings: DefaultSettings.settings) == nil)
    }

    @Test("英数字のあとの「-」は，その文字と同じ幅のハイフン．かなと記号のあとは長音(nil)", arguments: [
        (Character("3"), "-"), ("A", "-"), ("z", "-"), ("３", "－"), ("Ａ", "－"),
    ] as [(Character, String?)])
    func hyphen(previous: Character, expected: String?) {
        #expect(SymbolTable.hyphen(after: previous, settings: DefaultSettings.settings) == expected)
    }

    @Test("かな・記号のあと・読みの先頭では長音にする", arguments: [Character("あ"), "ー", "＞", "、"])
    func longVowel(previous: Character) {
        #expect(SymbolTable.hyphen(after: previous, settings: DefaultSettings.settings) == nil)
        #expect(SymbolTable.hyphen(after: nil, settings: DefaultSettings.settings) == nil)
    }

    @Test("設定をオフにすると，いつも句読点と長音にする")
    func settingsOff() {
        var settings = DefaultSettings.settings
        settings.numberSeparators = false
        settings.alphanumericHyphen = false
        #expect(SymbolTable.numberSeparator(for: ".", after: "3", settings: settings) == nil)
        #expect(SymbolTable.hyphen(after: "3", settings: settings) == nil)
        #expect(SymbolTable.sign(before: "3", settings: settings) == nil)
    }

    @Test("数字の前の符号は数字と同じ幅")
    func sign() {
        #expect(SymbolTable.sign(before: "3", settings: DefaultSettings.settings) == "-")
        #expect(SymbolTable.sign(before: "３", settings: DefaultSettings.settings) == "－")
        #expect(SymbolTable.sign(before: "a", settings: DefaultSettings.settings) == nil)
    }

    @Test("読みが「-」で打った長音だけのときだけ，符号に置き換える")
    func replaceLeadingLongVowel() {
        var composition = Composition()
        composition.insertRomaji("-")
        let replaced = composition.replaceLeadingLongVowel(with: "-")
        #expect(replaced)
        #expect(composition.conversionReading == "-")
        var longer = Composition()
        for key in "ra-" { longer.insertRomaji(key) }
        let replacedLonger = longer.replaceLeadingLongVowel(with: "-")
        #expect(!replacedLonger)
        #expect(longer.conversionReading == "らー")
    }

    @Test("「？と！で確定」は ？ と ！ だけ，「句読点で確定」は句読点だけで確定する")
    func commitsComposition() {
        var settings = DefaultSettings.settings
        #expect(!SymbolTable.commitsComposition(after: "？", settings: settings))
        settings.questionExclamationCommits = true
        #expect(SymbolTable.commitsComposition(after: "？", settings: settings))
        #expect(SymbolTable.commitsComposition(after: "!", settings: settings))
        #expect(!SymbolTable.commitsComposition(after: "。", settings: settings))
        settings.punctuationCommits = true
        #expect(SymbolTable.commitsComposition(after: "。", settings: settings))
    }

    @Test("記号のキーの文字は，1 つずつ半角にしたり別の文字にしたりできる．変えていないキーは今までどおり")
    func keyRules() {
        var settings = DefaultSettings.settings
        func text(_ character: Character, _ profile: AppProfile = .standard) -> String { SymbolTable.text(for: character, profile: profile, settings: settings) }
        #expect(text("!") == "！")
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "!", output: "！", isEnabled: false), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "[", output: "["), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "~", output: "～"), in: &settings)
        #expect(text("!") == "!")
        #expect(text("[") == "[")
        #expect(text("]") == "」")
        #expect(text("~") == "～")
        #expect(text("?") == "？")
        // エディタとターミナルでは，変えた文字も使わず半角のまま
        #expect(text("~", .programming) == "~")
        // 既定に戻したら，重ねた決まりは残らない
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "!", output: "！"), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "[", output: "「"), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "~", output: "〜"), in: &settings)
        #expect(settings.symbolRules.isEmpty)
    }

    @Test("句読点・括弧・「/」のキーの既定は，それぞれの設定の文字")
    func keyDefaultsFollowSettings() {
        var settings = DefaultSettings.settings
        settings.punctuation = .commaPeriod
        settings.brackets = .square
        settings.slash = .slash
        let items = SymbolRuleEditing.items(.key, in: settings)
        #expect(items.map(\.input) == SymbolTable.keys.map(String.init))
        #expect(items.allSatisfy { $0.origin == .standard && $0.isEnabled })
        let outputs = Dictionary(uniqueKeysWithValues: items.map { ($0.input, $0.output) })
        #expect(outputs[","] == "，" && outputs["."] == "．" && outputs["["] == "［" && outputs["/"] == "／")
    }

    @Test("文字を変えた「:」「/」「,」でも，数字のあいだの区切りと句読点での確定は働く")
    func changedKeysKeepOtherRules() {
        var settings = DefaultSettings.settings
        settings.punctuationCommits = true
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: ":", output: "︰"), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: "/", output: "÷"), in: &settings)
        SymbolRuleEditing.save(SymbolRule(kind: .key, input: ".", output: "．"), in: &settings)
        #expect(SymbolTable.separatorBetweenDigits(tail: ["3", "︰"], settings: settings) == ":")
        #expect(SymbolTable.separatorBetweenDigits(tail: ["3", "÷"], settings: settings) == "/")
        #expect(SymbolTable.commitsComposition(after: "．", settings: settings))
        #expect(!SymbolTable.commitsComposition(after: "。", settings: settings))
    }
}
