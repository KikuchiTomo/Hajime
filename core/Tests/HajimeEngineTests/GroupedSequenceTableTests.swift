import Foundation
@testable import HajimeDomain
import HajimeTestSupport
import Testing

@Suite("直前の 2 字ごとに集めた，文字の並びのデータ")
struct GroupedSequenceTableTests {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return FingerprintTable.mix(state)
        }
    }

    private static let letters = Array("^$学校は寒い𠮟a。").map(String.init)

    /// 短い並びから順に，最初の字を除いた並びと，最後の字を除いた並びがあるものだけを足す．「はい」のあとには 255 を超える並びを置く
    private static func values(using generator: inout Generator) -> [String: Double] {
        var values: [String: Double] = [:]
        for letter in letters { values[letter] = -Double(Int.random(in: 1...60, using: &generator)) / 8 }
        for _ in 2...5 {
            for sequence in values.keys.sorted() where sequence.unicodeScalars.count < 5 {
                for letter in letters where Int.random(in: 0..<10, using: &generator) < 4 && values[letter + sequence] == nil
                    && values[String((letter + sequence).unicodeScalars.dropLast())] != nil {
                    values[letter + sequence] = -Double(Int.random(in: 1...60, using: &generator)) / 8
                }
            }
        }
        return values
    }

    @Test("いちばん長い並びの点を，短くした分を足して返す．無い字なら nil")
    func matchesValues() throws {
        var generator = Generator(state: 7)
        let values = Self.values(using: &generator)
        let table = try GroupedSequenceTable(data: GroupedSequenceTableWriter.data(values))
        #expect(values.keys.contains { $0.unicodeScalars.count == 5 })
        for _ in 0..<20_000 {
            let window = (0..<Int.random(in: 1...5, using: &generator)).map { _ in
                Int.random(in: 0..<30, using: &generator) == 0 ? Unicode.Scalar("無") : Self.letters.randomElement(using: &generator)!.unicodeScalars.first!
            }
            let expected = (1...window.count).reversed().lazy.compactMap { length -> Double? in
                var text = String.UnicodeScalarView()
                text.append(contentsOf: window.suffix(length))
                return values[String(text)].map { $0 - Double(5 - length) }
            }.first
            let found = table.withBytes { raw in window.withUnsafeBufferPointer { table.term(ofLastIn: $0, in: raw) } }
            #expect(found == expected, "\(window)")
        }
    }

    @Test("ハッシュで散らした形と同じ点になる(SequenceTable はどちらの形も読む)")
    func bothFormats() throws {
        let values: [String: Double] = ["学": -4, "校": -5, "学校": -1, "^": -3, "^学": -2, "^学校": -0.5, "は": -2, "校は": -1.5, "学校は": -0.25]
        let grouped = try SearchLanguageModel(sequences: SequenceTable(data: GroupedSequenceTableWriter.data(values)))
        let hashed = try SearchLanguageModel(sequences: SequenceTable(data: FingerprintTableWriter.data(
            kind: 1, values: Dictionary(uniqueKeysWithValues: values.map { (FingerprintTableWriter.key($0.key), $0.value) }),
            base: -8, step: 1.0 / 32, total: 1000, vocabulary: 100, backoff: -1, fingerprintBits: 32)))
        for (word, history) in [("学校は", ""), ("校は", "学"), ("無", "学"), ("学", "無")] {
            for starts in [true, false] {
                let scalars = Array(history.unicodeScalars)
                let expected = hashed.logProbability(of: word, after: scalars, startsSentence: starts)
                #expect(abs(grouped.logProbability(of: word, after: scalars, startsSentence: starts) - expected) < 1e-4)
            }
        }
    }

    @Test("回数の決まりに合わない値を，別の並びの値とみなして捨てる．データにある並びは捨てない")
    func countLimits() throws {
        var generator = Generator(state: 3)
        // 次の字が前の字で偏る文から，1〜5 字の並びの回数を数える
        var text = [0], counts: [[Int]: Int] = [:]
        for _ in 0..<8_000 { text.append(min(Int.random(in: 0..<10, using: &generator), (text.last! * 5 + Int.random(in: 0..<4, using: &generator)) % 10)) }
        for length in 1...5 { for start in 0...(text.count - length) { counts[Array(text[start..<(start + length)]), default: 0] += 1 } }
        func string(_ numbers: [Int]) -> String { numbers.map { Self.letters[$0] }.joined() }
        var values: [String: Double?] = [:]
        // 文の終わりの並びは，続きが無いぶん回数が 1 多いだけなので，そのまま使う
        for (sequence, count) in counts where count >= 3 {
            values[string(sequence)] = log(Double(count) / Double(sequence.count == 1 ? text.count : counts[Array(sequence.dropLast())]!))
        }
        func misses(_ minimumCounts: [UInt8], fingerprintBits: Int) throws -> (wrong: Int, lost: Int) {
            let table = try GroupedSequenceTable(data: GroupedSequenceTableWriter.data(
                values, fingerprintBits: fingerprintBits, valueBits: 12, total: Double(text.count), minimumCounts: minimumCounts))
            var generator = Generator(state: 5), wrong = 0, lost = 0
            for _ in 0..<20_000 {
                let window = (0..<5).map { _ in Self.letters[Int.random(in: 0..<10, using: &generator)].unicodeScalars.first! }
                let expected = (1...5).last { length in values[String(String.UnicodeScalarView(window.suffix(length)))] != nil } ?? 0
                let found = table.withBytes { raw in window.withUnsafeBufferPointer { table.longest(in: $0, raw)?.length ?? 0 } }
                if found > expected { wrong += 1 } else if found < expected { lost += 1 }
            }
            return (wrong, lost)
        }
        // 拾い違いの無い長い指紋なら，どの並びも捨てない
        let exact = try misses([3, 3, 3], fingerprintBits: 32)
        #expect(exact.wrong == 0 && exact.lost == 0, "\(exact)")
        // 短い指紋では，拾い違いが減る(短い並びで拾い違えると，その回数で確かめる長い並びを捨てることがある)
        let plain = try misses([0, 0, 0], fingerprintBits: 4), checked = try misses([3, 3, 3], fingerprintBits: 4)
        #expect(checked.wrong < plain.wrong / 2, "\(plain) \(checked)")
        #expect(checked.lost < 20, "\(checked)")
    }

    @Test("文字の言語モデルも，この形で読む．文の頭を印で埋めた並びのように，続く並びだけがあって，その並び自体は無いものも引ける")
    func languageModel() throws {
        let values: [String: Double?] = ["^": nil, "学": -4, "校": -5, "^^": nil, "^学": -2, "学校": -1, "^^学": -1.5, "^学校": -0.5, "^^^学": -1.25, "^^学校": -0.25]
        let model = try CharacterNGramModel(data: GroupedSequenceTableWriter.data(values, valueBits: 12, order: 4, vocabulary: -10, backoff: -1))
        #expect(model.order == 4)
        #expect(model.logProbability(of: "学校", countsEnd: false) == -1.25 - 0.25)
        // 「校学」と「無」は並びが無いので，短くした分だけ下げる
        #expect(model.logProbability(of: "学", after: "校", countsEnd: false) == -4 - 3)
        #expect(model.logProbability(of: "無", after: "学", countsEnd: false) == -10 - 4)
        #expect(model.logProbability(of: "^", after: "学", countsEnd: false) == -10 - 4)
    }

    @Test("途中で切れたファイルや，大きさの合わないファイルは読まない．中身が壊れていても，範囲の外は読まない")
    func brokenData() throws {
        var generator = Generator(state: 11)
        let data = GroupedSequenceTableWriter.data(Self.values(using: &generator))
        for count in [0, 100, 160, data.count - 1] { #expect(throws: FingerprintTable.FormatError.invalid) { try GroupedSequenceTable(data: Data(data.prefix(count))) } }
        for _ in 0..<300 {
            var broken = data
            for _ in 0..<20 { broken[Int.random(in: 160 + 0x60000..<data.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator) }
            let table = try GroupedSequenceTable(data: broken)
            let window = (0..<5).map { _ in Self.letters.randomElement(using: &generator)!.unicodeScalars.first! }
            _ = table.withBytes { raw in window.withUnsafeBufferPointer { table.term(ofLastIn: $0, in: raw) } }
        }
    }
}
