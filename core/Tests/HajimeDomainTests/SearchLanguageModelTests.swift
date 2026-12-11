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

    private func tableData(_ counts: [String: UInt32], total: UInt64, bucketCount: UInt64 = 3) -> Data {
        let entries = counts.map { (fnv($0.key.utf8), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data("HJVT2".utf8 + [0, 0, 0])
        append(UInt64(entries.count), to: &data)
        append(total, to: &data)
        append(bucketCount, to: &data)
        for bucket in 0...bucketCount {
            append(UInt32(entries.count { $0.0.multipliedFullWidth(by: bucketCount).high < bucket }), to: &data)
        }
        for entry in entries {
            append(entry.0, to: &data)
            append(entry.1, to: &data)
        }
        return data
    }

    private func pairData(runs: [String: UInt32], pairs: [[String]: UInt32], lines: UInt64) -> Data {
        let runEntries = runs.map { (RunPairTable.runKey($0.key), $0.value) }.sorted { $0.0 < $1.0 }
        let pairEntries = pairs.map { (RunPairTable.pairKey(RunPairTable.runKey($0.key[0]), RunPairTable.runKey($0.key[1])), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data("HJPT2".utf8 + [0, 0, 0])
        append(lines, to: &data)
        append(UInt64(runEntries.count), to: &data)
        append(UInt64(pairEntries.count), to: &data)
        for entries in [runEntries, pairEntries] {
            for entry in entries { append(entry.0, to: &data) }
            for entry in entries { append(entry.1, to: &data) }
        }
        return data
    }

    @Test("可変長の表は，いちばん長い並びの回数の比を使い，無ければ短い並びに下げて点を引く")
    func usesLongestSequence() throws {
        for bucketCount: UInt64 in [1, 3, 16] {
            let table = try VariableNGramTable(data: tableData(["学": 100, "校": 50, "学校": 40], total: 1000, bucketCount: bucketCount))
            #expect(abs(table.logProbability(of: "校", after: ["学"], startsSentence: false) - Float(log(40.0 / 100.0) + 4 * log(DefaultSettings.searchTableBackoff))) < 0.0001)
        }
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
        #expect(throws: VariableNGramTable.FormatError.invalid) { _ = try VariableNGramTable(data: tableData(["学": 1], total: 10, bucketCount: 0)) }
        #expect(throws: RunPairTable.FormatError.invalid) { _ = try RunPairTable(data: tableData(["学": 1], total: 10)) }
        var cut = pairData(runs: ["東京": 1], pairs: [:], lines: 10)
        cut.removeLast()
        #expect(throws: RunPairTable.FormatError.invalid) { _ = try RunPairTable(data: cut) }
        #expect(throws: RunPairTable.FormatError.invalid) { _ = try RunPairTable(data: pairData(runs: ["東京": 1], pairs: [:], lines: 0)) }
    }

    @Test("共起の表は，漢字のまとまりと 2 字以上のカタカナのまとまりの組に，一緒に出る回数が多いほど高い点を付ける")
    func scoresRunPairs() throws {
        #expect(RunPairTable.runs(in: "東京でラーメンを食べたがメは無い") == ["東京", "ラーメン", "食", "無"])
        // 表を作る道具(fullcount.c)の pairkey(1, 2) と同じ値
        #expect(RunPairTable.pairKey(1, 2) == 0x42c2_d771_c784_9bd8)
        let pairs = try RunPairTable(data: pairData(runs: ["東京": 100, "ラーメン": 50, "食": 200], pairs: [["東京", "ラーメン"]: 20], lines: 1000))
        let together = Float(log((20 + 0.5) / (100.0 * 50 / 1000 + 0.5)))
        #expect(abs(pairs.score(of: "東京のラーメン") - together) < 0.0001)
        // 表に無い組は 0 回として扱う．点は下限で止める
        let apart = Float(max(-DefaultSettings.pairScoreLimit, log(0.5 / (50.0 * 200 / 1000 + 0.5))))
        #expect(abs(pairs.score(of: "ラーメンを食べる") - apart) < 0.0001)
        let both = Float(max(-DefaultSettings.pairScoreLimit, log(0.5 / (100.0 * 200 / 1000 + 0.5))))
        #expect(abs(pairs.score(of: "東京でラーメンを食べた") - (together + apart + both)) < 0.0001)
        // 表に無いまとまりとの組は 0 点．まとまりが 1 つ以下の文も 0 点
        #expect(pairs.score(of: "東京の鬱") == 0)
        #expect(pairs.score(of: "東京に行く") == 0)
        #expect(pairs.score(of: "ひらがなだけ") == 0)
    }
}
