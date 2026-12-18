import Foundation
@testable import HajimeDomain
import HajimeTestSupport
import Testing

/// 覚えた点を使い回す計算が，毎回はじめから計算した値と 1 ビットも違わないことを確かめる
@Suite("探索の中の点の使い回し")
struct SearchScoreCacheTests {
    private typealias Writer = FingerprintTableWriter

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    /// 文字の並びを半分ほどだけ入れたデータ(長い並びが無く，短い並びに下がる道も通る)
    private func sequences(_ letters: [String], using generator: inout Generator) throws -> FingerprintTable {
        var values: [UInt64: Double] = [:]
        var heads = [""]
        for _ in 0..<4 {
            heads = heads.flatMap { head in letters.map { head + $0 } }.filter { _ in Bool.random(using: &generator) }
            for key in heads { values[Writer.key(key)] = Double.random(in: -11 ... -1, using: &generator) }
        }
        return try FingerprintTable(data: Writer.data(kind: 1, values: values, order: 5))
    }

    private func bundledModel(_ letters: [String], using generator: inout Generator) throws -> CharacterNGramModel {
        func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        var keys: [UInt64: Float] = [:]
        for first in letters + [""] {
            for second in letters where Bool.random(using: &generator) {
                keys[CharacterNGramModel.hash(Array((first + second).unicodeScalars)[...])] = Float.random(in: -9 ... -1, using: &generator)
            }
        }
        var data = Data("HJLM1".utf8 + [0, 0, 0])
        append(UInt32(4), to: &data)
        append(UInt32(keys.count), to: &data)
        append(Float(-12).bitPattern, to: &data)
        append(Float(-1).bitPattern, to: &data)
        for (key, _) in keys.sorted(by: { $0.key < $1.key }) { append(key, to: &data) }
        for (_, value) in keys.sorted(by: { $0.key < $1.key }) { append(value.bitPattern, to: &data) }
        return try CharacterNGramModel(data: data)
    }

    @Test("文字ごとに覚えた点の合計は，並びをはじめから引いた点と同じになる．覚える数が少なくて上書きが起きても変わらない", arguments: [1, 7, 4096])
    func matchesDirectScores(capacity: Int) throws {
        var generator = Generator(state: 12)
        let letters = ["^", "$", "今", "日", "は", "𠮟"]
        let model = try SearchLanguageModel(sequences: sequences(letters, using: &generator))
        let bundled = try bundledModel(letters, using: &generator)
        var cache = SequenceScoreCache(count: capacity)
        for _ in 0..<3000 {
            let history = (0..<Int.random(in: 0...4, using: &generator)).map { _ in letters.randomElement(using: &generator)! }.joined()
            let word: String? = Int.random(in: 0..<8, using: &generator) == 0
                ? nil : (0..<Int.random(in: 1...7, using: &generator)).map { _ in letters.randomElement(using: &generator)! }.joined()
            let starts = Bool.random(using: &generator)
            var packed = ScalarHistory()
            for scalar in history.unicodeScalars { packed.append(scalar) }
            let scores = model.sequenceScores(of: word, after: packed, startsSentence: starts, bundled: bundled, cache: &cache)
            let scalars = Array(history.unicodeScalars)
            #expect(scores.bundled == bundled.logProbability(of: (word ?? "").unicodeScalars, after: scalars, countsEnd: word == nil))
            #expect(scores.table == model.logProbability(of: word, after: scalars, startsSentence: starts))
        }
    }

