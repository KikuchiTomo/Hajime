import Foundation
@testable import HajimeDomain
import HajimeTestSupport
import Testing

@Suite("探索の中で使う言語モデルの表")
struct SearchLanguageModelTests {
    private typealias Writer = FingerprintTableWriter
    private let step = 12.0 / 255

    private func sequences(_ values: [String: Double], order: UInt32 = 5) throws -> FingerprintTable {
        let keyed = Dictionary(uniqueKeysWithValues: values.map { (Writer.key($0.key), $0.value) })
        return try FingerprintTable(data: Writer.data(kind: 1, values: keyed, order: order))
    }

    @Test("表は入れたキーの値を返し，入れていないキーには返さない(区画の数や目印の間隔が違っても)")
    func looksUp() throws {
        let words = (0..<300).map { "語\($0)" }
        let values = Dictionary(uniqueKeysWithValues: words.enumerated().map { (Writer.key($0.element), -Double($0.offset % 100) * 0.1) })
        for interval: UInt32 in [1, 4, 256] {
            let table = try FingerprintTable(data: Writer.data(kind: 3, values: values, fingerprintBits: 24, interval: interval))
            for (index, word) in words.enumerated() {
                let found: Double = try #require(table.value(for: Writer.key(word)))
                // 式を分けて書く(1 つの式にすると，macOS のコンパイラーが型を決められない)
                let difference: Double = abs(found + Double(index % 100) * 0.1)
                #expect(difference <= step / 2 + 0.0001)
            }
            #expect((0..<300).allSatisfy { table.value(for: Writer.key("無い\($0)")) == nil })
        }
    }

