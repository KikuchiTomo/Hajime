import Foundation
import HajimeEngine
import HajimeTestSupport
import Testing
@testable import HajimeDomain

/// 1 語だけの入力の再ランキングを，本物の変換器(Zenzai なし)で確かめる
@Suite("1 語だけの入力の再ランキング(本物のエンジン)")
@MainActor
struct SingleWordRescoringTests {
    /// 並びと点から，言語モデルを作る．データに無い並びには，どの文字にも同じ点が付く(字の少ない候補ほど点が高くなる)．
    /// 1 字あたりの点は，同梱の言語モデルで 1 語だけの入力に付く点(1 字に -6 前後)に近い値にしてある
    private func languageModel(_ entries: [String: Float] = [:]) throws -> CharacterNGramModel {
        // データは 1 項目以上を持つ．変換の候補に出ない並びを 1 つ入れておく
        let all = entries.merging(["$$$": -2]) { first, _ in first }
        let pairs = all.map { (CharacterNGramModel.hash(Array($0.key.unicodeScalars)[...]), $0.value) }.sorted { $0.0 < $1.0 }
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(UInt32(3).littleEndian)
        append(UInt32(pairs.count).littleEndian)
        append(Float(-6).bitPattern.littleEndian)
        append(Float(-0.5).bitPattern.littleEndian)
        for pair in pairs { append(pair.0.littleEndian) }
        for pair in pairs { append(pair.1.bitPattern.littleEndian) }
        return try CharacterNGramModel(data: data)
    }

    private func candidates(for reading: String, languageModel: CharacterNGramModel?) throws -> [String] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-single-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "single", languageModel: languageModel)
        return engine.makeSession().candidates(for: reading).map(\.text)
    }

    @Test("1 語だけの入力では，字の少ない候補(送り仮名の無い漢字)が言語モデルの点で 1 番目にならない",
          arguments: [("つくる", "作る"), ("あそぶ", "遊ぶ"), ("はいる", "入る")])
    func keepsDictionaryOrderForSingleWord(reading: String, expected: String) throws {
        // 言語モデルなしの 1 番目は，辞書でいちばん出やすい語
        #expect(try candidates(for: reading, languageModel: nil).first == expected)
        // どの文字にも同じ点が付くデータでは，字の少ない候補(作，遊，入)の点がいちばん高い．それでも 1 番目は変わらない
        #expect(try candidates(for: reading, languageModel: languageModel()).first == expected)
    }

    @Test("1 語だけの入力では，すぐあとで句が終わりやすい候補(言い切りの形)を選ぶ",
          arguments: [("まなぶ", "学ぶ", "ぶ。"), ("のぼる", "登る", "る。")])
    func prefersPhraseEnd(reading: String, expected: String, ending: String) throws {
        // どの文字にも同じ点が付くデータでは，重みを下げても字の少ない候補が 1 番目になる
        #expect(try candidates(for: reading, languageModel: languageModel()).first != expected)
        // 言い切りの形のあとに句点が来やすいデータでは，言い切りの形が 1 番目になる
        #expect(try candidates(for: reading, languageModel: languageModel([ending: -0.5])).first == expected)
    }

    @Test("2 語以上の候補が 1 番目になる入力は，これまでどおり言語モデルの点で並べる")
    func rescoresSentence() throws {
        let reading = "きかんのこうぞう"
        let plain = try candidates(for: reading, languageModel: nil)
        // 言語モデルなしでは 1 番目でない候補を 1 つ選び，その文字の並びだけに高い点を付ける
        let target = try #require(plain.dropFirst().first { $0 != reading && $0.count >= 4 })
        var entries: [String: Float] = [:]
        let characters = ["^", "^"] + target.map(String.init)
        for index in 2..<characters.count {
            entries[characters[(index - 2)...index].joined()] = -0.1
        }
        #expect(try candidates(for: reading, languageModel: languageModel(entries)).first == target)
    }
}
