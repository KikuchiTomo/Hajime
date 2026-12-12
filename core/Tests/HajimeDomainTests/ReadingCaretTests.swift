import Testing
@testable import HajimeDomain

@Suite("読みの途中の入力位置")
struct ReadingCaretTests {
    private func caret(_ reading: String) -> ReadingCaret { ReadingCaret(reading: reading, empty: Composition()) }

    /// 動かしたあとの「左|右」
    private func moved(_ caret: inout ReadingCaret, _ move: ReadingCaret.Move) -> String {
        caret.move(move)
        return shown(caret)
    }

    private func shown(_ caret: ReadingCaret) -> String { "\(caret.left.displayReading)|\(caret.right)" }

    @Test("R-38: 1 文字ずつと端へ動き，端では動かない")
    func moves() {
        var caret = caret("きょう")
        let steps: [(ReadingCaret.Move, String)] = [
            (.right, "きょう|"), (.left, "きょ|う"), (.start, "|きょう"), (.left, "|きょう"), (.right, "き|ょう"), (.end, "きょう|"),
        ]
        for (move, expected) in steps {
            let result = moved(&caret, move)
            #expect(result == expected)
        }
        #expect(caret.isAtEnd && caret.offset == 3 && caret.reading == "きょう")
    }

    @Test("R-38: 入力位置にローマ字を打つ．打ちかけも見せ，動かすと打ち終えたものとして残る")
    func inserts() {
        var caret = caret("きょ")
        caret.move(.left)
        for key in "ka" { caret.insert { $0.insertRomaji(key) } }
        #expect(shown(caret) == "きか|ょ")
        caret.insert { $0.insertRomaji("n") }
        #expect(caret.displayReading == "きかnょ" && caret.offset == 3)
        caret.move(.right)
        #expect(shown(caret) == "きかんょ|")
    }

    @Test("R-38: 左と右の 1 文字を消す．無い側は消さない")
    func deletes() {
        var caret = caret("あいう")
        let atEnd = caret.deleteForward()
        #expect(!atEnd)
        caret.move(.left)
        let backward = caret.deleteBackward()
        #expect(backward && shown(caret) == "あ|う")
        let forward = caret.deleteForward()
        #expect(forward && shown(caret) == "あ|")
        _ = caret.deleteBackward()
        let empty = caret.deleteBackward()
        #expect(!empty && caret.reading.isEmpty)
    }
}
