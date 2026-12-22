import Foundation
@testable import HajimeEngine
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// 辞書の語を読みの前方一致で引く索引(ReadingIndex)．辞書のファイル(loudstxt3)と同じ形の小さなデータで確かめる
@Suite("読みの前方一致の索引")
struct ReadingIndexTests {
    /// loudstxt3 の区画 1 つ(同じ読みの語 1 つ以上)
    private static func section(_ reading: String, _ words: [(word: String, value: Float)], rightID: UInt16 = 101) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt16(words.count))
        for entry in words {
            append(UInt16(100))
            append(rightID)
            append(UInt16(102))
            append(entry.value.bitPattern)
        }
        data.append(Data(([reading] + words.map(\.word)).joined(separator: "\t").utf8))
        return data
    }

    /// 区画をまとめた loudstxt3 のファイル
    private static func file(_ sections: [Data]) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt16(sections.count))
        var offset = 2 + sections.count * 4
        for section in sections {
            append(UInt32(offset))
            offset += section.count
        }
        sections.forEach { data.append($0) }
        return data
    }

    private static let limits = ReadingIndex.Limits(minimumReading: 4, maximumReading: 20, minimumValue: -14)

    private static func index(_ sections: [Data], limits: ReadingIndex.Limits = limits) -> ReadingIndex {
        var part = ReadingIndex.Part()
        file(sections).withUnsafeBytes { part.append($0, limits: limits) }
        return ReadingIndex.merged([part])
    }

    private static let sample: [Data] = [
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

    @Test("語として言い切れない活用の形(未然形など)の語は入れない")
    func skipsUnusableConjugations() throws {
        let unusable: UInt16 = 372 // 未然形の品詞(azooKey の判定で予測の終わりになれない)
        try #require(!DicdataStore.isUsableForPrediction(rightID: Int(unusable)))
        let index = Self.index([Self.section("タベナイデ", [("食べないで", -8)], rightID: unusable), Self.section("タベモノ", [("食べ物", -8)])])
        #expect(index.matches(prefix: "タベ", limit: 10, lengthPenalty: 0, minimumScore: -.infinity).map(\.word) == ["食べ物"])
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

    @Test("壊れたファイルは語を足さない")
    func ignoresBrokenData() {
        var part = ReadingIndex.Part()
        Data([0x05, 0x00, 0x01]).withUnsafeBytes { part.append($0, limits: Self.limits) }
        Data().withUnsafeBytes { part.append($0, limits: Self.limits) }
        #expect(ReadingIndex.merged([part]).count == 0)
    }

    @Test("読みの字数は，どの読みでも String の count と同じ")
    func characterCountMatchesString() {
        let readings = [
            "あ", "かたかな", "カタカナゴ", "ーあー", "ぁぃぅぇぉ", "ゔ", "abc xyz", "ABC123", "あいうABCｱｲｳ", "ガ", "が", "か\u{3099}", "カ\u{3099}",
            "ゝゞ", "・あ", "漢字", "あ漢字い", "😀あ", "e\u{301}", "\r\n", "あ\u{200D}い", "",
        ]
        for reading in readings {
            let counted = Array(reading.utf8).withUnsafeBufferPointer { ReadingIndex.Part.characterCount(of: $0) }
            #expect(counted == reading.count)
        }
        // 壊れた UTF-8 は，String に直したときの字数と同じにする
        let broken: [[UInt8]] = [[0xe3], [0xe3, 0x81], [0xe3, 0x81, 0x42], [0xff, 0x41], [0xe3, 0x81, 0x82, 0xe3, 0x81]]
        for bytes in broken {
            let counted = bytes.withUnsafeBufferPointer { ReadingIndex.Part.characterCount(of: $0) }
            #expect(counted == String(decoding: bytes, as: UTF8.self).count)
        }
    }
}
