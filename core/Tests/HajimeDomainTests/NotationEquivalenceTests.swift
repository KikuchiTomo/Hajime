import HajimeDomain
import Testing

@Suite("表記の違いだけかの判定")
struct NotationEquivalenceTests {
    @Test("表記の違いだけの組は同じとする", arguments: [
        ("事", "こと"), ("子供達", "子供たち"), ("りんご", "リンゴ"), ("三", "3"), ("町", "街"),
        ("行う", "行なう"), ("受付", "受け付け"), ("3", "３"), ("同じ", "同じ"),
    ])
    func same(_ a: String, _ b: String) {
        #expect(NotationEquivalence.isSame(a, b))
        #expect(NotationEquivalence.isSame(b, a))
    }

    @Test("字の選び方が違う組は違うとする", arguments: [
        ("伊藤", "伊東"), ("移動", "異動"), ("今日は医者", "今日歯医者"), ("聞く", "効く"), ("読んだ", "読んだ本"),
    ])
    func different(_ a: String, _ b: String) {
        #expect(!NotationEquivalence.isSame(a, b))
        #expect(!NotationEquivalence.isSame(b, a))
    }

    @Test("評価の決まりでは，送り仮名と全角半角は違いになる")
    func evaluationRules() {
        #expect(!NotationEquivalence.isSame("行う", "行なう", rules: .evaluation))
        #expect(!NotationEquivalence.isSame("3", "３", rules: .evaluation))
        #expect(NotationEquivalence.isSame("事", "こと", rules: .evaluation))
        #expect(NotationEquivalence.isSame("町", "街", rules: .evaluation))
        // 評価の決まりは，助詞になる 1 字のかなと漢字も表記の違いとして数える
        #expect(NotationEquivalence.isSame("今日は医者", "今日歯医者", rules: .evaluation))
    }

    @Test("違いは，表記の違いだけでない部分の範囲で返す")
    func ranges() {
        let found = NotationEquivalence.differences("伊藤さんの事を移動した", "伊東さんのことを異動した")
        #expect(found == [.init(first: 1..<2, second: 1..<2), .init(first: 7..<8, second: 8..<9)])
        #expect(NotationEquivalence.differences("子供達", "子供たち").isEmpty)
    }

    @Test("違う部分は，共通の先頭と末尾を落とした範囲")
    func differingRanges() {
        let range = NotationEquivalence.differingRanges("移動します。", "異動します。")
        #expect(range.first == 0..<1)
        #expect(range.second == 0..<1)
        #expect(NotationEquivalence.differingRanges("会いたい", "会いたいな").first == 4..<4)
    }
}
