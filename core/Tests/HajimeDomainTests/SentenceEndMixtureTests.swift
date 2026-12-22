import Foundation
import HajimeDomain
import Testing

@Suite("文がここで終わる見込みを混ぜる規則")
struct SentenceEndMixtureTests {
    // すぐに寝 と すぐにね の，合議の実際の点数(文末を付けない点と，付けた点)
    private let open = [-5.95, -6.18], ended = [-14.10, -6.51]

    @Test("続きの要る形は，終わる見込みを混ぜると下がる")
    func swapsUnfinishedForm() {
        #expect(SentenceEndMixture.reordered([0, 1], totals: open, ended: ended, probability: 0.5) == [1, 0])
        #expect(SentenceEndMixture.reordered([0, 1], totals: open, ended: ended, probability: 0) == [0, 1])
    }

    @Test("混ぜた点は，付けない点と付けた点を割合で足した確率の対数")
    func mixes() {
        let mixed = SentenceEndMixture.mixed(-5.95, ended: -14.10, probability: 0.5)
        #expect(abs(mixed - log(0.5 * exp(-5.95) + 0.5 * exp(-14.10))) < 1e-9)
    }

    @Test("文末の点が無い候補と，文末が有利にはたらかない候補は，1 番目を替えない")
    func keepsOrder() {
        #expect(SentenceEndMixture.reordered([0, 1], totals: open, ended: [-14.10, nil], probability: 0.5) == [0, 1])
        // 漢字に寄せる規則などで，点の低い候補が 1 番目になっているとき
        #expect(SentenceEndMixture.reordered([1, 0], totals: [-5.0, -5.5], ended: [-6.2, -6.5], probability: 0.5) == [1, 0])
    }

    @Test("加点の大きい候補は，文末が有利にはたらかなくても 1 番目にできる")
    func usesBonuses() {
        let totals = [-5.0, -4.5], ended = [-6.0, -5.6]
        #expect(SentenceEndMixture.reordered([0, 1], totals: totals, ended: ended, probability: 0.5) == [0, 1])
        #expect(SentenceEndMixture.reordered([0, 1], totals: totals, ended: ended, bonuses: [-3, 0], probability: 0.5) == [1, 0])
    }

    @Test("かなで終わる読みだけに文末を付ける")
    func onlyKanaReadings() {
        #expect(SentenceEndMixture.canEnd("ね"))
        #expect(SentenceEndMixture.canEnd("ー"))
        #expect(!SentenceEndMixture.canEnd("。"))
        #expect(!SentenceEndMixture.canEnd("s"))
    }
}
