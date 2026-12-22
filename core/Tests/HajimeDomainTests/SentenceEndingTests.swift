import HajimeDomain
import Testing

@Suite("文の終わりの形(続きの要る漢字で終わらせない)")
struct SentenceEndingTests {
    private typealias Word = Candidate.Word

    private func sentence(_ words: [Word]) -> Candidate {
        Candidate(text: words.map(\.text).joined(), readingCount: words.reduce(0) { $0 + $1.readingCount }, origin: .engine(id: 1), words: words)
    }

    private let soon = Word(text: "すぐに", readingCount: 3, startsWithPredicate: true, cannotModifyNoun: true)
    private let sleep = Word(text: "寝", readingCount: 1, startsWithPredicate: true, endsWithInflectedWord: true)

    @Test("続きの要る形の動詞で終わる文は，終助詞のかなにする")
    func replacesStem() throws {
        let shown = sentence([soon, sleep])
        let proposal = try #require(SentenceEnding.proposal(for: shown, reading: "すぐにね"))
        #expect(proposal.text == "すぐにね")
        #expect(proposal.uncheckedHead == nil)
        let replaced = try #require(SentenceEnding.replacing(shown, with: proposal))
        #expect(replaced.text == "すぐにね")
        #expect(replaced.readingCount == 4)
        #expect(!replaced.isLearnable)
    }

    @Test("続きを打った文と，かなで終わる動詞は替えない")
    func keepsContinuedSentence() {
        let whole = Word(text: "寝る", readingCount: 2, startsWithPredicate: true, endsWithInflectedWord: true)
        #expect(SentenceEnding.proposal(for: sentence([soon, whole]), reading: "すぐにねる") == nil)
        let read = Word(text: "読み", readingCount: 2, startsWithPredicate: true, endsWithInflectedWord: true)
        #expect(SentenceEnding.proposal(for: sentence([soon, read]), reading: "すぐによみ") == nil)
    }

    @Test("名詞で終わる文は，前の語が名詞にかからない形のときだけかなにする")
    func nounsFollowTheirModifier() {
        let world = Word(text: "世", readingCount: 1, startsWithNoun: true, isCommonNoun: true)
        let good = Word(text: "いい", readingCount: 2, startsWithPredicate: true, endsWithInflectedWord: true)
        let early = Word(text: "早く", readingCount: 3, startsWithPredicate: true, endsWithInflectedWord: true, cannotModifyNoun: true)
        #expect(SentenceEnding.proposal(for: sentence([good, world]), reading: "いいよ") == nil)
        #expect(SentenceEnding.proposal(for: sentence([early, world]), reading: "はやくよ")?.text == "早くよ")
        // 助詞とつないだ名詞は，その助詞を受ける
        let difference = Word(text: "の差", readingCount: 2, startsWithParticle: true)
        #expect(SentenceEnding.proposal(for: sentence([soon, difference]), reading: "すぐにのさ") == nil)
        // 名詞に付いた動詞は 1 つの名詞(一人寝)
        let alone = Word(text: "一人", readingCount: 3, startsWithNoun: true, isCommonNoun: true)
        #expect(SentenceEnding.proposal(for: sentence([alone, sleep]), reading: "ひとりね") == nil)
        // 1 語だけの入力は，何の終わりか決まらない
        #expect(SentenceEnding.proposal(for: sentence([world]), reading: "よ") == nil)
    }

    @Test("1 語にまとまった 早く寝 は，前の語を確かめて替える．二度寝・添い寝 は替えない")
    func checksJoinedWord() throws {
        let joined = sentence([Word(text: "早く寝", readingCount: 4, startsWithPredicate: true, endsWithInflectedWord: true)])
        let proposal = try #require(SentenceEnding.proposal(for: joined, reading: "はやくね"))
        #expect(proposal.uncheckedHead == .init(text: "早く", readingCount: 3))
        #expect(SentenceEnding.replacing(joined, with: proposal)?.text == "早くね")
        #expect(SentenceEnding.acceptsHead([Word(text: "早く", readingCount: 3, startsWithPredicate: true, cannotModifyNoun: true)]))
        #expect(!SentenceEnding.acceptsHead([Word(text: "二度", readingCount: 2, startsWithNoun: true)]))
        #expect(!SentenceEnding.acceptsHead([Word(text: "添い", readingCount: 2, startsWithPredicate: true, endsWithInflectedWord: true)]))
    }

    @Test("助詞とつないだ に寝 は，確かめずに替える")
    func replacesAfterJoinedParticle() throws {
        let shown = sentence([Word(text: "すぐ", readingCount: 2, startsWithPredicate: true, cannotModifyNoun: true),
                              Word(text: "に寝", readingCount: 2, startsWithParticle: true, endsWithInflectedWord: true)])
        let proposal = try #require(SentenceEnding.proposal(for: shown, reading: "すぐにね"))
        #expect(proposal.uncheckedHead == nil)
        #expect(SentenceEnding.replacing(shown, with: proposal)?.words.map(\.text) == ["すぐ", "にね"])
    }

    @Test("カタカナになった終助詞 1 字はかなにする．カタカナの語の続きは替えない")
    func replacesKatakanaParticle() {
        let mark = Word(text: "ヨ", readingCount: 1, startsWithNoun: true)
        let winter = Word(text: "冬", readingCount: 2, startsWithNoun: true)
        let foreign = Word(text: "ライ", readingCount: 2, startsWithNoun: true)
        #expect(SentenceEnding.proposal(for: sentence([winter, mark]), reading: "ふゆよ")?.text == "冬よ")
        #expect(SentenceEnding.proposal(for: sentence([foreign, mark]), reading: "らいよ") == nil)
    }
}