    @Test("形が違えば読まない")
    func rejectsInvalid() throws {
        let good = Writer.data(kind: 1, values: [Writer.key("学"): -1])
        #expect(throws: FingerprintTable.FormatError.invalid) { _ = try FingerprintTable(data: Data("HJFT1".utf8)) }
        #expect(throws: FingerprintTable.FormatError.invalid) { _ = try FingerprintTable(data: good.dropLast()) }
        var kind = good
        kind[8] = 9
        #expect(throws: FingerprintTable.FormatError.invalid) { _ = try FingerprintTable(data: kind) }
        // 並びの表でないものは，探索の表として受け付けない．組の表とまとまりの表は両方そろえる
        let runs = try FingerprintTable(data: Writer.data(kind: 3, values: [Writer.key("学"): 1]))
        #expect(throws: SearchLanguageModel.FormatError.wrongKind) { _ = try SearchLanguageModel(sequences: runs) }
        #expect(throws: SearchLanguageModel.FormatError.wrongKind) {
            _ = try SearchLanguageModel(sequences: try FingerprintTable(data: good), pairs: nil, runs: runs)
        }
    }

    @Test("並びの点は，いちばん長い並びの値を使い，無ければ短い並びに下げて点を引く")
    func usesLongestSequence() throws {
        let model = try SearchLanguageModel(sequences: sequences(["学": -4, "校": -5, "学校": -1, "^学": -2, "校$": -3]))
        let tolerance = Float(step / 2 + 0.0001)
        // 次数 5，1 字下りるごとに −1
        #expect(abs(model.logProbability(of: "校", after: ["学"], startsSentence: false) - (-1 - 3)) <= tolerance)
        #expect(abs(model.logProbability(of: "学", after: [], startsSentence: true) - (-2 - 3)) <= tolerance)
        #expect(abs(model.logProbability(of: "学", after: [], startsSentence: false) - (-4 - 4)) <= tolerance)
        #expect(abs(model.logProbability(of: nil, after: ["校"], startsSentence: false) - (-3 - 3)) <= tolerance)
        #expect(abs(model.logProbability(of: "学校", after: [], startsSentence: true) - (-2 - 3 - 1 - 3)) <= 2 * tolerance)
        // どの長さにも無い文字
        let unknown = Float(log(1 / (1000.0 + 8000)) - 5)
        #expect(abs(model.logProbability(of: "鬱", after: ["学"], startsSentence: false) - unknown) <= 0.0001)
    }

    @Test("共起の点は，組の表の値を足し，組が無ければ両側のまとまりの回数から出す．まとまりの表に無いまとまりの組は 0 点")
    func scoresRunPairs() throws {
        #expect(SearchLanguageModel.runs(in: "東京でラーメンを食べたがメは無い") == ["東京", "ラーメン", "食", "無"])
        let runs = try FingerprintTable(data: Writer.data(kind: 3, values: [Writer.key("東京"): log(100), Writer.key("ラーメン"): log(50), Writer.key("食"): log(200)],
                                                         base: 0, total: 1000))
        let pairs = try FingerprintTable(data: Writer.data(kind: 2, values: [Writer.pairKey("東京", "ラーメン"): 1.5], base: -3, step: 6.0 / 255, total: 1000))
        let model = try SearchLanguageModel(sequences: sequences(["学": -1]), pairs: pairs, runs: runs)
        #expect(abs(model.pairScore(of: "東京のラーメン") - 1.5) <= 0.02)
        let apart = Float(max(-DefaultSettings.pairScoreLimit, log(0.5 / (50.0 * 200 / 1000 + 0.5))))
        #expect(abs(model.pairScore(of: "ラーメンを食べる") - apart) <= 0.2)
        #expect(model.pairScore(of: "東京の鬱") == 0)
        #expect(model.pairScore(of: "東京に行く") == 0)
        #expect(try SearchLanguageModel(sequences: sequences(["学": -1])).pairScore(of: "東京のラーメン") == 0)
    }

    @Test("読みの文脈の点は，前後の読みの特徴が合う表記を高くする．表に無い読みは 0 点，表に無い表記は読みの点だけ")
    func scoresReadingContext() throws {
        func key(_ parts: String...) -> UInt64 { Writer.key(parts.joined(separator: "\t")) }
        let values: [UInt64: Double] = [
            key("R", "カミ"): -5, key("P", "カミ", "紙"): -1, key("A", "カミ", "紙"): -2, key("P", "カミ", "髪"): -1.5, key("A", "カミ", "髪"): -2.5,
            key("F", "カミ", "r1ヲ"): 0, key("F", "カミ", "r2ヲキ"): 0, key("X", "カミ", "髪", "r2ヲキ"): 2,
        ]
        let table = try FingerprintTable(data: Writer.data(kind: 4, values: values, base: -6, step: 9.0 / 255, fingerprintBits: 24))
        let model = try SearchLanguageModel(sequences: sequences(["学": -1]), readingContext: table)
        let reading = Array("かみをきる")
        let tolerance = Float(4 * 9.0 / 255)
        // 髪: 特徴「をき」は表にあり +2，「を」は読みにはあるがこの表記とは出ていないので −2.5．紙: どちらも −2
        let hair = Float(DefaultSettings.readingContextWeight * (2 - 2.5) + DefaultSettings.readingPriorWeight * -1.5)
        let paper = Float(DefaultSettings.readingContextWeight * (-2 - 2) + DefaultSettings.readingPriorWeight * -1)
        #expect(abs(model.readingScore(of: "髪", reading: reading, range: 0..<2) - hair) <= tolerance)
        #expect(abs(model.readingScore(of: "紙", reading: reading, range: 0..<2) - paper) <= tolerance)
        #expect(abs(model.readingScore(of: "神", reading: reading, range: 0..<2) - Float(DefaultSettings.readingPriorWeight * -5)) <= tolerance)
        #expect(model.readingScore(of: "切る", reading: reading, range: 3..<5) == 0)
        #expect(model.readingScore(of: "髪", reading: reading, range: 4..<9) == 0)
        #expect(try SearchLanguageModel(sequences: sequences(["学": -1])).readingScore(of: "髪", reading: reading, range: 0..<2) == 0)
    }
}
