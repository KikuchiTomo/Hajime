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

    @Test("終われる形の 1 番目は，終助詞の前が違う文とだけ文末の点で比べる")
    func comparesDifferentSentences() {
        let particle = Word(text: "わ", readingCount: 1, startsWithParticle: true, endsWithParticle: true, endsWithSentenceFinalParticle: true)
        let high = Word(text: "高い", readingCount: 3, startsWithPredicate: true, endsWithInflectedWord: true)
        let rock = sentence([Word(text: "高岩", readingCount: 4, startsWithNoun: true)])
        let tall = sentence([high, particle])
        #expect(SentenceEnding.isRival(tall, of: rock, reading: "たかいわ"))
        // 終わりの名詞をかなにしただけの文と，読みのままの文は比べない
        #expect(!SentenceEnding.isRival(tall, of: sentence([high, Word(text: "輪", readingCount: 1, startsWithNoun: true)]), reading: "たかいわ"))
        #expect(!SentenceEnding.isRival(sentence([Word(text: "たかい", readingCount: 3), particle]), of: rock, reading: "たかいわ"))
        // 名詞で終わる 1 番目は，名詞 + 終助詞の文とは比べない．1 番目も終助詞で終わるなら比べる
        let morning = Candidate(text: "朝か", readingCount: 3, origin: .engine(id: 4)), city = Candidate(text: "愛霞", readingCount: 3, origin: .engine(id: 5))
        #expect(!SentenceEnding.isRival(morning, of: city, reading: "あさか"))
        let yesterday = Candidate(text: "昨日さ", readingCount: 4, origin: .engine(id: 6)), function = Candidate(text: "機能さ", readingCount: 4, origin: .engine(id: 7))
        #expect(SentenceEnding.isRival(yesterday, of: function, reading: "きのうさ"))
        let name = Candidate(text: "いちよ", readingCount: 3, origin: .engine(id: 8)), one = Candidate(text: "一よ", readingCount: 3, origin: .engine(id: 9))
        #expect(!SentenceEnding.isRival(one, of: name, reading: "いちよ"))
        // 終わりを別の品詞に切った文(高 + いわ)でも，字が同じなら比べる
        #expect(SentenceEnding.isRival(sentence([Word(text: "高", readingCount: 2), Word(text: "いわ", readingCount: 2, endsWithInflectedWord: true)]), of: rock, reading: "たかいわ"))
        let added = SentenceEnding.appending("わ", to: sentence([high]))
        #expect(added.text == "高いわ")
        #expect(added.readingCount == 4)
        #expect(!added.isLearnable)
        #expect(SentenceEnding.ending(of: "いくよね") == "よね")
        #expect(SentenceEnding.ending(of: "ね") == nil)
    }

    @Test("入力の全体が 1 語の名前なら，前の文が続いているときのほかは，名前とみる")
    func recognizesWholeName() {
        let name = sentence([Word(text: "高岩", readingCount: 4, startsWithNoun: true, isProperNoun: true)])
        #expect(SentenceEnding.isWholeName(name, preceding: ""))
        #expect(SentenceEnding.isWholeName(name, preceding: "そうですか。"))
        #expect(!SentenceEnding.isWholeName(name, preceding: "ずっと"))
        #expect(!SentenceEnding.isWholeName(sentence([Word(text: "雨音", readingCount: 3, startsWithNoun: true)]), preceding: ""))
        let tall = Candidate(text: "高いわ", readingCount: 4, origin: .engine(id: 2))
        let other = Candidate(text: "高井和", readingCount: 4, origin: .engine(id: 3))
        #expect(SentenceEnding.placingSecond(tall, in: [name, other, tall]).map(\.text) == ["高岩", "高いわ", "高井和"])
    }
}
