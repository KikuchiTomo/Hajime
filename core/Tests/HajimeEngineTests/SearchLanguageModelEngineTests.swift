import Foundation
import HajimeDomain
import HajimeEngine
import KanaKanjiConverterModule
import Testing

/// 探索の中で言語モデルの点を足す変換(試作)を，本物の変換器(Zenzai なし)で確かめる
@Suite("探索の中で言語モデルの点を足す変換(本物のエンジン)")
@MainActor
struct SearchLanguageModelEngineTests {
    private func fnv(_ bytes: some Sequence<UInt8>, from start: UInt64 = 0xcbf2_9ce4_8422_2325) -> UInt64 {
        var hash = start
        for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return hash
    }

    private func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    /// 文の終わりの 1 項目だけを持つ同梱の形の表(どの文字にも同じ点が付く)
    private func flatLanguageModel() throws -> CharacterNGramModel {
        var data = Data("HJLM1".utf8 + [0, 0, 0])
        append(UInt32(3), to: &data)
        append(UInt32(1), to: &data)
        append(Float(-12).bitPattern, to: &data)
        append(Float(-1).bitPattern, to: &data)
        append(fnv([1] + Array("$".utf8)), to: &data)
        append(Float(-2).bitPattern, to: &data)
        return try CharacterNGramModel(data: data)
    }

    private func table(_ counts: [String: UInt32], total: UInt64) throws -> VariableNGramTable {
        let entries = counts.map { (fnv($0.key.utf8), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data("HJVT2".utf8 + [0, 0, 0])
        append(UInt64(entries.count), to: &data)
        append(total, to: &data)
        append(UInt64(1), to: &data)
        append(UInt32(0), to: &data)
        append(UInt32(entries.count), to: &data)
        for entry in entries {
            append(entry.0, to: &data)
            append(entry.1, to: &data)
        }
        return try VariableNGramTable(data: data)
    }

    private func candidates(for reading: String, searchModel: SearchLanguageModel?) throws -> [String] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "search", languageModel: flatLanguageModel(),
                                                searchModel: searchModel)
        return engine.makeSession().candidates(for: reading).map(\.text)
    }

    @Test("表を渡すと，表でよく出る並びの候補が 1 番目になる．渡さなければ今までと同じ並びのまま")
    func prefersSequenceInTable() throws {
        let reading = "きかんのこうぞう"
        let plain = try candidates(for: reading, searchModel: nil)
        // 今は 1 番目でない候補を 1 つ選び，その文字の並びだけを持つ表を作る
        let target = try #require(plain.dropFirst().first { $0 != reading && $0.count >= 4 })
        var counts: [String: UInt32] = ["^": 1000]
        let characters = ["^"] + target.map(String.init)
        for index in 1..<characters.count {
            counts[characters[index]] = 1000
            counts[characters[index - 1] + characters[index]] = 900
        }
        let model = SearchLanguageModel(table: try table(counts, total: 100_000))
        let searched = try candidates(for: reading, searchModel: model)
        #expect(searched.first == target)
        #expect(try candidates(for: reading, searchModel: nil) == plain)
    }

    @Test("経路の終わりの文字は，語の区切りに関係なく新しい方から 6 字まで残る")
    func keepsTrailingCharacters() {
        typealias History = ConvertRequestOptions.PathHistory
        let split = History().appending("我輩").appending("は").appending("猫である")
        let joined = History().appending("我輩は猫").appending("である")
        #expect(split == joined)
        #expect(split != History().appending("我輩は犬である"))
        #expect(String(String.UnicodeScalarView(split.suffix(History.capacity))) == "輩は猫である")
        #expect(split.count == History.capacity)
        // 文頭からの文字が入りきっているあいだは，入っている数が capacity より少ない
        let short = History().appending("我輩").appending("は")
        #expect(short.count == 3)
        #expect(short.suffix(2) == ["輩", "は"])
        #expect(short.scalar(fromEnd: 0) == "は")
        #expect(short.scalar(fromEnd: 3) == nil)
        #expect(History().count == 0)
        // 補助面の文字(21 ビットに収まる上限まで)も崩れない
        let wide = History().appending("𠮟る\u{10FFFF}")
        #expect(wide.suffix(3) == ["𠮟", "る", "\u{10FFFF}"])
    }
}
