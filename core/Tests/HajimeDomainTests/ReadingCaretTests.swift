import Testing
@testable import HajimeDomain

@Suite("読みの途中の入力位置")
struct ReadingCaretTests {
    private func caret(_ reading: String) -> ReadingCaret { ReadingCaret(reading: reading, empty: Composition()) }

    @Test("R-37: 1 文字ずつと端へ動き，端では動かない")
    func moves() {
        var caret = caret("きょう")
        #expect(!caret.move(.right))
        #expect(caret.move(.left) && caret.offset == 2 && caret.right == "う")
        #expect(caret.move(.start) && caret.offset == 0)
        #expect(!caret.move(.left))
        #expect(caret.move(.right) && caret.offset == 1)
        #expect(caret.move(.end) && caret.isAtEnd)
        #expect(caret.reading == "きょう")
    }

    @Test("R-37: 入力位置にローマ字を打つ．打ちかけも見せ，動かすと打ち終えたものとして残る")
    func inserts() {
        var caret = caret("きょ")
        caret.move(.left)
        for key in "ka" { caret.insert { $0.insertRomaji(key) } }
        #expect(caret.reading == "きかょ" && caret.offset == 2)
        caret.insert { $0.insertRomaji("n") }
        #expect(caret.displayReading == "きかnょ" && caret.offset == 3)
        caret.move(.right)
        #expect(caret.reading == "きかんょ" && caret.isAtEnd)
    }

    @Test("R-37: 左と右の 1 文字を消す．無い側は消さない")
    func deletes() {
        var caret = caret("あいう")
        #expect(!caret.deleteForward())
        caret.move(.left)
        #expect(caret.deleteBackward() && caret.reading == "あう" && caret.offset == 1)
        #expect(caret.deleteForward() && caret.reading == "あ" && caret.isAtEnd)
        #expect(caret.deleteBackward() && caret.reading.isEmpty)
        #expect(!caret.deleteBackward())
    }
}
