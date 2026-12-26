import Foundation
import Testing
@testable import HajimeConverter

private let rules = LatticeConverter.ClauseRules(attachingClasses: [147...554], suffixClasses: [1297...1305], prefixClasses: [557...560], noMeaning: 500)
private let learningRules = LearningMemory.Rules(unlearnedClasses: [147...554], clauses: rules, noMeaning: 500, maximumCount: 255)

@Suite("自作のエンジンの学習・足す語・一覧・特別な候補")
struct EngineFeatureTests {
    @Test("学習: 語ごと(助詞は除く)・2 つの文節・全体を覚え，回数を数える")
    func learnsWordsClausesAndWhole() {
        var memory = LearningMemory()
        let words = [LearningMemory.Word(ruby: "キシャ", surface: "記者", leftClass: 1285, rightClass: 1285, meaning: 10),
                     LearningMemory.Word(ruby: "ガ", surface: "が", leftClass: 200, rightClass: 200, meaning: 500),
                     LearningMemory.Word(ruby: "キタ", surface: "来た", leftClass: 700, rightClass: 700, meaning: 20)]
        memory.learn(words, rules: learningRules, today: 20_000)
        let surfaces = Set(memory.all.map(\.surface))
        // 助詞の「が」は語ごとには覚えない．2 つの文節(記者が + 来た)と全体(記者が来た)は同じなので 1 つ
        #expect(surfaces == ["記者", "来た", "記者が来た"])
        memory.learn(words, rules: learningRules, today: 20_001)
        #expect(memory.all.first { $0.surface == "記者" }?.count == 2)
        #expect(memory.all.first { $0.surface == "記者" }?.lastDay == 20_001)
        memory.forget(ruby: "キシャ", surface: "記者")
        #expect(!memory.all.contains { $0.surface == "記者" })
    }

    @Test("学習の値は今のエンジンと同じ式(回数が多いほど，読みが長いほどよい)")
    func learnedValue() {
        #expect(abs(LearningMemory.value(count: 255, rubyCount: 4, maximumCount: 255) - (-2)) < 0.0001)
        #expect(LearningMemory.value(count: 1, rubyCount: 4, maximumCount: 255) < LearningMemory.value(count: 10, rubyCount: 4, maximumCount: 255))
        #expect(LearningMemory.value(count: 1, rubyCount: 2, maximumCount: 255) < LearningMemory.value(count: 1, rubyCount: 4, maximumCount: 255))
    }

    @Test("学習は JSON に書いて読み戻せる")
    func learningRoundTrip() throws {
        var memory = LearningMemory()
        memory.learn([LearningMemory.Word(ruby: "キシャ", surface: "記者", leftClass: 1285, rightClass: 1285, meaning: 10)], rules: learningRules, today: 1)
        let data = try JSONEncoder().encode(memory)
        #expect(try JSONDecoder().decode(LearningMemory.self, from: data) == memory)
    }

    @Test("足す語は読みで引け，格子に置かれて経路に入る")
    func extraWordsJoinLattice() throws {
        let data = makeDictionary([("キシャ", "記者", 1, 1, 10), ("キシャ", "汽車", 1, 1, 11)], classes: 2) { _, _ in 0 }
        let converter = LatticeConverter(dictionary: try ConverterDictionary(data: data),
                                         settings: .init(beginClass: 0, endClass: 0, unknownClass: 1, unknownCost: 40))
        #expect(converter.bestPath(for: "きしゃ")?.text == "記者")
        // 学習した「帰社」(値 −2．コスト 2)は辞書の語より安いので選ばれる
        let extra = ExtraWords([ExtraWord(ruby: "キシャ", surface: "帰社", leftClass: 1, rightClass: 1, meaning: -1, value: -2, kind: .learned)])
        let path = converter.bestPath(for: "きしゃ", extra: extra)
        #expect(path?.text == "帰社")
        #expect(path?.words.first?.extraKind == .learned)
        #expect(converter.wordsFromStart(of: "きしゃ", extra: extra).map(\.surface).first == "帰社")
    }

