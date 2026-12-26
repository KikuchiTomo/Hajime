import Foundation
import Testing
@testable import HajimeConverter

/// 試験用の小さな HJCD を作る(research/engine/build_hjcd.py と同じ形)
private func makeDictionary(_ words: [(reading: String, surface: String, left: Int, right: Int, cost: Float)], classes: Int,
                            connection: (Int, Int) -> Float) -> Data {
    let grouped = Dictionary(grouping: words, by: \.reading)
    let readings = grouped.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
    var readingStarts: [UInt32] = [0]
    var readingChars: [UInt16] = []
    var entryStarts: [UInt32] = [0]
    var entries = Data()
    var surfaces = Data()
    var count: UInt32 = 0
    func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    for reading in readings {
        readingChars += Array(reading.utf16)
        readingStarts.append(UInt32(readingChars.count))
        for word in grouped[reading, default: []].sorted(by: { $0.cost < $1.cost }) {
            let bytes = Data(word.surface.utf8)
            append(UInt16(word.left), to: &entries)
            append(UInt16(word.right), to: &entries)
            append(UInt16(0), to: &entries)
            append(UInt16(bytes.count), to: &entries)
            append(word.cost.bitPattern, to: &entries)
            append(UInt32(surfaces.count), to: &entries)
            surfaces.append(bytes)
            count += 1
        }
        entryStarts.append(count)
    }
    func pad(_ data: inout Data) { while data.count % 4 != 0 { data.append(0) } }
    var file = Data("HJCD0001".utf8)
    let maximum = readings.map(\.utf16.count).max() ?? 0
    for value in [readings.count, Int(count), readingChars.count, surfaces.count, classes, 1, maximum, 0] { append(UInt32(value), to: &file) }
    for value in readingStarts { append(value, to: &file) }
    for value in readingChars { append(value, to: &file) }
    pad(&file)
    for value in entryStarts { append(value, to: &file) }
    file.append(entries)
    file.append(surfaces)
    pad(&file)
    for right in 0..<classes { for left in 0..<classes { append(connection(right, left).bitPattern, to: &file) } }
    append(Float(0).bitPattern, to: &file)
    return file
}

private let settings = LatticeConverter.Settings(beginClass: 0, endClass: 0, unknownClass: 1, unknownCost: 40)

@Suite("自作のかな漢字変換のエンジン")
struct LatticeConverterTests {
    @Test("辞書の読みのうち，入力の途中から始まってちょうど一致するものを短い順に引く")
    func prefixMatches() throws {
        let data = makeDictionary([("キ", "木", 1, 1, 5), ("キシャ", "記者", 1, 1, 5), ("キシャ", "汽車", 1, 1, 6), ("シャ", "車", 1, 1, 5)],
                                  classes: 2) { _, _ in 0 }
        let dictionary = try ConverterDictionary(data: data)
        let input = Array("キシャ".utf16)
        let matches = dictionary.withView { $0.prefixMatches(input, from: 0) }
        #expect(matches.map(\.length) == [1, 3])
        let surfaces = dictionary.withView { view in matches.flatMap { view.entries(ofReading: $0.reading).map { view.surface($0) } } }
        #expect(surfaces == ["木", "記者", "汽車"])
    }

    @Test("語のコストと接続のコストの和が最小の経路を選ぶ．ひらがなの読みもカタカナの辞書で引ける")
    func bestPath() throws {
        // 品詞 1 = 名詞，2 = 助詞．名詞 → 助詞 は安く，名詞 → 名詞 は高い
        let data = makeDictionary([("キシャ", "記者", 1, 1, 6), ("キ", "木", 1, 1, 3), ("シャ", "車", 1, 1, 3), ("ガ", "が", 2, 2, 1)],
                                  classes: 3) { right, left in right == 1 && left == 1 ? 10 : 0 }
        let converter = LatticeConverter(dictionary: try ConverterDictionary(data: data), settings: settings)
        let path = try #require(converter.bestPath(for: "きしゃが"))
        #expect(path.text == "記者が")
        #expect(path.words.map(\.range) == [0..<3, 3..<4])
    }

    @Test("辞書に無い字は，その字のままの未知語でつなぐ")
    func unknownCharacters() throws {
        let data = makeDictionary([("ガ", "が", 2, 2, 1)], classes: 3) { _, _ in 0 }
        let converter = LatticeConverter(dictionary: try ConverterDictionary(data: data), settings: settings)
        #expect(converter.bestPath(for: "ぬが")?.text == "ぬが")
        #expect(converter.bestPath(for: "") == nil)
    }

    @Test("形の合わないデータは読まない")
    func rejectsInvalidData() {
        #expect(throws: ConverterDictionary.LoadError.invalid) { try ConverterDictionary(data: Data("HJCD0002".utf8)) }
    }
}
