import HajimeDomain
import Testing

@Suite("同梱の同時打鍵・シフトの配列")
struct ChordPresetTests {
    static let presets = ThumbShiftLayoutChoice.allCases.filter { $0.rules != nil }

    private static let seion = Set("あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをん")
    private static let voiced = Set("がぎぐげござじずぜぞだぢづでどばびぶべぼ")
    private static let semiVoiced = Set("ぱぴぷぺぽ")
    private static let small = Set("ぁぃぅぇぉゃゅょっ")
    /// 濁点・半濁点を足せるかな．は行は両方に出るので分けて持つ
    private static let voicedMarked: [Character: Character] = Dictionary(uniqueKeysWithValues:
        zip("かきくけこさしすせそたちつてとはひふへほ", "がぎぐげござじずぜぞだぢづでどばびぶべぼ"))
    private static let semiVoicedMarked: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("はひふへほ", "ぱぴぷぺぽ"))

    @Test("どの配列も，同時打鍵の行か親指シフトの表のどちらか片方を持つ", arguments: ThumbShiftLayoutChoice.allCases)
    func hasOneForm(choice: ThumbShiftLayoutChoice) {
        #expect((choice.rules == nil) != (choice.thumbShiftLayout == nil))
    }

    @Test("どの行も形が正しく，同じキーの組の行が重ならない", arguments: presets)
    func valid(choice: ThumbShiftLayoutChoice) throws {
        let rules = try #require(choice.rules)
        for rule in rules where !rule.isValid { Issue.record("\(rule.keys) \(rule.output)") }
        let layout = ChordLayout(rules: rules)
        #expect(layout.rejectedCount == 0)
        #expect(layout.acceptedCount == rules.count)
    }

    private static let keyNames = "1234567890-^¥qwertyuiop@[asdfghjkl;:]zxcvbnm,./_".map(String.init)

    /// 配列が直接出す文字列
    private static func outputs(of choice: ThumbShiftLayoutChoice) throws -> Set<String> {
        if let rules = choice.rules { return Set(rules.map(\.output)) }
        let layout = try #require(choice.thumbShiftLayout)
        return Set(keyNames.flatMap { key in
            [nil, .left, .right].compactMap { layout.output(forKey: key, thumb: $0) }
                + [layout.shiftedOutput(for: KeyEvent(.character(key.first ?? " "), modifiers: .shift, keyLabel: key))].compactMap { $0 }
        })
    }

    @Test("清音・濁音・半濁音・小さいかなが，直接か濁点・半濁点で，どれも打てる", arguments: ThumbShiftLayoutChoice.allCases)
    func coversKana(choice: ThumbShiftLayoutChoice) throws {
        let outputs = try Self.outputs(of: choice)
        let direct = Set(outputs.filter { $0.count == 1 }.compactMap(\.first))
        var reachable = direct
        if direct.contains("゛") { reachable.formUnion(direct.compactMap { Self.voicedMarked[$0] }) }
        if direct.contains("゜") { reachable.formUnion(direct.compactMap { Self.semiVoicedMarked[$0] }) }
        let needed = Self.seion.union(Self.voiced).union(Self.semiVoiced).union(Self.small)
        // もとの配列に無いかな
        let missing: [ThumbShiftLayoutChoice: Set<Character>] = [
            // 「ゃ」は「しゃ」「きゃ」のように組で打つ
            .nara: ["ゃ"],
            // 母音・「ん」・「っ」などは，ローマ字の綴りで打つ
            .romajiChord: ["あ", "い", "え", "お", "ん", "っ", "ゃ", "ゅ", "ょ"],
        ]
        #expect(needed.subtracting(reachable) == missing[choice, default: []])
    }

    @Test("このプロジェクトで書き起こした配列の表は，かなを過不足なく 1 回ずつ持つ", arguments: [ThumbShiftLayoutChoice.asuka, .tron, .shinGeta, .shinJIS])
    func kanaOnce(choice: ThumbShiftLayoutChoice) throws {
        var counts: [String: Int] = [:]
        // ほかのキーとの組だけにあるキーの，元のはたらきの行(「{key}」)は数えない
        for rule in try #require(choice.rules) where rule.output != "{key}" { counts[rule.output, default: 0] += 1 }
        // 同じ出力が 2 行にあるのは，作者の表が同じ記号を 2 つのキーに置いているもの(・ ！)だけ
        #expect(Set(counts.filter { $0.value > 1 }.keys).isSubset(of: ["・", "！"]))
    }

    @Test("新下駄: 拗音 33 種を直接の行で打てる")
    func shinGetaYoon() throws {
        let rules = try #require(ThumbShiftLayoutChoice.shinGeta.rules)
        let outputs = Set(rules.map(\.output))
        for head in "きしちにひみりぎじびぴ" {
            for tail in "ゃゅょ" { #expect(outputs.contains("\(head)\(tail)"), "\(head)\(tail)") }
        }
    }
}
