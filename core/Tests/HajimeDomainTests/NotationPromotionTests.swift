import HajimeDomain
import Testing

@Suite("第 1 候補のかなを漢字に替えただけの表記を前に出す規則")
struct NotationPromotionTests {
    private let texts = ["調査の結果をもとに計画する。", "調査の結果を基に計画する。"]

    @Test("点数の差が上限以内なら，かなを漢字に替えただけの表記を前に出す")
    func promotesWithinMargin() {
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.5], texts: texts, margin: 0.8) == [1, 0])
    }

    @Test("点数の差が上限を超えるときや，上限が 0 のときは替えない")
    func keepsBeyondMargin() {
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -11], texts: texts, margin: 0.8) == [0, 1])
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: texts, margin: 0) == [0, 1])
    }

    @Test("かなのまま残す語に重なる所は替えない")
    func keepsKanaWords() {
        let sentences = ["これがうまくいくか。", "これが上手くいくか。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: sentences, margin: 0.8) == [0, 1])
        let greeting = ["おかえりお嬢。", "お帰りお嬢。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: greeting, margin: 0.8) == [0, 1])
    }

    @Test("方針の語幹の一覧に無い所は替えない")
    func keepsUnlistedStems() {
        let sentences = ["もちろん行く。", "勿論行く。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: sentences, margin: 0.8) == [0, 1])
    }

    @Test("「なん」は，理由の「なんで」と驚きの「なんて」「なんと」ではかな，ほかは漢字", arguments: [
        ("なんで行くの。", "何で行くの。", false), ("なんて綺麗。", "何て綺麗。", false), ("なんと五人。", "何と五人。", false), ("さっきのやつ。", "さっきの奴。", false),
        ("なんでもない。", "何でもない。", true), ("それはなんですか。", "それは何ですか。", true), ("なんとなく。", "何となく。", true), ("なんという人。", "何という人。", true), ("なんの映画。", "何の映画。", true),
    ])
    func decidesByFollowing(kana: String, kanji: String, isPromoted: Bool) {
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: [kana, kanji], margin: 0.8) == (isPromoted ? [1, 0] : [0, 1]))
    }

    @Test("「ほか」は，「他の」「他に」と続けば漢字にし，前が「の」「より」か連体の形ならかなのまま残す", arguments: [
        ("ほかのモデルを使う。", "他のモデルを使う。", true), ("集会にはほかに誰も来なかった。", "集会には他に誰も来なかった。", true),
        ("大半ですが、ほかにもあります。", "大半ですが、他にもあります。", true),
        ("そのほかの資料", "その他の資料", false), ("私のほかに誰もいない。", "私の他に誰もいない。", false), ("待つほかにない。", "待つ他にない。", false),
        ("思ったよりほかに", "思ったより他に", false), ("芸妓ほか百人", "芸妓他百人", false), ("ほかならない", "他ならない", false),
    ])
    func decidesOther(kana: String, kanji: String, isPromoted: Bool) {
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: [kana, kanji], margin: 0.8) == (isPromoted ? [1, 0] : [0, 1]))
    }

    @Test("方針で漢字にする語は，ふつうの文ではかなの割合が高くても替える(つかめない → 掴めない)")
    func promotesPolicyWords() {
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: ["真意がつかめない。", "真意が掴めない。"], margin: 0.8) == [1, 0])
    }

    @Test("ひらがなの所を漢字に替えただけでない違いは替えない(別の語・カタカナ・逆向き)")
    func ignoresOtherDifferences() {
        let homophone = ["蝶は成長した。", "長は成長した。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: homophone, margin: 0.8) == [0, 1])
        let katakana = ["クマに会った。", "熊に会った。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: katakana, margin: 0.8) == [0, 1])
        let reverse = ["調査の結果を基に計画する。", "調査の結果をもとに計画する。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: reverse, margin: 0.8) == [0, 1])
    }

    @Test("点数の無い候補は飛ばし，点数のある漢字側の候補を前に出す")
    func skipsUnscored() {
        let candidates = ["調査の結果をもとに計画する。", "調査の結果を基に計画する。", "調査の結果を素に計画する。"]
        #expect(NotationPromotion.promoted([0, 2, 1], totals: [-10, -10.6, nil], texts: candidates, margin: 0.8) == [1, 0, 2])
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, nil, -10.1], texts: candidates, margin: 0.8) == [0, 1])
    }
}
