import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 学習した内容の一覧と，1 つずつの削除(設定の画面)
@MainActor
@Suite("学習した内容の一覧")
struct LearnedContentsTests {
    private func phrase(_ reading: String, _ text: String, count: Int = 1, day: Int = 20_000) -> LearnedEntry {
        LearnedEntry(kind: .phrase, reading: reading, text: text, count: count, lastDay: day)
    }

    private func ledger(_ learning: LearningMode = .enabled) -> FakeCorrectionLedgerStore {
        let settings = FakeSettings()
        let store = FakeCorrectionLedgerStore(settings: settings)
        for (previous, day) in [(CorrectionNeighbor.edge, 20_001), (.word("明日の"), 20_003)] {
            store.update { $0.record(CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: "講演", ending: "が", previous: previous), day: day) }
        }
        settings.current.learning = learning
        return store
    }

    @Test("覚えた語句と選び直した変換を，最後に使った日の新しいものから並べる．同じ選び直しは 1 行にまとめる")
    func lists() {
        let contents = LearnedContents(phrases: FakeLearnedPhrases([phrase("きょう", "今日", count: 5, day: 20_002), phrase("あす", "明日", day: 20_004)]),
                                       corrections: ledger())
        let entries = contents.entries()
        #expect(entries.map(\.text) == ["明日", "講演が", "今日"])
        #expect(entries[1].kind == .correction(rejected: "公園が"))
        #expect(entries[1].reading == "こうえんが")
        #expect(entries[1].count == 2)
        #expect(entries[1].lastDay == 20_003)
    }

    @Test("選んだものだけを消す．選び直しは，前後の語が違う行もまとめて消す")
    func removes() {
        let phrases = FakeLearnedPhrases([phrase("きょう", "今日"), phrase("こうえん", "講演")])
        let corrections = ledger()
        let contents = LearnedContents(phrases: phrases, corrections: corrections)
        contents.remove(contents.entries().filter { $0.kind != .phrase })
        #expect(corrections.ledger.isEmpty)
        #expect(phrases.phrases.count == 2)
        contents.remove([phrase("きょう", "今日", count: 99, day: 0)])
        #expect(contents.entries().map(\.text) == ["講演"])
    }

    @Test("学習を読むだけにしていても消せる")
    func removesWhenReadOnly() {
        let corrections = ledger(.readOnly)
        let contents = LearnedContents(phrases: FakeLearnedPhrases(), corrections: corrections)
        contents.remove(contents.entries())
        #expect(corrections.ledger.isEmpty)
    }

    @Test("中身はログに出る形に入れない")
    func description() {
        #expect(!"\(phrase("ひみつ", "秘密"))".contains("秘密"))
        #expect(!String(reflecting: LearnedEntry(kind: .correction(rejected: "公園"), reading: "こうえん", text: "講演", count: 1, lastDay: 1)).contains("公園"))
    }
}