    @Test("表記を読みにそろえる: 辞書の語で表記と読みの両方に合う経路")
    func alignsText() throws {
        let data = makeDictionary([("キ", "木", 1, 1, 5), ("キシャ", "記者", 1, 1, 5), ("シャ", "車", 1, 1, 5)], classes: 2) { _, _ in 0 }
        let converter = LatticeConverter(dictionary: try ConverterDictionary(data: data),
                                         settings: .init(beginClass: 0, endClass: 0, unknownClass: 1, unknownCost: 40))
        #expect(converter.alignedPath(text: "木車", reading: "きしゃ")?.words.map(\.surface) == ["木", "車"])
        #expect(converter.alignedPath(text: "記者", reading: "きしゃ")?.words.map(\.surface) == ["記者"])
        // かなのままの字は 1 字の語にする
        #expect(converter.alignedPath(text: "木しゃ", reading: "きしゃ")?.words.map(\.surface) == ["木", "し", "ゃ"])
        #expect(converter.alignedPath(text: "汽車", reading: "きしゃ") == nil)
    }

    @Test("一覧の重複は，値が大きいか読みが長い方に替える(位置は最初に出た所)")
    func uniqueCandidates() {
        func candidate(_ text: String, _ value: Float, _ count: Int) -> ConvertedCandidate {
            ConvertedCandidate(text: text, value: value, readingCount: count, words: [], kind: .word)
        }
        let unique = CandidateAssembly.unique([candidate("a", -5, 2), candidate("b", -3, 2), candidate("a", -4, 2), candidate("b", -9, 3)])
        #expect(unique.map(\.text) == ["a", "b"])
        #expect(unique.map(\.value) == [-4, -9])
        #expect(CandidateAssembly.unique([candidate("a", -1, 1), candidate("", 0, 1)], seen: ["a"]).isEmpty)
    }

    @Test("特別な候補: 和暦と西暦・桁区切り・時刻・U+ の字・メールアドレス")
    func specialCandidates() {
        #expect(SpecialCandidates.westernYear(ofEraReading: "レイワ8ネン") == 2026)
        #expect(SpecialCandidates.westernYear(ofEraReading: "ヘイセイガンネン") == 1989)
        #expect(SpecialCandidates.eraYears(ofWesternReading: "2019ネン") == ["令和元年", "平成31年"])
        #expect(SpecialCandidates.eraYears(ofWesternReading: "1990ネン") == ["平成2年"])
        #expect(SpecialCandidates.eraYears(ofWesternReading: "1868ネン") == ["明治元年", "慶應4年"])
        #expect(SpecialCandidates.digitGrouped("1234567.89") == "1,234,567.89")
        #expect(SpecialCandidates.digitGrouped("-1000") == "-1,000")
        #expect(SpecialCandidates.digitGrouped("123") == nil)
        #expect(SpecialCandidates.time("930") == "9:30")
        #expect(SpecialCandidates.time("2460") == nil)
        #expect(SpecialCandidates.character(ofCode: "u+3042") == "あ")
        let special = SpecialCandidates(settings: .init(westernYearValue: -15, eraYearValue: -18, alternativeEraYearValue: -19, numberValue: -10,
                                                        characterValue: -10, versionValue: -30, emailValue: -13, emailWithoutNameValue: -20,
                                                        properNounClass: 1288, commonNounClass: 1285, generalMeaning: 501, yearMeaning: 237,
                                                        versionString: "Hajime (1.0)", emailDomains: ["gmail.com", "icloud.com"]))
        #expect(special.emailAddresses("taro@g").map(\.text) == ["taro@gmail.com"])
        #expect(special.candidates(for: "ばーじょん").map(\.text) == ["Hajime (1.0)"])
    }
}
