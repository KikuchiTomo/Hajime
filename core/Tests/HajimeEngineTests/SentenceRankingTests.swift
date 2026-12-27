import Foundation
@testable import HajimeDomain
import HajimeTestSupport
import Testing

@Suite("文全体の候補を学習した重みで選び直す")
struct SentenceRankingTests {
    private typealias Writer = FingerprintTableWriter
    private typealias Word = SentenceRankingCandidate.Word
    private static let step: Float = 1.0 / 127
    /// 辞書 0.6.2 の品詞の番号での固有名詞と文の終わり(PartOfSpeechTable.azooKey の rankingClasses と同じ)
    private static let classes = SentenceRankingClasses(properNouns: [1288...1293], end: 1316)

    /// 重みのファイル．dense は密な重み(特徴の番号 → 値)，sparse は疎な重みの全部に入れる段の数
    static func weights(dense: [Int: Float], sparse: Int8 = 0, bits: UInt32 = 4) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt32(SentenceRankingWeights.denseCount))
        append(bits)
        append(step.bitPattern)
        // 1 組目(疎な重みを学習したときの密な重み)は使わない
        for _ in 0..<SentenceRankingWeights.denseCount { append(Float(9).bitPattern) }
        for index in 0..<SentenceRankingWeights.denseCount { append((dense[index] ?? 0).bitPattern) }
        data.append(contentsOf: [UInt8](repeating: UInt8(bitPattern: sparse), count: 1 << Int(bits)))
        return data
    }

    private func model(dense: [Int: Float], sparse: Int8 = 0, runs: [String: Double] = ["無": 1], pairs: [UInt64: Double] = [1: 0]) throws -> SearchLanguageModel {
        let runValues = Dictionary(uniqueKeysWithValues: runs.map { (Writer.key($0.key), $0.value) })
        return try SearchLanguageModel(sequences: try FingerprintTable(data: Writer.data(kind: 1, values: [Writer.key("学"): -1])),
                                       pairs: try FingerprintTable(data: Writer.data(kind: 2, values: pairs, base: -3, step: 6.0 / 255)),
                                       runs: try FingerprintTable(data: Writer.data(kind: 3, values: runValues, base: 0, step: 0.08)),
                                       ranking: try SentenceRankingWeights(data: Self.weights(dense: dense, sparse: sparse)))
    }

    /// 語の並び(表記と読みの字数)から候補を作る
    private func candidate(_ words: [(String, Int)], total: Float) -> SentenceRankingCandidate {
        var position = 0
        let list = words.map { word, count in
            defer { position += count }
            return Word(surface: word, range: position..<(position + count), leftClass: 1285, rightClass: 1285, value: -8)
        }
        return SentenceRankingCandidate(text: words.map(\.0).joined(), words: list, total: total, bundled: 0, table: 0, context: 0, prior: 0, connection: 0)
    }

    /// 2 つの値の差が limit より小さいか(#expect の中に abs を書くと，macOS のコンパイラーがどれを使うかを決められない)
    private func isClose(_ value: Double, _ expected: Double, within limit: Double) -> Bool {
        (value - expected).magnitude < limit
    }

    private func first(_ candidates: [SentenceRankingCandidate], reading: String, in model: SearchLanguageModel) throws -> String {
        let values = try #require(model.rankedValues(of: candidates, reading: reading, classes: Self.classes))
        let index = try #require(values.indices.max { values[$0] < values[$1] })
        return candidates[index].text
    }

    @Test("重みのファイルは，数と大きさが合うものだけを読む．密な重みは 2 組目を使う")
    func readsWeights() throws {
        let good = Self.weights(dense: [0: 0.5, 47: -2])
        let weights = try SentenceRankingWeights(data: good)
        #expect(weights.dense[0] == 0.5 && weights.dense[1] == 0 && weights.dense[47] == -2)
        #expect(throws: SentenceRankingWeights.FormatError.invalid) { _ = try SentenceRankingWeights(data: good.dropLast()) }
        #expect(throws: SentenceRankingWeights.FormatError.invalid) { _ = try SentenceRankingWeights(data: Data(good.prefix(11))) }
        var count = good
        count[0] = 47
        #expect(throws: SentenceRankingWeights.FormatError.invalid) { _ = try SentenceRankingWeights(data: count) }
        // 学習した重みは，共起のデータと一緒でなければ受け付けない
        let sequences = try FingerprintTable(data: Writer.data(kind: 1, values: [Writer.key("学"): -1]))
        #expect(throws: SearchLanguageModel.FormatError.wrongKind) { _ = try SearchLanguageModel(sequences: sequences, ranking: weights) }
    }

    @Test("重みが探索の合計と共起の点だけなら，選び直す前と同じ順のまま．点は選び直す前の点を高い順に割り当てる")
    func keepsOrderWithBaseWeights() throws {
        let model = try model(dense: [0: 1, 1: Float(DefaultSettings.pairWeight)])
        let candidates = [candidate([("機関", 3), ("の", 1)], total: -10), candidate([("期間", 3), ("の", 1)], total: -12),
                          candidate([("帰還", 3), ("の", 1)], total: -11)]
        let values = try #require(model.rankedValues(of: candidates, reading: "きかんの", classes: Self.classes))
        #expect(values == [-10, -12, -11])
    }

    @Test("1 番目を替えるのは，点の差が決めた値以上のときだけ．表記だけが違う候補に替えるときは，要る差が大きい")
    func keepsFirstWithinMargin() throws {
        // 語の数が少ないほど高い点になる重み．2 語の候補と 1 語の候補の点の差は「重み − 探索の合計の差」
        let reading = "きかんの"
        let split = candidate([("機関", 3), ("の", 1)], total: -10)
        let joined = candidate([("期間の", 4)], total: -10.2)
        #expect(try first([split, joined], reading: reading, in: model(dense: [0: 1, 9: -0.5])) == "機関の")
        #expect(try first([split, joined], reading: reading, in: model(dense: [0: 1, 9: -0.7])) == "期間の")
        // 漢字が少ないほど高い点になる重み．点の差は同じ 0.5 でも，表記だけの違い(漢字とかな)なら替わらない
        let kana = candidate([("きかん", 3), ("の", 1)], total: -10.5)
        let fewerKanji = try model(dense: [0: 1, 10: -0.5])
        #expect(try first([split, kana], reading: reading, in: fewerKanji) == "機関の")
        #expect(try first([split, kana], reading: reading, in: model(dense: [0: 1, 10: -0.6])) == "きかんの")
        // 替えなかったときも，ほかの候補は学習した重みの順に並ぶ
        let third = candidate([("帰還", 3), ("の", 1)], total: -30)
        let values = try #require(fewerKanji.rankedValues(of: [split, third, kana], reading: reading, classes: Self.classes))
        #expect(values[0] > values[2] && values[2] > values[1])
    }

    @Test("読みに英字が無ければ，英字を含む候補は選び直さずに後ろへ置く．英字の候補しか無ければそのまま")
    func putsLetterCandidatesLast() throws {
        let model = try model(dense: [0: 1])
        let letters = candidate([("Mary", 4)], total: -5)
        let kana = candidate([("メアリー", 4)], total: -9)
        #expect(try first([letters, kana], reading: "めありー", in: model) == "メアリー")
        #expect(try first([letters], reading: "めありー", in: model) == "Mary")
        let typed = candidate([("mあry", 4)], total: -5)
        #expect(try first([typed, candidate([("マry", 4)], total: -9)], reading: "mあry", in: model) == "mあry")
    }

    @Test("読みを使う特徴の番号は，学習したときと同じカタカナの読みで作る．ひらがなの読みを渡しても同じになる")
    func usesKatakanaReading() throws {
        // 「機関」(読み キカン)の語の特徴の番号．重みを学習した道具と同じ式で求めたもの
        let word = FingerprintTable.mix(Writer.key("機関") &* 0x9e37_79b9_7f4a_7c15 &+ FingerprintTable.mix(Writer.key("キカン")) &+ 0x632b_e59b_d9b4_e019)
        let feature = UInt32(1 << 27) | UInt32(truncatingIfNeeded: FingerprintTable.mix(word &+ 0x9e37_79b9_7f4a_7c15) >> 37)
        let bits: UInt32 = 20
        let slot = Int(FingerprintTable.mix(UInt64(feature) &* 0x9e37_79b9_7f4a_7c15 &+ 0x0123_4567) & ((1 << UInt64(bits)) - 1))
        // その番号の重みだけを 100 段にする
        var data = Self.weights(dense: [:], bits: bits)
        data[data.count - (1 << Int(bits)) + slot] = 100
        let weights = try SentenceRankingWeights(data: data)
        let model = try model(dense: [:])
        let candidate = candidate([("機関", 3)], total: -10)
        let expected: Double = 100 * Double(Self.step)
        for reading in ["きかん", "キカン"] {
            let features = try #require(SentenceRanking.features(of: candidate, reading: reading, model: model, weights: weights, classes: Self.classes))
            #expect(isClose(features[30], expected, within: 0.001))
        }
    }

    @Test("語の並びが文や読みと合わない候補があれば，選び直さない")
    func rejectsMismatchedWords() throws {
        let model = try model(dense: [0: 1])
        let good = candidate([("機関", 3), ("の", 1)], total: -10)
        #expect(model.rankedValues(of: [good], reading: "きかんの", classes: Self.classes) != nil)
        #expect(model.rankedValues(of: [good], reading: "きかんのこ", classes: Self.classes) == nil)
        let broken = SentenceRankingCandidate(text: "機関は", words: good.words, total: -10, bundled: 0, table: 0, context: 0, prior: 0, connection: 0)
        #expect(model.rankedValues(of: [good, broken], reading: "きかんの", classes: Self.classes) == nil)
        #expect(model.rankedValues(of: [], reading: "きかんの", classes: Self.classes) == nil)
    }

    @Test("特徴: 探索の点の内訳，字種ごとの字数，まとまりと共起の点，疎な特徴の種類ごとの数")
    func buildsFeatures() throws {
        // まとまりのデータに「機関」(20 回)と「構造」(5 回未満)，組のデータに「機関 → 構造」(点 2)を入れる．疎な重みは全部 1 段
        let frequent: Double = log(20.0), rare: Double = log(4.0)
        let model = try model(dense: [:], sparse: 1, runs: ["機関": frequent, "構造": rare], pairs: [Writer.pairKey("機関", "構造"): 2])
        let weights = try #require(model.ranking)
        let words = [Word(surface: "機関", range: 0..<3, leftClass: 1285, rightClass: 1285, value: -8),
                     Word(surface: "の", range: 3..<4, leftClass: 368, rightClass: 368, value: -3),
                     Word(surface: "構造", range: 4..<8, leftClass: 1290, rightClass: 1290, value: -13),
                     Word(surface: "ガス", range: 8..<10, leftClass: 1285, rightClass: 1285, value: -9)]
        let candidate = SentenceRankingCandidate(text: "機関の構造ガス", words: words, total: -40, bundled: -10, table: -8, context: 2, prior: -1, connection: 0.5)
        let features = try #require(SentenceRanking.features(of: candidate, reading: "きかんのこうぞうがす", model: model, weights: weights, classes: Self.classes))
        let sequences: Double = Double(DefaultSettings.searchBundledWeight) * -10 + Double(DefaultSettings.searchTableWeight) * -8
        let readings: Double = DefaultSettings.readingContextWeight * 2 - DefaultSettings.readingPriorWeight
        let rest: Double = -40 - sequences - readings
        #expect(features[0] == -40 && isClose(features[2], rest, within: 0.0001))
        #expect(Array(features[3...7]) == [-10, -8, 2, -1, 0.5])
        // 語 4 つ，漢字 4 字，ひらがな 1 字，カタカナ 2 字
        #expect(Array(features[9...12]) == [4, 4, 1, 2])
        // まとまりは「機関」「構造」「ガス」．データにある組は 1 つ(隣どうしで，どちらも 2 字以上)．「ガス」はデータに無いので組にならない
        #expect(isClose(features[1], 2, within: 0.02) && features[8] == 0 && features[13] == 1 && features[14] == 0)
        #expect(isClose(features[15], 2, within: 0.02) && features[16] == 0 && isClose(features[17], 2, within: 0.02) && isClose(features[18], 2, within: 0.02) && features[19] == 0)
        #expect(isClose(features[20], 2, within: 0.02) && isClose(features[21], 2, within: 0.02))
        // データに無いまとまり 1 つ，まとまり 3 つ，5 回未満かデータに無いまとまり 2 つ，log(回数)の合計，まとまりごとの最良の組の点(組の無い「ガス」は −3)
        #expect(features[22] == 1 && features[23] == 3 && features[24] == 2)
        #expect(isClose(features[25], frequent + rare, within: 0.1) && isClose(features[26], 1, within: 0.05))
        // かな 1 字の語 1 つ(の)，辞書の値が低い語 1 つ(構造)，固有名詞 1 つ(構造)
        #expect(Array(features[27...29]) == [1, 1, 1])
        // 疎な特徴の数(重みが全部 1 段なので，合計 ÷ 1 段の幅 = 数)．
        // 語と読みだけ: 語ごとに 語(1) + 字種の並びの 3 つ + 字種の並び × 左右の読み 1 字(2) で 6．ほかに左右の読み 1〜3 字(前後に足りる分)と離れた読みの 2 字
        // 隣の語: 語ごとに 6．文の中のほかのまとまり: まとまりを含む語(機関，構造，ガス)から見た左右のまとまりの数 = 2 + 2 + 2．
        // 助詞をはさむ語: 「を・に・へ」が無いので 0
        let step = Double(Self.step)
        let counts: [Double] = features[30...33].map { (sum: Double) -> Double in (sum / step).rounded() }
        #expect(counts[1] == 24 && counts[2] == 6 && counts[3] == 0)
        // 機関: 左 1 + 右 3 + 離れた右 4．の: 左 3 + 右 3 + 離れた右 3．構造: 左 3 + 右 3 + 離れた左 1．ガス: 左 3 + 右 1 + 離れた左 5
        #expect(counts[0] == Double(4 * 6 + 8 + 9 + 7 + 9))
        #expect(Array(features[39...44]) == [0, 0, 0, 0, 0, 1])
    }

    @Test("特徴: 漢字 1 字の語が続く所と，「を・に・へ」をはさむ語")
    func buildsSingleKanjiAndParticleFeatures() throws {
        let model = try model(dense: [:], sparse: 1)
        let weights = try #require(model.ranking)
        let words = [Word(surface: "本", range: 0..<2, leftClass: 1285, rightClass: 1285, value: -8),
                     Word(surface: "を", range: 2..<3, leftClass: 465, rightClass: 465, value: -3),
                     Word(surface: "読", range: 3..<4, leftClass: 700, rightClass: 700, value: -9),
                     Word(surface: "書", range: 4..<5, leftClass: 700, rightClass: 700, value: -9)]
        let candidate = SentenceRankingCandidate(text: "本を読書", words: words, total: -30, bundled: 0, table: 0, context: 0, prior: 0, connection: 0)
        let features = try #require(SentenceRanking.features(of: candidate, reading: "ほんをどく", model: model, weights: weights, classes: Self.classes))
        // 漢字 1 字の語 3 つ，隣り合う組 1 つ(読・書)，助詞をはさむ並び 1 つ(本 を 読)，1 字の語が続く最大の数 4
        #expect(Array(features[39...44]) == [3, 1, 0, 0, 1, 4])
        // 助詞をはさむ語の特徴 3 つ + 漢字 1 字の語の前の 1 字(読，書)と 2 字(読，書) + 漢字 1 字が続いた部分の 2 つ
        #expect((features[33] / Double(Self.step)).rounded() == 3 + 2 + 2 + 2)
    }

    @Test("表記だけの違いか: 漢字とかな，ひらがなとカタカナ，数字は表記の違い．別の語や区切りの違いは表記の違いではない")
    func comparesNotation() {
        func words(_ list: [(String, Int)]) -> [Word] { candidate(list, total: 0).words }
        #expect(SentenceRanking.differsOnlyInNotation(words([("子供", 3), ("の", 1)]), words([("子ども", 3), ("の", 1)])))
        #expect(SentenceRanking.differsOnlyInNotation(words([("今日", 3), ("は", 1)]), words([("きょうは", 4)])))
        #expect(SentenceRanking.differsOnlyInNotation(words([("りんご", 3)]), words([("リンゴ", 3)])))
        #expect(SentenceRanking.differsOnlyInNotation(words([("三", 2), ("個", 1)]), words([("3", 2), ("個", 1)])))
        #expect(!SentenceRanking.differsOnlyInNotation(words([("記者", 3)]), words([("汽車", 3)])))
        #expect(!SentenceRanking.differsOnlyInNotation(words([("機関", 3), ("の", 1)]), words([("期間", 3), ("の", 1)])))
        #expect(SentenceRanking.differsOnlyInNotation(words([("ここで", 3), ("は", 1)]), words([("個々", 2), ("では", 2)])))
        #expect(!SentenceRanking.differsOnlyInNotation(words([("今日", 3), ("は", 1)]), words([("京", 3), ("は", 1)])))
    }
}
