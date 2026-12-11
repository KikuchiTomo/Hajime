import Foundation
import Testing
@testable import HajimeDomain

@Suite("文字 n-gram の言語モデル")
struct CharacterNGramModelTests {
    /// 並びと条件付き確率の対数から，表のファイルの中身を作る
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

    @Test("R-25: 前後の文字とのつながりが表にある文の方が，もっともらしさが高い(学校に遅れる と 学校に送れる)")
    func prefersSeenSequence() throws {
        let model = try CharacterNGramModel(data: data([
            "校に遅": -1, "に遅れ": -0.5, "遅れる": -0.2, "校": -4, "に": -2, "遅": -6, "送": -6, "れ": -3, "る": -3, "学": -4, "$": -2,
        ]))
        #expect(model.logProbability(of: "学校に遅れる") > model.logProbability(of: "学校に送れる"))
    }

    @Test("R-25: 長い並びが表に無ければ短い並びに下げて点を引き，どの長さにも無い文字は知らない文字の点にする")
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

    @Test("R-25: 表を作る道具(tools/language-model/build.py)と同じハッシュになる")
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
