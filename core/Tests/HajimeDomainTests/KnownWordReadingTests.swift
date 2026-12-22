import HajimeDomain
import Testing

@Suite("直そうとする所が，辞書の長い名前 1 語の読みの中か")
struct KnownWordReadingTests {
    private static let rest: [Candidate.Word] = [.init(text: "の", readingCount: 1), .init(text: "話", readingCount: 3)]
    private let words: [Candidate.Word] = [.init(text: "山田太郎", readingCount: 5, isListedName: true)] + rest

    private func explains(_ corrected: String, _ words: [Candidate.Word]? = nil) -> Bool {
        KnownWordReading.explains(words ?? self.words, typed: "やまだたろのはなし", corrected: corrected)
    }

    @Test("名前の中の置き換え・抜け・足しは説明できる．ほかの語や，名前の外にかかる直しは説明できない")
    func coversChangeInsideName() {
        #expect(explains("やまのたろのはなし"))
        #expect(explains("やまたろのはなし"))
        #expect(explains("やまだいたろのはなし"))
        #expect(!explains("やまだたろのはなせ"))
        #expect(!explains("やまだたらばはなし"))
        // 名前の終わりに足す直しは，名前の中の直しではない
        #expect(!explains("やまだたろうのはなし"))
        #expect(!explains("やまだたろのはなし"))
    }

    @Test("短い名前，名前でない語，読みの全体を覆わない区切りは，説明にならない")
    func needsLongName() {
        #expect(!explains("やまのたろのはなし", [.init(text: "山田", readingCount: 3, isListedName: true), .init(text: "太郎", readingCount: 2, isListedName: true)] + Self.rest))
        #expect(!explains("やまのたろのはなし", [.init(text: "山田太郎", readingCount: 5)] + Self.rest))
        #expect(!explains("やまのたろのはなし", [words[0]]))
        // 小さい字は数えない(5 字でも 4 拍)
        #expect(!KnownWordReading.explains([.init(text: "真正", readingCount: 5, isListedName: true)], typed: "しんしょう", corrected: "しんしょく"))
    }

    @Test("読みの全体と一致する名前の候補があるか．つぎはぎ・短い読み・名前でない語は数えない")
    func findsWholeName() {
        func candidate(_ words: [(String, Int, Bool)]) -> Candidate {
            Candidate(text: words.map(\.0).joined(), readingCount: 5, origin: .engine(id: 0),
                      words: words.map { .init(text: $0.0, readingCount: $0.1, isListedName: $0.2) })
        }
        let patchwork = candidate([("山田", 3, true), ("太郎", 2, true)])
        #expect(KnownWordReading.isName("やまだたろ", in: [patchwork, candidate([("山田太郎", 5, true)])]))
        #expect(!KnownWordReading.isName("やまだたろ", in: [patchwork, candidate([("ヤマダタロ", 5, false)])]))
        #expect(!KnownWordReading.isName("やまだ", in: [candidate([("山田", 3, true)])]))
    }
}
