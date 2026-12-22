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

    @Test("NICOLA は専用の判定を使うので行を持たない．ほかの配列は行を持つ", arguments: ThumbShiftLayoutChoice.allCases)
    func rules(choice: ThumbShiftLayoutChoice) {
        #expect((choice.rules == nil) == (choice == .nicola))
    }

    @Test("どの行も形が正しく，同じキーの組の行が重ならない", arguments: presets)
    func valid(choice: ThumbShiftLayoutChoice) throws {
        let rules = try #require(choice.rules)
        let allValid = rules.allSatisfy { $0.isValid }
        #expect(allValid)
        let layout = ChordLayout(rules: rules)
        #expect(layout.rejectedCount == 0)
        #expect(layout.acceptedCount == rules.count)
    }

    @Test("清音・濁音・半濁音・小さいかなが，直接か濁点・半濁点で，過不足なく 1 回ずつ打てる(作者の表に無いゎを除く)", arguments: presets)
    func kanaOnce(choice: ThumbShiftLayoutChoice) throws {
        let rules = try #require(choice.rules)
        let outputs = rules.map(\.output)
        var counts: [String: Int] = [:]
        for output in outputs { counts[output, default: 0] += 1 }
        // 同じ出力が 2 行にあるのは，作者の表が同じ記号を 2 つのキーに置いているもの(・ ！)だけ
        let repeated = counts.filter { $0.value > 1 }.map(\.key).sorted()
        let onlySymbols = repeated.allSatisfy { ["・", "！"].contains($0) }
        #expect(onlySymbols)
        let direct = Set(outputs.filter { $0.count == 1 }.map { $0.first! })
        var reachable = direct
        if direct.contains("゛") { reachable.formUnion(direct.compactMap { Self.voicedMarked[$0] }) }
        if direct.contains("゜") { reachable.formUnion(direct.compactMap { Self.semiVoicedMarked[$0] }) }
        let needed = Self.seion.union(Self.voiced).union(Self.semiVoiced).union(Self.small)
        #expect(needed.subtracting(reachable).isEmpty)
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
