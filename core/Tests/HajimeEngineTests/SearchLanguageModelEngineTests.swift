import Foundation
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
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

    /// 文の終わりの 1 項目だけを持つ同梱の形のデータ(どの文字にも同じ点が付く)．common に渡した文字には高い点を付ける
    private func flatLanguageModel(common: String = "") throws -> CharacterNGramModel {
        let values = [("$", Float(-2))] + Set(common).map { (String($0), Float(0)) }
        let entries = values.map { (key: fnv([1] + Array($0.0.utf8)), value: $0.1) }.sorted { $0.key < $1.key }
        var data = Data("HJLM1".utf8 + [0, 0, 0])
        append(UInt32(3), to: &data)
        append(UInt32(entries.count), to: &data)
        append(Float(-12).bitPattern, to: &data)
        append(Float(-1).bitPattern, to: &data)
        for entry in entries { append(entry.key, to: &data) }
        for entry in entries { append(entry.value.bitPattern, to: &data) }
        return try CharacterNGramModel(data: data)
    }

    private func candidates(for reading: String, searchModel: SearchLanguageModel?, common: String = "") throws -> [String] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "search", languageModel: flatLanguageModel(common: common),
                                                searchModel: searchModel)
        return engine.makeSession().candidates(for: reading).map(\.text)
    }

    @Test("データを渡すと，データでよく出る並びの候補が 1 番目になる．渡さなければ今までと同じ並びのまま")
    func prefersSequenceInTable() throws {
        let reading = "きかんのこうぞう"
        let plain = try candidates(for: reading, searchModel: nil)
        // 今は 1 番目でない候補を 1 つ選び，その文字の並びだけを持つデータを作る
        let target = try #require(plain.dropFirst().first { $0 != reading && $0.count >= 4 })
        var values: [UInt64: Double] = [:]
        let characters = ["^"] + target.map(String.init)
        for index in 1..<characters.count {
            values[FingerprintTableWriter.key(characters[index])] = -5
            values[FingerprintTableWriter.key(characters[index - 1] + characters[index])] = -0.1
        }
        let model = try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: values, total: 100_000)))
        let searched = try candidates(for: reading, searchModel: model)
        #expect(searched.first == target)
        #expect(try candidates(for: reading, searchModel: nil) == plain)
    }

    @Test("学習した重みを渡すと，上位の候補を重みで選び直す．選び直す前の点と同じ重みなら，渡さないときと同じ並びのまま")
    func ranksWithLearnedWeights() throws {
        let reading = "きかんのこうぞう"
        func model(dense: [Int: Float]?) throws -> SearchLanguageModel {
            try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: [FingerprintTableWriter.key("学"): -1])),
                                    pairs: try FingerprintTable(data: FingerprintTableWriter.data(kind: 2, values: [1: 0])),
                                    runs: try FingerprintTable(data: FingerprintTableWriter.data(kind: 3, values: [FingerprintTableWriter.key("無"): 1])),
                                    ranking: try dense.map { try SentenceRankingWeights(data: SentenceRankingTests.weights(dense: $0)) })
        }
        let plain = try candidates(for: reading, searchModel: model(dense: nil))
        #expect(try candidates(for: reading, searchModel: model(dense: [0: 1, 1: Float(DefaultSettings.pairWeight)])) == plain)
        // 探索の合計が低いほど高い点になる重み．上位の候補のうち，合計のいちばん低いものが 1 番目になる
        let ranked = try candidates(for: reading, searchModel: model(dense: [0: -1]))
        #expect(ranked.first != nil && ranked.first != plain.first)
    }

    @Test("文節を確定した直後の変換では，確定した文字に続く並びとして残りを採点する(Space で前の文節だけを確定して，残りを変換し直す流れ)")
    func continuesAfterCommittedClause() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let reading = "きしゃのきしゃ"
        let rest = "きしゃ"
        // 残りの読みの候補のうち，今は 1 番目でないものを選ぶ．データには「確定した文節の終わりの字 → その候補の最初の字」の並びだけを入れる
        let plain = try candidates(for: rest, searchModel: nil)
        let target = try #require(plain.dropFirst().first { $0 != rest && $0.count == 2 })
        var values: [UInt64: Double] = [:]
        for character in Set((plain.joined() + "の^").map(String.init)) { values[FingerprintTableWriter.key(character)] = -5 }
        values[FingerprintTableWriter.key("の" + String(target.prefix(1)))] = -0.1
        let model = try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: values, total: 100_000)))
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "search", languageModel: flatLanguageModel(), searchModel: model)
        var settings = Settings()
        settings.learning = .disabled
        engine.apply(settings)
        // 前に何も無ければ，データはこの候補を上げない
        #expect(engine.makeSession().candidates(for: rest).first?.text != target)
        // 全体を変換し，「の」で終わる前の文節だけを確定してから，残りを変換する
        let session = engine.makeSession()
        let head = try #require(session.candidates(for: reading).first { $0.readingCount == 4 && $0.text.hasSuffix("の") })
        session.didCommit(head)
        #expect(session.candidates(for: rest).first?.text == target)
        // 入力を取り消して(Esc)，新しい入力で同じ読みを変換すると，前の確定は続かない
        session.endComposition()
        #expect(session.candidates(for: rest).first?.text != target)
    }

    @Test("1 語だけの入力でかなが 1 番目になるとき，同じ読みの漢字の語のほうがよく書かれるなら漢字を 1 番目にする．かなのほうがよく書かれる語は替えない")
    func prefersKanjiForSingleWord() throws {
        func model(_ likelihoods: [String: Double], ruby: String) throws -> SearchLanguageModel {
            var values = [FingerprintTableWriter.key("R\t\(ruby)"): -8.0]
            for (word, likelihood) in likelihoods {
                values[FingerprintTableWriter.key("P\t\(ruby)\t\(word)")] = likelihood
                values[FingerprintTableWriter.key("A\t\(ruby)\t\(word)")] = -1
            }
            return try SearchLanguageModel(sequences: try FingerprintTable(data: FingerprintTableWriter.data(kind: 1, values: [FingerprintTableWriter.key("無"): -1])),
                                           readingContext: try FingerprintTable(data: FingerprintTableWriter.data(kind: 4, values: values)))
        }
        // かなの文字に高い点を付けて，かなが 1 番目になるようにする．かなの語と漢字の語の品詞が違う読みは替えないので，同じ品詞の読みが 1 つはあることを確かめる
        let words = [("まつ", "マツ", "待つ"), ("うつ", "ウツ", "打つ"), ("しかる", "シカル", "叱る"), ("つらい", "ツライ", "辛い"),
                     ("なく", "ナク", "泣く"), ("ひかる", "ヒカル", "光る"), ("たす", "タス", "足す"), ("あと", "アト", "後"), ("ほか", "ホカ", "他")]
        var changed: [String] = []
        for (reading, ruby, kanji) in words {
            let kept = try candidates(for: reading, searchModel: model([reading: -1, kanji: -2], ruby: ruby), common: reading)
            let preferred = try candidates(for: reading, searchModel: model([reading: -2, kanji: -1], ruby: ruby), common: reading)
            guard kept.first == reading, preferred != kept else { continue }
            #expect(preferred.prefix(2) == [kanji, reading])
            changed.append(reading)
        }
        #expect(!changed.isEmpty)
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
