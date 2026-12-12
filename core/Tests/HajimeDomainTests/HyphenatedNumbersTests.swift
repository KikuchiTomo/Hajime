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

    @Test("型番・範囲・負の数・電話番号は打ったとおりに戻す", arguments: [
        ("3マイナス四時", "3-4じ", "3-4時"), ("2マイナス三日", "2-3にち", "2-3日"), ("Aマイナス一", "A-1", "A-1"), ("マイナス三度", "-3ど", "-3度"),
        ("090マイナス千二百三十四マイナス五千六百七十八", "090-1234-5678", "090-1234-5678"), ("10マイナス五", "10-5", "10-5"),
        ("マイナス3度", "-3ど", "-3度"), ("マイナス三千円", "-3せんえん", "-3千円"), ("マイナス一億円", "-100000000えん", "-100000000円"),
    ])
    func typedForms(text: String, reading: String, expected: String) {
        #expect(HyphenatedNumbers.restored(text, reading: reading) == expected)
    }

    @Test("「-」の前の 0 で始まる数字は，漢数字になっても打ったとおりに戻す", arguments: [
        ("九十-1234-5678", "090-1234-5678", "090-1234-5678"), ("電話は九十-1234-5678です", "でんわは090-1234-5678です", "電話は090-1234-5678です"),
        ("百二十-123-456", "0120-123-456", "0120-123-456"), ("九十マイナス千二百三十四", "090-1234", "090-1234"),
        ("九十円と八十-11", "90えんと080-11", "九十円と080-11"), ("090-11と八十-22", "090-11と080-22", "090-11と080-22"),
    ])
    func leadingZeros(text: String, reading: String, expected: String) {
        #expect(HyphenatedNumbers.restored(text, reading: reading) == expected)
    }

    @Test("0 で始まらない数字と，「-」の続かない数字，値の合わない数字は，漢数字のままにする", arguments: [
        ("九十-1234", "90-1234"), ("九十円", "090えん"), ("八十-1234", "090-1234"), ("090-1234", "090-1234"),
    ])
    func keepsOtherNumerals(text: String, reading: String) {
        #expect(HyphenatedNumbers.restored(text, reading: reading) == nil)
    }

    @Test("「-」と数字の並びが無い読みと，数が合わない文は変えない", arguments: [
        ("スーパー", "すーぱー"), ("コーヒー", "こーひー"), ("3時", "3じ"), ("Wi-Fi", "Wi-Fi"), ("3-4時", "3-4じ"),
        ("マイナス思考", "まいなすしこう"), ("マイナス四度", "-3ど"), ("マイナス三.五度", "-3.5ど"),
    ])
    func unchangedForms(text: String, reading: String) {
        #expect(HyphenatedNumbers.restored(text, reading: reading) == nil)
    }
}
