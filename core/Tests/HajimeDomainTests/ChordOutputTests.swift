import HajimeDomain
import Testing

@Suite("配列の行の出力")
struct ChordOutputTests {
    @Test("文字と操作を順に読む", arguments: [
        ("か", [ChordOutput.Step.text("か")]),
        ("きょう", [.text("きょう")]),
        ("{backspace}", [.key(.backspace, [])]),
        ("、{commit}", [.text("、"), .commit]),
        ("{shift+left*3}", [.key(.left, .shift), .key(.left, .shift), .key(.left, .shift)]),
        ("{end}{shift+home}", [.key(.end, []), .key(.home, .shift)]),
        ("{ctrl+c}", [.key(.character("c"), .control)]),
        ("{key}", [.ownKey]),
        ("{6}", [.type("6")]),
        ("{on}", [.mode(.japanese)]),
        ("{cancel}", [.cancel]),
        // 括弧の組のすぐ後ろの {left} は，組を置く操作になる．括弧の組でなければ，そのまま左へ動かす
        ("「」{left}", [.pair(open: "「", close: "」")]),
        ("ああ{left}", [.text("ああ"), .key(.left, [])]),
        // 知らない名前と，閉じていない括弧は文字のまま
        ("{なにか}", [.text("{なにか}")]),
        ("{", [.text("{")]), ("{}", [.text("{}")]),
    ])
    func steps(text: String, expected: [ChordOutput.Step]) {
        #expect(ChordOutput(text)?.steps == expected)
    }

    @Test("空・長すぎる文字列・制御文字・多すぎるくり返しは使えない")
    func invalid() {
        #expect(ChordOutput("") == nil)
        #expect(ChordOutput(String(repeating: "あ", count: DefaultSettings.maximumChordOutputLength + 1)) == nil)
        #expect(ChordOutput("あ\u{7}") == nil)
        #expect(ChordOutput("{left*9}{left*9}{left*9}") == nil)
        #expect(ChordOutput("{left*99}")?.steps == [.text("{left*99}")])
    }

    @Test("ログに入れる文字を出さない")
    func redacted() throws {
        #expect(try !"\(#require(ChordOutput("かな")))".contains("か"))
    }
}
