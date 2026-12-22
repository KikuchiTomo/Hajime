import HajimeDomain
import Testing

@Suite("使い方で書き方が変わる語(依頼 53)")
struct UsageWritingTests {
    private func rewrite(_ words: [(String, String)], startsSentence: Bool = false) -> String {
        let result = UsageWriting.rewritten(words: words.map { (word: $0.0, reading: $0.1) }, startsSentence: startsSentence)
        return zip(words, result).map { $1 ?? $0.0 }.joined()
    }

    @Test("前が て のときは補助動詞なのでかなにする")
    func auxiliaryAfterTe() {
        #expect(rewrite([("見て", "みて"), ("下さい", "ください")]) == "見てください")
        #expect(rewrite([("書いて", "かいて"), ("頂く", "いただく")]) == "書いていただく")
        #expect(rewrite([("来て", "きて"), ("欲しい", "ほしい")]) == "来てほしい")
    }

    @Test("物をくれる意味は漢字にする")
    func objectIsKanji() {
        #expect(rewrite([("水", "みず"), ("を", "を"), ("ください", "ください")]) == "水を下さい")
        #expect(rewrite([("お茶", "おちゃ"), ("を", "を"), ("いただき", "いただき"), ("ます", "ます")]) == "お茶を頂きます")
    }

    @Test("文の頭の動詞に終助詞だけが続く文は，補助動詞ではないので漢字にする")
    func mainVerbWithFinalParticle() {
        #expect(rewrite([("いく", "いく"), ("ぞ", "ぞ")], startsSentence: true) == "行くぞ")
        #expect(rewrite([("いっ", "いっ"), ("た", "た"), ("よね", "よね")], startsSentence: true) == "行ったよね")
        #expect(rewrite([("みる", "みる"), ("か", "か")], startsSentence: true) == "見るか")
        #expect(rewrite([("こ", "こ"), ("ない", "ない"), ("の", "の")], startsSentence: true) == "来ないの")
        // 前の文が続いているとき，終助詞のほかの語が続くとき，別の語のとき
        #expect(rewrite([("いく", "いく"), ("ぞ", "ぞ")]) == "いくぞ")
        #expect(rewrite([("いく", "いく"), ("つ", "つ"), ("か", "か")], startsSentence: true) == "いくつか")
        #expect(rewrite([("いったい", "いったい"), ("な", "な")], startsSentence: true) == "いったいな")
        #expect(rewrite([("食べて", "たべて"), ("いく", "いく"), ("ね", "ね")], startsSentence: true) == "食べていくね")
    }

    @Test("分かる はいつも漢字にする")
    func wakaru() {
        #expect(rewrite([("わからない", "わからない")]) == "分からない")
        #expect(rewrite([("別れる", "わかれる")]) == "別れる")
    }

    @Test("とき / 時 は前後の形で選ぶ")
    func toki() {
        #expect(rewrite([("困った", "こまった"), ("時は", "ときは"), ("連絡してください", "れんらくしてください")]) == "困ったときは連絡してください")
        #expect(rewrite([("亡くなった", "なくなった"), ("時", "とき"), ("、", "、")]) == "亡くなった時、")
    }

    @Test("手がかりが無いときは変えない")
    func keeps() {
        #expect(rewrite([("仕事", "しごと")]) == "仕事")
        #expect(rewrite([("時", "とき"), ("の", "の"), ("流れ", "ながれ")]) == "時の流れ")
        #expect(rewrite([("これ", "これ")]) == "これ")
    }
}
