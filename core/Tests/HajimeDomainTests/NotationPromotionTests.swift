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

    @Test("漢字の割合が高い語の語幹にあたらない所は替えない(なんで → 何で)")
    func keepsUnlistedStems() {
        let sentences = ["なんで行くの。", "何で行くの。"]
        #expect(NotationPromotion.promoted([0, 1], totals: [-10, -10.1], texts: sentences, margin: 0.8) == [0, 1])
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
