import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 登録できる語は，読みと表記の長さも字の種類も自由(「よろ」→ よろしくお願いします)．どの組み合わせで変換・文節の操作をしても落ちないことを確かめる．
/// エンジンが落ちると，そのときに打っていた文字がすべて失われる．毎回同じ並びになるよう，種を決めた乱数を使う
@Suite("登録した語の総当たり")
@MainActor
struct RegisteredWordFuzzTests {
    private typealias Word = Candidate.Word

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 29)
        }
    }

    private static let syllables = [("yo", "よ"), ("ro", "ろ"), ("o", "お"), ("wo", "を"), ("no", "の"), ("ni", "に"), ("ga", "が"), ("ta", "た"), ("ki", "き"), ("si", "し"),
                                    ("te", "て"), ("de", "で"), ("mo", "も"), ("go", "ご"), ("sa", "さ")]
    private static let pools: [[Character]] = [
        Array("よろしくおねがいのをにでてはもごさまようなりんっ"), Array("ヨロシクデータベースー"), Array("願会議室日本方用内各新食思出一二時"), Array("abcXYZ019"),
        Array("、。・@「」()!-"), Array("😀👨‍👩‍👧🍺🇯🇵"),
    ]
    /// 語の中で切る決まりに当たる形
    private static let shaped = ["よろしくお願いします", "のを願います", "のは難しい", "さんの動画", "をお待ちし", "な人だ", "てお", "ことを思い出し", "とても美しく", "もう一度", "ような形", "にやり直す",
                                 "でくださいね", "お疲れさまでした", "はいい", "をし", "ぜひご", "taro@example.com"]

    private static func text(_ generator: inout Generator) -> String {
        if Int.random(in: 0..<3, using: &generator) == 0 { return shaped.randomElement(using: &generator)! }
        let used = (0..<Int.random(in: 1...3, using: &generator)).map { _ in pools.randomElement(using: &generator)! }
        return String((0..<Int.random(in: 1...12, using: &generator)).map { _ in used.randomElement(using: &generator)!.randomElement(using: &generator)! })
    }

    /// 品詞の印はどの組み合わせもありうる
    private static func word(_ text: String, readingCount: Int, _ generator: inout Generator) -> Word {
        func flag() -> Bool { Int.random(in: 0..<3, using: &generator) == 0 }
        return Word(text: text, readingCount: readingCount, startsWithParticle: flag(), endsWithParticle: flag(), startsWithNoun: flag(), startsWithPredicate: flag(),
                    startsWithConjunctiveParticle: flag(), endsWithSentenceFinalParticle: flag(), isFunctionWord: flag(), isCommonNoun: flag(), endsWithSokuon: flag())
    }

    @Test("文節の読みの長さはどれも 1 以上で，合計は読みの長さと同じ．字をつなぐと元の文になる")
    func clauseLengths() {
        var generator = Generator(state: 0x4a11)
        for _ in 0..<20_000 {
            let words = (0..<Int.random(in: 1...4, using: &generator)).map { _ in
                Self.word(Self.text(&generator), readingCount: Int.random(in: 1...5, using: &generator), &generator)
            }
            let count = words.reduce(0) { $0 + $1.readingCount }
            let reading = String((0..<count).map { _ in Character(Self.syllables.randomElement(using: &generator)!.1) })
            for given in [reading, nil] {
                let clauses = ClauseSplitter.clauses(of: words, reading: given), pieces = ClauseSplitter.pieces(of: words, reading: given)
                let text = words.map(\.text).joined()
                guard clauses.allSatisfy({ $0.readingCount > 0 }), pieces.allSatisfy({ $0.readingCount > 0 }),
                      clauses.reduce(0, { $0 + $1.readingCount }) == count, clauses.map(\.text).joined() == text else {
                    Issue.record("\(words.map { "\($0.text)(\($0.readingCount))" }) → \(clauses)")
                    return
                }
            }
        }
    }

    @Test("読みを短くして登録した語は，語の中で切らずに 1 つの文節にする")
    func keepsShortened() {
        let word = Word(text: "よろしくお願いします", readingCount: 2)
        #expect(ClauseSplitter.clauses(of: [word], reading: "よろ") == [.init(text: "よろしくお願いします", readingCount: 2)])
        // 読みのとおりの語は，これまでどおり切る
        let full = Word(text: "よろしくお願いします", readingCount: 11)
        #expect(ClauseSplitter.clauses(of: [full], reading: "よろしくおねがいします").count == 2)
    }

    @Test("登録した語を，単独と文の中で変換し，文節を移る・長さを変える・打ち直す・再変換する操作のどれでも落ちない")
    func operations() {
        var generator = Generator(state: 0x71c3)
        let keys: [(KeyEvent.Key, KeyEvent.Modifiers)] = [
            (.space, []), (.right, []), (.left, []), (.right, .shift), (.left, .shift), (.down, []), (.up, []), (.backspace, .shift), (.backspace, []), (.escape, []),
            (.enter, []), (.tab, []), (.character("a"), []), (.character("k"), []), (.character("2"), []), (.home, []), (.end, []), (.function(7), []),
        ]
        for _ in 0..<1_500 {
            let typed = (0..<Int.random(in: 1...5, using: &generator)).map { _ in Self.syllables.randomElement(using: &generator)! }
            let reading = typed.map(\.1).joined(), text = Self.text(&generator)
            let before = Bool.random(using: &generator) ? ("kyouno", "きょうの", "今日の") : ("", "", ""), after = Bool.random(using: &generator) ? ("wotukau", "をつかう", "を使う") : ("", "", "")
            let whole = before.1 + reading + after.1, sentence = before.2 + text + after.2
            let converter = FakeConverter()
            converter.table[reading + "を"] = [(text + "を", nil)]
            converter.table[reading] = [(text, nil)]
            converter.table[whole] = [(sentence, nil)]
            var words: [Word] = []
            if !before.0.isEmpty { words += [Word(text: "今日", readingCount: 3, startsWithNoun: true), Word(text: "の", readingCount: 1, startsWithParticle: true, endsWithParticle: true)] }
            words.append(Self.word(text, readingCount: reading.count, &generator))
            if !after.0.isEmpty { words += [Word(text: "を", readingCount: 1, startsWithParticle: true, endsWithParticle: true), Word(text: "使う", readingCount: 3, startsWithPredicate: true)] }
            converter.words[whole] = words
            converter.words[reading] = [words[before.0.isEmpty ? 0 : 2]]
            converter.candidateWords[sentence] = words
            converter.candidateWords[text] = converter.words[reading]
            var settings = DefaultSettings.settings
            if Bool.random(using: &generator) { settings.userDictionary = [UserDictionaryEntry(reading: reading, word: text)] }
            if Int.random(in: 0..<3, using: &generator) == 0 { settings.candidatePresentation = .list }
            let harness = Harness(converter: converter, settings: settings, wrap: { SupplementedConverter($0, settings: $1, calendar: FakeCalendar()) })
            harness.type(before.0 + typed.map(\.0).joined() + after.0)
            harness.settle()
            harness.press(.space)
            for _ in 0..<8 {
                let (key, modifiers) = keys.randomElement(using: &generator)!
                harness.press(key, modifiers)
            }
            harness.press(.enter)
            _ = harness.session.reconvert(sentence, reading: whole, context: InputContext())
            for _ in 0..<4 {
                let (key, modifiers) = keys.randomElement(using: &generator)!
                harness.press(key, modifiers)
            }
        }
    }
}
