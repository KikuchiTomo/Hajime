@testable import HajimeDomain
import Testing

@Suite("書き方の規則の先読み(PlainText)")
struct PlainTextTests {
    @Test("普通の文字だけの文字列は，文字の並びで含むかを比べられる", arguments: [
        ("下さい", "下さ", true), ("お願い下さい", "下さい", true), ("ください", "下さ", false), ("頂く", "頂", true), ("いただく", "頂", false),
        ("abc", "bc", true), ("abc", "ca", false), ("良い", "良い", true), ("良", "良い", false), ("来る", "", true),
    ])
    func contains(text: String, part: String, expected: Bool) {
        let plain = PlainText(text)
        #expect(plain.isPlain)
        #expect(plain.contains(PlainText(part)) == expected)
    }

    @Test("結合文字・異体字選択子・互換用の漢字を含む文字列は普通の文字列にしない", arguments: [
        "か\u{3099}", "事\u{FE00}", "\u{FA30}", "e\u{301}", "👍", "\u{200D}",
    ])
    func notPlain(text: String) {
        #expect(!PlainText(text).isPlain)
    }

    @Test("文字の並びの先頭が，指定の位置から続くか")
    func prefix() {
        let plain = PlainText("のくださ")
        #expect(plain.hasPrefix(PlainText("の")))
        #expect(plain.hasPrefix(PlainText("くださ"), from: 1))
        #expect(!plain.hasPrefix(PlainText("くださ")))
        #expect(!plain.hasPrefix(PlainText("くださいませ"), from: 1))
    }
}
