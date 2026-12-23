import Foundation
import Testing
@testable import HajimeDomain

@Suite("文字 n-gram の言語モデル")
struct CharacterNGramModelTests {
    /// 並びと条件付き確率の対数から，データのファイルの中身を作る
    private func data(order: UInt32 = 3, _ entries: [String: Float], unknown: Float = -12, backoff: Float = -1, sorted: Bool = true) -> Data {
        var pairs = entries.map { (CharacterNGramModel.hash(Array($0.key.unicodeScalars)[...]), $0.value) }
        if sorted { pairs.sort { $0.0 < $1.0 } } else { pairs.sort { $0.0 > $1.0 } }
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(order.littleEndian)
        append(UInt32(pairs.count).littleEndian)
        append(unknown.bitPattern.littleEndian)
        append(backoff.bitPattern.littleEndian)
        for pair in pairs { append(pair.0.littleEndian) }
        for pair in pairs { append(pair.1.bitPattern.littleEndian) }
        return data
    }

    /// 同じ並びと点から，小さい形(HJLM2)のファイルの中身を作る．tools/language-model/build.py の write_hjlm2 と同じ詰め方
    private func compactData(order: UInt32 = 3, _ entries: [String: Float], unknown: Float = -12, backoff: Float = -1, bucketCount: UInt32 = 2,
                             fingerprintBits: UInt64 = 28) -> Data {
        let minimum = entries.values.min() ?? 0
        let levels = Float((1 << (40 - fingerprintBits)) - 1)
        let step = ((entries.values.max() ?? 0) - minimum) / levels
        var buckets = Array(repeating: [UInt64](), count: Int(bucketCount))
        for (sequence, value) in entries {
            let key = CharacterNGramModel.hash(Array(sequence.unicodeScalars)[...])
            let quantized = step > 0 ? UInt64(((value - minimum) / step).rounded()) : 0
            buckets[Int(((key >> 32) * UInt64(bucketCount)) >> 32)]
                .append((key & ((1 << fingerprintBits) - 1)) << (40 - fingerprintBits) | quantized)
        }
        var data = Data(Array("HJLM2".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        for value in [order, UInt32(entries.count)] { append(value.littleEndian) }
        for value in [unknown, backoff] { append(value.bitPattern.littleEndian) }
        for value in [bucketCount, UInt32(fingerprintBits)] { append(value.littleEndian) }
        for value in [minimum, step] { append(value.bitPattern.littleEndian) }
        var offset: UInt32 = 0
        append(offset.littleEndian)
        for bucket in buckets {
            offset += UInt32(bucket.count)
            append(offset.littleEndian)
        }
        for bucket in buckets { for entry in bucket.sorted() { withUnsafeBytes(of: entry.littleEndian) { data.append(contentsOf: $0.prefix(5)) } } }
        return data
    }

    @Test("並びの順を確かめずに読んでも，返す点は確かめて読んだときと同じ")
    func sameWithoutOrderCheck() throws {
        let bytes = data(order: 2, ["^あ": -1, "あ": -3, "あ$": -0.5, "$": -2])
        let checked = try CharacterNGramModel(data: bytes), trusted = try CharacterNGramModel(data: bytes, checksOrder: false)
        for text in ["", "あ", "ああ", "い", "あい"] {
            #expect(checked.logProbability(of: text) == trusted.logProbability(of: text))
        }
        // 大きさの合わないデータは，順を確かめないときも読まない
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: bytes.dropLast(), checksOrder: false) }
    }

    @Test("R-25: 小さい形(HJLM2)のデータは，同じ並びと点から作った HJLM1 のデータと，点の刻み幅の範囲で同じ点になる")
    func compactMatchesPlain() throws {
        let entries: [String: Float] = [
            "学校に": -0.5, "校に遅": -1, "に遅れ": -0.5, "遅れる": -0.2, "^^遅": -7, "^遅れ": -1.5,
            "学": -4, "校": -4, "に": -2, "遅": -6, "送": -6.5, "れ": -3, "る": -3.25, "$": -2,
        ]
        let plain = try CharacterNGramModel(data: data(entries))
        let step: Float = (7 - 0.2) / 4095
        for bucketCount: UInt32 in [1, 2, 5] {
            let compact = try CharacterNGramModel(data: compactData(entries, bucketCount: bucketCount))
            #expect(compact.order == plain.order)
            for text in ["学校に遅れる", "学校に送れる", "遅れる", "知らない字", ""] {
                let tolerance = step / 2 * Float(text.unicodeScalars.count + 1) + 0.001
                #expect(abs(compact.logProbability(of: text) - plain.logProbability(of: text)) <= tolerance)
                let withContext = compact.logProbability(of: text, after: "学校に", countsEnd: false)
                #expect(abs(withContext - plain.logProbability(of: text, after: "学校に", countsEnd: false)) <= tolerance)
            }
        }
    }

