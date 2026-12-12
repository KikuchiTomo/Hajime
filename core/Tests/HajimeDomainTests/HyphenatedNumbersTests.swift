import HajimeDomain
import Testing

/// 「-」と数字の並びを，変換しても打ったとおりに残す(R-28)
@Suite("「-」と数字の並び")
struct HyphenatedNumbersTests {
    @Test("読みの中の並びを順に返す")
    func runs() {
        #expect(HyphenatedNumbers.runs(in: "A-1と2-3にち") == ["-1", "-3"])
        #expect(HyphenatedNumbers.runs(in: "-10ど") == ["-10"])
        #expect(HyphenatedNumbers.runs(in: "Wi-Fi").isEmpty)
    }

    @Test("「マイナス三」になったところを打ったとおりに戻す")
    func restored() {
        #expect(HyphenatedNumbers.restored("Aマイナス一に置く", reading: "A-1におく") == "A-1に置く")
        #expect(HyphenatedNumbers.restored("2マイナス三日で", reading: "2-3にちで") == "2-3日で")
        #expect(HyphenatedNumbers.restored("マイナス十度", reading: "-10ど") == "-10度")
        #expect(HyphenatedNumbers.restored("B-2とAマイナス一", reading: "B-2とA-1") == "B-2とA-1")
        // 読みに「-」の無いものと，「まいなす」と打ったものは変えない
        #expect(HyphenatedNumbers.restored("マイナス三度", reading: "まいなす3ど") == nil)
        #expect(HyphenatedNumbers.restored("A-1に置く", reading: "A-1におく") == nil)
    }
}