    @Test("読みの範囲ごとに覚えた点は，毎回はじめから求めた点と同じになる．読みが替わっても前の読みの分は混ざらない")
    func matchesDirectReadingScores() throws {
        var generator = Generator(state: 34)
        let readings = ["きしゃのきしゃが", "きしゃで", "かきしゃ"].map { Array($0) }
        let words = ["記者", "汽車", "の"]
        var values: [UInt64: Double] = [:]
        for ruby in ["キシャ", "ノ", "キ"] {
            values[Writer.key("R\t\(ruby)")] = -3
            for word in words {
                if word != "の" { values[Writer.key("A\t\(ruby)\t\(word)")] = -2 }
                values[Writer.key("P\t\(ruby)\t\(word)")] = -1
                for feature in ["l1ノ", "r1ガ", "r1ノ", "r2ノキ", "l^", "r$", "Lシャ", "Rシャ", "r1デ"] where Bool.random(using: &generator) {
                    values[Writer.key("F\t\(ruby)\t\(feature)")] = 0
                    if Bool.random(using: &generator) { values[Writer.key("X\t\(ruby)\t\(word)\t\(feature)")] = Double.random(in: -5 ... -1, using: &generator) }
                }
            }
        }
        let model = try SearchLanguageModel(sequences: try FingerprintTable(data: Writer.data(kind: 1, values: [Writer.key("無"): -1])),
                                            readingContext: try FingerprintTable(data: Writer.data(kind: 4, values: values)))
        var cache = ReadingContextCache()
        var found = 0
        for _ in 0..<2000 {
            let reading = readings.randomElement(using: &generator)!
            let start = Int.random(in: 0..<reading.count, using: &generator)
            let range = start..<Int.random(in: (start + 1)...reading.count, using: &generator)
            let word = words.randomElement(using: &generator)!
            let cached = model.readingScores(of: word, reading: reading, range: range, cache: &cache)
            let direct = model.readingScores(of: word, reading: reading, range: range)
            #expect(cached == direct)
            if direct.context != 0 { found += 1 }
        }
        #expect(found > 0)
        #expect(model.readingScores(of: "記者", reading: readings[0], range: 4..<7, cache: &cache)
            != model.readingScores(of: "記者", reading: readings[1], range: 0..<3, cache: &cache))
    }

    @Test("割り方のデータにある語は単位ごとの点の合計になる．よくある割り方は番号で，ほかは 1 つずつ引く．データに無い語は，内容語だけをそのまま引く")
    func addsScoresOfPieces() throws {
        var values: [UInt64: Double] = [:]
        for (ruby, word, prior) in [("ツカム", "掴む", -1.0), ("ヒツヨウ", "必要", -2.0), ("ヲツカム", "を掴む", -5.0)] {
            values[Writer.key("R\t\(ruby)")] = -8
            values[Writer.key("A\t\(ruby)\t\(word)")] = -1
            values[Writer.key("P\t\(ruby)\t\(word)")] = prior
        }
        // 0 番 = 助詞 1 字のあとの 2 字(読み 3 字)．「必要を掴む」は 1 つずつ引く(間の字数，長さ，間の読みの字数，読みの長さ)
        var splits = ["S\tヲツカム\tを掴む": 0, "N\t0": 1, "E\t0\t0\t0": 1, "E\t0\t0\t1": 2, "E\t0\t0\t2": 1, "E\t0\t0\t3": 3,
                      "S\tヒツヨウヲツカム\t必要を掴む": 255, "S\tヒツヨウヲツカム\t必要を掴む\t0": 0, "S\tヒツヨウヲツカム\t必要を掴む\t1": 1]
        for (number, unit) in [[0, 2, 0, 4], [1, 2, 1, 3]].enumerated() {
            for (index, value) in unit.enumerated() { splits["Q\t\(number)\t\(index)"] = value }
        }
        let splitValues = Dictionary(uniqueKeysWithValues: splits.map { (Writer.key($0.key), Double($0.value)) })
        func model(_ table: WordSplitTable?) throws -> SearchLanguageModel {
            try SearchLanguageModel(sequences: try FingerprintTable(data: Writer.data(kind: 1, values: [Writer.key("無"): -1])),
                                    readingContext: try FingerprintTable(data: Writer.data(kind: 4, values: values)), wordSplits: table)
        }
        let split = try model(WordSplitTable(table: try FingerprintTable(data: Writer.data(kind: 5, values: splitValues, base: 0, step: 1))))
        let plain = try model(nil)
        let reading = Array("ひつようをつかむ")
        func prior(_ model: SearchLanguageModel, _ word: String, _ range: Range<Int>, isContent: Bool) -> Double {
            var cache = ReadingContextCache()
            return model.wordScores(of: word, reading: reading, range: range, isContent: isContent, cache: &cache).prior
        }
        let verb = prior(plain, "掴む", 5..<8, isContent: true), noun = prior(plain, "必要", 0..<4, isContent: true)
        #expect((verb + 1).magnitude < 0.1 && (noun + 2).magnitude < 0.1)
        #expect(prior(split, "を掴む", 4..<8, isContent: false) == verb)
        #expect(prior(split, "必要を掴む", 0..<8, isContent: true) == noun + verb)
        #expect(prior(split, "掴む", 5..<8, isContent: true) == verb)
        #expect(prior(split, "掴む", 5..<8, isContent: false) == 0)
        // 割り方のデータが無ければ，1 語をそのまま引く
        #expect(prior(plain, "を掴む", 4..<8, isContent: false) == 0)
        #expect(throws: WordSplitTable.FormatError.wrongKind) { try WordSplitTable(table: try FingerprintTable(data: Writer.data(kind: 4, values: values))) }
    }

    @Test("詰めた履歴は，新しい方から 6 字までを持ち，残す字数を絞れる")
    func keepsRecentCharacters() {
        var history = ScalarHistory()
        #expect(history.last == nil && history.scalars.isEmpty)
        for scalar in "我輩は𠮟る猫だ".unicodeScalars { history.append(scalar) }
        #expect(String(String.UnicodeScalarView(history.scalars)) == "輩は𠮟る猫だ")
        history.keep(last: 4)
        #expect(String(String.UnicodeScalarView(history.scalars)) == "𠮟る猫だ")
        history.keep(last: 2)
        #expect(String(String.UnicodeScalarView(history.scalars)) == "猫だ" && history.count == 2 && history.last == "だ")
        history.keep(last: 0)
        #expect(history == ScalarHistory())
    }
}