    @Test("R-25: データを作る道具(tools/language-model/build.py)が書いた HJLM2 のデータを読める")
    func readsToolOutput() throws {
        // build.py の write_hjlm2 で，次数 2，^あ -1，あ -3，あ$ -0.5，$ -2，い -4，知らない文字 -10，下がるときの点 -1 から作った 73 バイト
        let hex = "484a4c4d320000000200000005000000000020c1000080bf010000001c000000000080c0010e603a0000000005000000ffff76281a2489f9844e000065a25d922408a35db65d8e6965"
        var bytes: [UInt8] = []
        var rest = Substring(hex)
        while let byte = UInt8(rest.prefix(2), radix: 16) {
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        let model = try CharacterNGramModel(data: Data(bytes))
        #expect(abs(model.logProbability(of: "あ") - (-1 + -0.5)) < 0.002)
        // 「いあ」は ^い が無いので い(-4)に下げて -1，いあ が無いので あ(-3)に下げて -1，終わりは あ$(-0.5)
        #expect(abs(model.logProbability(of: "いあ") - (-4 - 1 - 3 - 1 - 0.5)) < 0.003)
    }

    @Test("R-25: 大きさ・区画の数・区画の先頭位置が合わない HJLM2 のファイルは使わない")
    func rejectsInvalidCompact() throws {
        let valid = compactData(["あ": -1, "い": -2, "う": -3])
        _ = try CharacterNGramModel(data: valid)
        func broken(_ change: (inout Data) -> Void) -> Data {
            var data = valid
            change(&data)
            return data
        }
        func write(_ value: UInt32, at offset: Int, in data: inout Data) { withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(offset..<offset + 4, with: $0) } }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: valid.dropLast(1)) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: valid.prefix(30)) }
        // 区画の数が 0，指紋のビット数が範囲の外
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken { write(0, at: 24, in: &$0) }) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken { write(33, at: 28, in: &$0) }) }
        // 区画の先頭位置が 0 から始まらない，項目の数で終わらない，途中で減る
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken { write(1, at: 40, in: &$0) }) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken { write(2, at: 48, in: &$0) }) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken { write(9, at: 44, in: &$0) }) }
    }

    @Test("R-25: 前後の文字とのつながりがデータにある文の方が，もっともらしさが高い(学校に遅れる と 学校に送れる)")
    func prefersSeenSequence() throws {
        let model = try CharacterNGramModel(data: data([
            "校に遅": -1, "に遅れ": -0.5, "遅れる": -0.2, "校": -4, "に": -2, "遅": -6, "送": -6, "れ": -3, "る": -3, "学": -4, "$": -2,
        ]))
        #expect(model.logProbability(of: "学校に遅れる") > model.logProbability(of: "学校に送れる"))
    }

    @Test("R-25: 長い並びがデータに無ければ短い並びに下げて点を引き，どの長さにも無い文字は知らない文字の点にする")
    func backsOff() throws {
        let model = try CharacterNGramModel(data: data(order: 2, ["^あ": -1, "あ": -3, "$": -2], unknown: -10, backoff: -1))
        // 「あ」は ^あ(-1)，文の終わりは あ$ が無いので $(-2)に下げて -1
        #expect(abs(model.logProbability(of: "あ") - (-1 + -2 + -1)) < 0.001)
        // 「ん」はどの長さにも無い: 知らない文字(-10)に 2 回下げた分(-2)．終わりも ん$ が無い
        #expect(abs(model.logProbability(of: "ん") - (-10 + -2 + -2 + -1)) < 0.001)
    }

    @Test("R-25: 左の文脈は並びの履歴にだけ使い，点は数えない．空なら文の始まりから数える")
    func usesLeftContextAsHistory() throws {
        let model = try CharacterNGramModel(data: data([
            "学校に": -0.5, "校に遅": -1, "に遅れ": -0.5, "遅れる": -0.2, "^^遅": -7, "^遅れ": -1.5,
            "学": -4, "校": -4, "に": -2, "遅": -6, "れ": -3, "る": -3, "$": -2,
        ]))
        // 文脈が次数 − 1 より短くても長くても，「文脈 + 文」の点から「文脈」の点を引いた値になる
        for context in ["に", "校に", "今日も学校に"] {
            for countsEnd in [true, false] {
                let whole = model.logProbability(of: context + "遅れる", countsEnd: countsEnd) - model.logProbability(of: context, countsEnd: false)
                #expect(abs(model.logProbability(of: "遅れる", after: context, countsEnd: countsEnd) - whole) < 0.001)
            }
        }
        #expect(model.logProbability(of: "遅れる", after: "学校に") > model.logProbability(of: "遅れる"))
        #expect(model.logProbability(of: "遅れる", after: "") == model.logProbability(of: "遅れる"))
        // ^^遅(-7) + ^遅れ(-1.5) + 遅れる(-0.2) + 文の終わり(れる$ が無いので $ に 2 回下げて -2 - 2)
        #expect(abs(model.logProbability(of: "遅れる") - (-7 - 1.5 - 0.2 - 4)) < 0.001)
    }

    @Test("R-25: 文の終わりを数えない指定では，終わりの点の分だけ変わる")
    func skipsEnd() throws {
        let model = try CharacterNGramModel(data: data(order: 2, ["^あ": -1, "あ": -3, "あ$": -0.5, "$": -2], unknown: -10, backoff: -1))
        #expect(abs(model.logProbability(of: "あ") - (-1 + -0.5)) < 0.001)
        #expect(abs(model.logProbability(of: "あ", countsEnd: false) - (-1)) < 0.001)
        #expect(model.logProbability(of: "", countsEnd: false) == 0)
    }

    @Test("R-25: 文字列のすぐあとに来る字のもっともらしさは，渡した字の確率を足したものの対数になる")
    func followingCharacters() throws {
        let model = try CharacterNGramModel(data: data(order: 2, ["ぶ。": -1, "ぶ、": -2, "。": -5, "、": -4], unknown: -10, backoff: -1))
        // 「学ぶ」のあと: ぶ。(-1) と ぶ、(-2)
        #expect(abs(model.logProbability(ofAny: ["。", "、"], after: "学ぶ") - log(exp(Float(-1)) + exp(Float(-2)))) < 0.001)
        // 「学」のあと: 学。 も 学、 も無いので，1 字に下げて 。(-5 - 1) と 、(-4 - 1)
        #expect(abs(model.logProbability(ofAny: ["。", "、"], after: "学") - log(exp(Float(-6)) + exp(Float(-5)))) < 0.001)
        #expect(model.logProbability(ofAny: ["。"], after: "学ぶ") == model.logProbability(of: "。", after: "学ぶ", countsEnd: false))
        #expect(model.logProbability(ofAny: [Character](), after: "学ぶ") == 0)
    }

    @Test("R-25: データを作る道具(tools/language-model/build.py)と同じハッシュになる")
    func hashMatchesTool() {
        #expect(CharacterNGramModel.hash(Array("あい".unicodeScalars)[...]) == 6_735_856_467_388_687_331)
        #expect(CharacterNGramModel.hash(Array("^".unicodeScalars)[...]) == 589_804_458_518_053_814)
    }

    @Test("R-25: 印・大きさ・並びの順が合わないファイルは使わない")
    func rejectsInvalid() {
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: Data([1, 2, 3])) }
        var broken = data(["あ": -1])
        broken[0] = 0
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: broken) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: data(["あ": -1]).dropLast(1)) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: data(["あ": -1, "い": -1, "う": -1], sorted: false)) }
        #expect(throws: CharacterNGramModel.FormatError.self) { try CharacterNGramModel(data: data(order: 9, ["あ": -1])) }
    }
}
