import Foundation
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 辞書の語を読みの前方一致で引く索引(ReadingIndex)．辞書から集めた語の形(Part)の小さなデータで確かめる
@Suite("読みの前方一致の索引")
struct ReadingIndexTests {
    /// 同じ読みの語 1 つ以上．表記が空の語は読みと同じ
    private struct Section {
        var reading: String
        var words: [(word: String, value: Float)]
    }

    private static func section(_ reading: String, _ words: [(word: String, value: Float)]) -> Section {
        Section(reading: reading, words: words)
    }

    private static let limits = ReadingIndex.Limits(minimumReading: 4, maximumReading: 20, minimumValue: -14)

    /// 辞書から作るとき(ReadingIndex.build)と同じく，読みの長さと値で絞った語を集めて 1 本にまとめる
    private static func index(_ sections: [Section], limits: ReadingIndex.Limits = limits) -> ReadingIndex {
        var part = ReadingIndex.Part()
        for section in sections {
            let readingCount = section.reading.count
            guard readingCount >= limits.minimumReading, readingCount <= limits.maximumReading else { continue }
            let readingBytes = Array(section.reading.utf8)
            for entry in section.words where entry.value >= limits.minimumValue {
                let wordBytes = Array((entry.word.isEmpty ? section.reading : entry.word).utf8)
                part.slots.append(ReadingIndex.Slot(start: UInt32(part.blob.count), readingBytes: UInt16(readingBytes.count), wordBytes: UInt16(wordBytes.count),
                                                    readingCount: UInt8(readingCount), value: entry.value, leftID: 100, rightID: 101, middleID: 102))
                part.blob.append(contentsOf: readingBytes)
                part.blob.append(contentsOf: wordBytes)
            }
        }
        return ReadingIndex.merged([part], limits: limits)
    }

    private static let sample: [Section] = [
        section("シュンカシュウトウ", [("春夏秋冬", -12.6)]),
        section("シュンカ", [("春夏", -11), ("瞬化", -13.5)]),
        section("シュンカン", [("瞬間", -6)]),
        section("シュンカシュウ", [("春夏集", -13.9)]),
        section("シュン", [("旬", -8)]),
        section("シュンカショウ", [("春夏賞", -15)]),
    ]

    @Test("読みの前方一致で，打った読みより長い読みの語だけを，順位の点の高い順に返す")
    func matchesPrefix() {
        let index = Self.index(Self.sample)
        let matches = index.matches(prefix: "シュンカ", limit: 10, lengthPenalty: 1, minimumScore: -.infinity)
        // 打った読みと同じ読みの語(春夏・瞬化)は予測でなく変換なので返さない．値の低すぎる語(春夏賞 -15)は索引に入れない
        #expect(matches.map(\.word) == ["瞬間", "春夏集", "春夏秋冬"])
    }

    @Test("索引に入れる語は，読みの長さと値で絞る")
    func appliesLimits() {
        let index = Self.index(Self.sample)
        #expect(index.count == 5)
        // 読みが 4 文字未満(シュン)・値が下限未満(春夏賞)の語は入らない
        #expect(index.matches(prefix: "シュ", limit: 10, lengthPenalty: 0, minimumScore: -.infinity).contains { $0.word == "旬" } == false)
        #expect(index.matches(prefix: "シュンカショ", limit: 10, lengthPenalty: 0, minimumScore: -.infinity).isEmpty)
    }

    @Test("順位の点の下限と件数の上限を守る")
    func respectsScoreAndCount() {
        let index = Self.index(Self.sample)
        let strict = index.matches(prefix: "シュンカ", limit: 10, lengthPenalty: 1, minimumScore: -8)
        #expect(strict.map(\.word) == ["瞬間"])
        #expect(index.matches(prefix: "シュンカ", limit: 1, lengthPenalty: 1, minimumScore: -.infinity).map(\.word) == ["瞬間"])
        #expect(index.matches(prefix: "シュンカ", limit: 0, lengthPenalty: 1, minimumScore: -.infinity).isEmpty)
        #expect(index.matches(prefix: "", limit: 5, lengthPenalty: 1, minimumScore: -.infinity).isEmpty)
    }

    @Test("同じ読みと表記の語は，値の高いほうだけ残す．表記が空の語は読みと同じ")
    func mergesDuplicates() {
        let index = Self.index([Self.section("カタカナゴ", [("", -9), ("", -7), ("片仮名語", -10)])])
        let matches = index.matches(prefix: "カタカ", limit: 10, lengthPenalty: 0, minimumScore: -.infinity)
        #expect(matches.map(\.word) == ["カタカナゴ", "片仮名語"])
        #expect(matches.first?.value == -7)
        #expect(matches.first?.leftID == 100 && matches.first?.rightID == 101 && matches.first?.middleID == 102)
    }

    private static func results(_ index: ReadingIndex) -> [[ReadingIndex.Match]] {
        ["シュ", "シュン", "シュンカ", "シュンカシ", "タベ", ""].map { index.matches(prefix: $0, limit: 10, lengthPenalty: 1, minimumScore: -.infinity) }
    }

    @Test("ファイルに書いて読み直しても，作った索引と同じ語を同じ順に返す．条件が違うか，壊れたものは使わない")
    func readsWrittenData() throws {
        let index = Self.index(Self.sample)
        let read = try #require(ReadingIndex(data: index.data, limits: Self.limits))
        #expect(read.count == index.count && read.data == index.data)
        #expect(Self.results(read) == Self.results(index))
        #expect(ReadingIndex(data: index.data, limits: .init(minimumReading: 4, maximumReading: 20, minimumValue: -13)) == nil)
        #expect(ReadingIndex(data: Data(), limits: Self.limits) == nil)
        #expect(ReadingIndex(data: index.data.dropLast(), limits: Self.limits) == nil)
        // 形の版・語の数・最初の語の位置(見出しの 28 バイトのあと)を，それぞれ範囲の外の値にする
        for offset in [4, 20, 28] {
            var broken = index.data
            broken.replaceSubrange(offset..<offset + 4, with: [0xff, 0xff, 0xff, 0x7f])
            #expect(ReadingIndex(data: broken, limits: Self.limits) == nil)
        }
    }
}
