import Foundation
@testable import HajimeDomain
import Testing

@Suite("探索の中で使う言語モデルの表")
struct SearchLanguageModelTests {
    private func fnv(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return hash
    }

    private func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private func tableData(_ counts: [String: UInt32], total: UInt64) -> Data {
        let entries = counts.map { (fnv($0.key.utf8), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data("HJVT1".utf8 + [0, 0, 0])
        append(UInt64(entries.count), to: &data)
        append(total, to: &data)
        for entry in entries { append(entry.0, to: &data) }
        for entry in entries { append(entry.1, to: &data) }
        return data
    }

    private func pairData(_ scores: [String: Float]) -> Data {
        let entries = scores.map { (fnv($0.key.utf8), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data("HJPT1".utf8 + [0, 0, 0])
        append(UInt64(entries.count), to: &data)
        for entry in entries { append(entry.0, to: &data) }
        for entry in entries { append(entry.1.bitPattern, to: &data) }
        return data
    }

    @Test("可変長の表は，いちばん長い並びの回数の比を使い，無ければ短い並びに下げて点を引く")
    func usesLongestSequence() throws {
        let table = try VariableNGramTable(data: tableData(["学": 100, "校": 50, "学校": 40, "^": 10, "^学": 5, "$": 20, "校$": 2], total: 1000))
        let backoff = Float(log(DefaultSettings.searchTableBackoff))
        let order = Float(DefaultSettings.searchTableOrder)
        // 「学」のあとの「校」: 2 字の並び 40 / 100
        let second = table.logProbability(of: "校", after: ["学"], startsSentence: false)
        #expect(abs(second - (Float(log(40.0 / 100.0)) + (order - 2) * backoff)) < 0.0001)
        // 文の始まりの「学」: 「^学」5 / 「^」10
        let first = table.logProbability(of: "学", after: [], startsSentence: true)
        #expect(abs(first - (Float(log(5.0 / 10.0)) + (order - 2) * backoff)) < 0.0001)
        // 文の途中の「学」: 1 字の回数 100 / 全体の字数 1000
        let middle = table.logProbability(of: "学", after: [], startsSentence: false)
        #expect(abs(middle - (Float(log(100.0 / 1000.0)) + (order - 1) * backoff)) < 0.0001)
        // 文の終わり
        let end = table.logProbability(of: nil, after: ["校"], startsSentence: false)
        #expect(abs(end - (Float(log(2.0 / 50.0)) + (order - 2) * backoff)) < 0.0001)
        // 語の中の文字ごとの点の合計
        let word = table.logProbability(of: "学校", after: [], startsSentence: true)
        #expect(abs(word - (first + (Float(log(40.0 / 100.0)) + (order - 2) * backoff))) < 0.0001)
    }

    @Test("可変長の表は，3 字以上の並びを回数が少なければ使わず，どこにも無い文字に決まった点を付ける")
    func skipsRareLongSequence() throws {
        let table = try VariableNGramTable(data: tableData(["遅": 30, "れ": 60, "る": 80, "遅れ": 20, "れる": 40, "遅れる": 2], total: 1000))
        let backoff = Float(log(DefaultSettings.searchTableBackoff))
        let order = Float(DefaultSettings.searchTableOrder)
        let value = table.logProbability(of: "る", after: ["遅", "れ"], startsSentence: false)
        #expect(abs(value - (Float(log(40.0 / 60.0)) + (order - 2) * backoff)) < 0.0001)
        let unknown = table.logProbability(of: "鬱", after: ["遅"], startsSentence: false)
        #expect(abs(unknown - (Float(log(1 / (1000 + DefaultSettings.searchTableVocabulary))) + order * backoff)) < 0.0001)
    }

    @Test("表の形が違えば読まない")
    func rejectsInvalid() {
        #expect(throws: VariableNGramTable.FormatError.invalid) { _ = try VariableNGramTable(data: Data("HJVT1".utf8)) }
        var short = tableData(["学": 1], total: 10)
        short.removeLast()
        #expect(throws: VariableNGramTable.FormatError.invalid) { _ = try VariableNGramTable(data: short) }
        #expect(throws: VariableNGramTable.FormatError.invalid) { _ = try VariableNGramTable(data: tableData(["学": 1], total: 0)) }
        #expect(throws: RunPairTable.FormatError.invalid) { _ = try RunPairTable(data: tableData(["学": 1], total: 10)) }
    }

    @Test("共起の表は，漢字のまとまりと 2 字以上のカタカナのまとまりの組の点を足す")
    func scoresRunPairs() throws {
        #expect(RunPairTable.runs(in: "東京でラーメンを食べたがメは無い") == ["東京", "ラーメン", "食", "無"])
        let pairs = try RunPairTable(data: pairData(["東京\tラーメン": 1.5, "ラーメン\t食": 2, "食\t東京": -3]))
        #expect(pairs.score(of: "東京でラーメンを食べた") == 3.5)
        #expect(pairs.score(of: "東京に行く") == 0)
        #expect(pairs.score(of: "ひらがなだけ") == 0)
    }
}
