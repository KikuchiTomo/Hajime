@testable import HajimeDomain
import Testing

@Suite("「nn」のあとの母音を な行に読み替える提案(R-02)")
struct NasalRereadingTests {
    /// 読みごとの変換のもっともらしさ．無い読みは変換できない
    private func plausibility(_ scores: [String: Double]) -> (String) -> Double {
        { scores[$0] ?? -.infinity }
    }

    @Test("読み替えられるのは，n がちょうど 2 つ続いたあとの母音と y と，母音のあとに 1 つだけ打った n のあとの母音と y")
    func positions() {
        #expect(NasalRereading.positions(in: "konnichiha") == [4])
        #expect(NasalRereading.positions(in: "konnya") == [4])
        #expect(NasalRereading.positions(in: "zenninni") == [4, 7])
        #expect(NasalRereading.positions(in: "konnnichiha").isEmpty)  // 標準の綴り
        #expect(NasalRereading.positions(in: "kantan").isEmpty)
        #expect(NasalRereading.positions(in: "kinenn") == [3])  // 末尾の nn は読み替えない
        #expect(NasalRereading.positions(in: "hennka").isEmpty)  // 子音の前
        #expect(NasalRereading.isPossible(in: "minna"))
        #expect(NasalRereading.positions(in: "konya") == [3])
        #expect(NasalRereading.positions(in: "nyuusya").isEmpty)  // 語の頭の n
        // 長い入力では，な行は試さず，にゃ行だけを試す
        #expect(NasalRereading.positions(in: "konohonwoyomimasu").isEmpty)
        #expect(NasalRereading.positions(in: "asitanokinyoubini") == [10])
    }

    @Test("読み替えた読みのほうが境目以上もっともらしいときだけ，n を 3 つにした並びと読みを返す")
    func reread() {
        let scores = plausibility(["こんいちは": -22, "こんにちは": -11, "かんえい": -12, "かんねい": -15, "きんえん": -13, "きんねん": -11])
        let greeting = NasalRereading.reread(keys: "konnichiha", minimumGain: 3, plausibility: scores)
        #expect(greeting == NasalRereading.Result(keys: "konnnichiha", reading: "こんにちは", gain: 11))
        // 打ったとおりのほうがもっともらしい
        #expect(NasalRereading.reread(keys: "kannei", minimumGain: 3, plausibility: scores) == nil)
        // 差が境目に届かない
        #expect(NasalRereading.reread(keys: "kinnenn", minimumGain: 3, plausibility: scores) == nil)
        #expect(NasalRereading.reread(keys: "kinnenn", minimumGain: 1.5, plausibility: scores)?.reading == "きんねん")
        // かなにならない英字が残る並びは読み替えない
        #expect(NasalRereading.reread(keys: "pythonno", minimumGain: 3, plausibility: { _ in -10 }) == nil)
        #expect(NasalRereading.reread(keys: "pythonno", minimumGain: 3, plausibility: { $0.hasSuffix("の") ? -5 : -50 }) == nil)
        // 読み替えるところが無い
        #expect(NasalRereading.reread(keys: "konnnichiha", minimumGain: 3, plausibility: scores) == nil)
    }

    @Test("1 つだけ打った n は，差がはっきり大きいときだけ「ん」に読み替える(konya → こんや)")
    func singleNasal() {
        let scores = plausibility(["こにゃ": -16.6, "こんや": -11.5, "きにゅう": -13.3, "きんゆう": -11.9, "たに": -10.7, "たんい": -7.3])
        let tonight = NasalRereading.reread(keys: "konya", minimumGain: 1.5, plausibility: scores)
        #expect(tonight?.reading == "こんや")
        #expect(tonight?.addsSingleNasal == true)
        #expect(tonight?.isWorthSuggesting == true)
        #expect(NasalRereading.reread(keys: "kinyuu", minimumGain: 1.5, plausibility: scores) == nil)
        // Space の候補には入れるが，「もしかして」とは示さない
        #expect(NasalRereading.reread(keys: "tani", minimumGain: 1.5, plausibility: scores)?.isWorthSuggesting == false)
    }

    @Test("1 つだけの n のところと，「nn」のあとのところを見分け，1 つだけの n だけを読み替えられる")
    func singleNasalOnly() {
        #expect(NasalRereading.isSingleNasalBeforeY(position: 3, in: "konya"))
        #expect(!NasalRereading.isSingleNasalBeforeY(position: 4, in: "konnya"))
        // n のあとの母音は な行．ん+母音 には読み替えない
        #expect(NasalRereading.positions(in: "genin") == [3])
        #expect(!NasalRereading.isSingleNasalBeforeY(position: 3, in: "genin"))
        #expect(!NasalRereading.isSingleNasalBeforeY(position: 3, in: "eutexinusu"))
        let scores = plausibility(["こんいちは": -22, "こんにちは": -11])
        // 「nn」のあとだけの入力は，1 つだけの n に絞ると読み替えるところが無い
        #expect(NasalRereading.reread(keys: "konnichiha", minimumGain: 3, isAllowed: { NasalRereading.isSingleNasalBeforeY(position: $0, in: "konnichiha") },
                                      plausibility: scores) == nil)
        let tonight = plausibility(["こにゃ": -16.6, "こんや": -11.5])
        let result = NasalRereading.reread(keys: "konya", minimumGain: DefaultSettings.singleNasalAdoptionGain,
                                           isAllowed: { NasalRereading.isSingleNasalBeforeY(position: $0, in: "konya") }, plausibility: tonight)
        #expect(result?.reading == "こんや")
        #expect(result?.addsSingleNasal == true)
    }

    @Test("読み替えられるところが複数あれば，もっともらしさが上がるところだけを読み替える")
    func multiplePositions() {
        // 全員に: 前の「nn」は「ん」+い のまま，後ろだけ「ん」+に
        let member = plausibility(["ぜんいんい": -30, "ぜんにんい": -32, "ぜんいんに": -12, "ぜんにんに": -11.5])
        #expect(NasalRereading.reread(keys: "zenninni", minimumGain: 1.5, plausibility: member)?.keys == "zenninnni")
        // 残念な: 両方を読み替える．片方だけでは変換できない
        let pity = plausibility(["ざんえんあ": -40, "ざんねんな": -12])
        let both = NasalRereading.reread(keys: "zannenna", minimumGain: 1.5, plausibility: pity)
        #expect(both?.keys == "zannnennna")
        #expect(both?.reading == "ざんねんな")
        // 試すところを絞れる(英単語の中だけを試すとき)
        let word = plausibility(["とけんお": -40, "とけんの": -10])
        #expect(NasalRereading.reread(keys: "tokenno", minimumGain: 1.5, plausibility: word)?.reading == "とけんの")
        #expect(NasalRereading.reread(keys: "tokenno", minimumGain: 1.5, isAllowed: { _ in false }, plausibility: word) == nil)
        // 試すのは末尾から決まった数まで
        let last = NasalRereading.reread(keys: "minnaminna", minimumGain: 1.5, maximumPositions: 1,
                                         plausibility: plausibility(["みんあみんあ": -50, "みんあみんな": -30, "みんなみんな": -10]))
        #expect(last?.keys == "minnaminnna")
    }

    @Test("読みとキーは入力内容なので，文字列にするときは長さと点数だけを出す")
    func redactedDescription() {
        let result = NasalRereading.Result(keys: "konnnichiha", reading: "こんにちは", gain: 11)
        #expect(!"\(result)".contains("こんにちは"))
        #expect(!String(reflecting: result).contains("konnnichiha"))
    }
}
