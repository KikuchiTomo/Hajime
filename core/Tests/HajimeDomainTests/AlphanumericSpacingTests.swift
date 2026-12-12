import Testing
@testable import HajimeDomain

@Suite("日本語と英数字のあいだの空白")
struct AlphanumericSpacingTests {
    private func spaced(_ text: String, _ spacing: AlphanumericSpacing = .letters, after preceding: String = "") -> String {
        spacing.spacing([.init(text)], after: preceding)
    }

    @Test("英字を含む並びと日本語のあいだに入れる．数字だけの並びには入れない", arguments: [
        ("今日はGoogleで検索", "今日は Google で検索"), ("iPhone16で撮る", "iPhone16 で撮る"), ("C++とC#と100%", "C++ と C# と100%"),
        ("tmuxのuser_nameを", "tmux の user_name を"), ("3人で12月に", "3人で12月に"), ("ＡＢＣで", "ＡＢＣで"),
        ("「Google」で", "「Google」で"), ("Go、Rust。", "Go、Rust。"), ("Google で", "Google で"), ("カナ・ABC", "カナ・ABC"), ("", ""),
    ])
    func letters(text: String, expected: String) {
        #expect(spaced(text) == expected)
        // もう一度かけても増えない
        #expect(spaced(expected) == expected)
    }

    @Test("英字と数字の設定では，数字だけの並びとのあいだにも入れる", arguments: [
        ("3人で12月に", "3 人で 12 月に"), ("第3回", "第 3 回"), ("100%だ", "100% だ"), ("3.14と", "3.14 と"),
    ])
    func digits(text: String, expected: String) {
        #expect(spaced(text, .lettersAndDigits) == expected)
    }

    @Test("オフでは何も変えない")
    func off() {
        #expect(AlphanumericSpacing.off.spacing([.init("今日はGoogleで")], after: "ABC") == "今日はGoogleで")
        #expect(DefaultSettings.settings.alphanumericSpacing == .off)
    }

    @Test("1 つの語の中には入れない．語の並びが分からなくても，1 字の英字と漢字・カタカナは 1 つの語とみなす")
    func words() {
        let pieces: [AlphanumericSpacing.Piece] = [.init("赤い", isWord: true), .init("Tシャツ", isWord: true), .init("とLINE名", isWord: true), .init("を", isWord: true)]
        #expect(AlphanumericSpacing.letters.spacing(pieces) == "赤い TシャツとLINE名を")
        #expect(spaced("赤いTシャツとX線") == "赤い Tシャツと X線")
        #expect(spaced("AさんとB社") == "A さんと B社")
        // 数字は，辞書が 1 つの語にしていても分ける
        #expect(AlphanumericSpacing.lettersAndDigits.spacing([.init("3人", isWord: true)]) == "3 人")
    }

    @Test("入力位置の前の文字とのあいだにも入れる．前の文字そのものは返さない", arguments: [
        ("Google", "で", " で"), ("今日は", "Google", " Google"), ("Google ", "で", "で"), ("iPhone16", "で", " で"), ("16", "で", "で"), ("。", "Google", "Google"),
    ])
    func preceding(before: String, text: String, expected: String) {
        #expect(spaced(text, after: before) == expected)
    }
}
