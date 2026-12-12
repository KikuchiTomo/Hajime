import HajimeDomain
import Testing

@Suite("読みの全体が一致する辞書の語を前に集める")
struct ExactWordPlacementTests {
    private let placement = ExactWordPlacement(whole: .init(long: 1, short: 2, particle: 5), segment: .init(long: 2, short: nil, particle: nil), limit: 2)

    /// parts は語の並び(字，読みの長さ)．1 つなら辞書の 1 語
    private func candidate(_ parts: [(String, Int)], score: Double = 0, value: Double? = nil, particle: Bool = false) -> Candidate {
        var candidate = Candidate(text: parts.map(\.0).joined(), readingCount: parts.reduce(0) { $0 + $1.1 }, origin: .engine(id: 0), score: score,
                                  words: parts.enumerated().map { .init(text: $1.0, readingCount: $1.1, endsWithParticle: particle && $0 == parts.count - 1) })
        candidate.dictionaryValue = value
        return candidate
    }

    private func composed(_ text: String, _ count: Int, particle: Bool = false) -> Candidate {
        candidate([(String(text.prefix(1)), count - 1), (String(text.dropFirst()), 1)], particle: particle)
    }

    @Test("長い読みでは，第 1 候補のすぐ後ろに，値の高い順に上限の数まで移す")
    func movesLongReading() {
        let candidates = [composed("小物半", 6), composed("小物犯", 6), composed("小物判", 6), candidate([("菰野藩", 6)], value: -60), candidate([("薦野藩", 6)], value: -59.5),
                          candidate([("菰野班", 6)], value: -61)]
        #expect(placement.placed(candidates, reading: "こものはんん", isWholeInput: true).map(\.text) == ["小物半", "薦野藩", "菰野藩", "小物犯", "小物判", "菰野班"])
    }

    @Test("短い読みと，文の一部の文節では，動かさない数を分ける")
    func offsetsByLengthAndScope() {
        let short = [composed("A1", 3), composed("B1", 3), composed("C1", 3), candidate([("井殿", 3)], value: -60)]
        #expect(placement.placed(short, reading: "いでん", isWholeInput: true).map(\.text) == ["A1", "B1", "井殿", "C1"])
        #expect(placement.placed(short, reading: "いでん", isWholeInput: false) == short)
        let long = [composed("A1", 5), composed("B1", 5), composed("C1", 5), candidate([("種井戸西", 5)], value: -60)]
        #expect(placement.placed(long, reading: "たねいどに", isWholeInput: false).map(\.text) == ["A1", "B1", "種井戸西", "C1"])
    }

    @Test("第 1 候補が助詞で終わるときは，多めに残す")
    func keepsParticlePhrases() {
        let candidates = [composed("川で", 3, particle: true), composed("側で", 3, particle: true), composed("革で", 3, particle: true), candidate([("河出", 3)], value: -60)]
        #expect(placement.placed(candidates, reading: "かわで", isWholeInput: true) == candidates)
    }

    @Test("1 文字や 2 文字の読み，かなそのもの，読みの一部だけの候補は動かさない")
    func leavesOthers() {
        let short = [composed("A1", 2), composed("B1", 2), composed("C1", 2), candidate([("阿保", 2)])]
        #expect(placement.placed(short, reading: "あお", isWholeInput: true) == short)
        let kana = [composed("A1", 5), composed("B1", 5), candidate([("ふかわまち", 5)]), candidate([("フカワマチ", 5)]), candidate([("布川", 3)])]
        #expect(placement.placed(kana, reading: "ふかわまち", isWholeInput: true) == kana)
    }

    @Test("ふだん使う語は動かさず，まれな語はその最後の語のあとに置く")
    func keepsCommonWords() {
        // 校章 は文の候補として出たので score にはつながりの点が入っていて低いが，辞書の値は高い
        let candidates = [composed("交渉", 5), candidate([("校章", 5)], score: -21, value: -11), composed("高章", 5), candidate([("工廠", 5)], score: -12, value: -12),
                          composed("光章", 5), candidate([("康正", 5)], score: -18.5, value: -60.5), candidate([("光祥", 5)], score: -18, value: -60)]
        #expect(placement.placed(candidates, reading: "こうしょう", isWholeInput: true).map(\.text) == ["交渉", "校章", "高章", "工廠", "光祥", "康正", "光章"])
    }

    @Test("同じ値の語は，元の順のまま移す")
    func keepsOrderOfEqualScores() {
        let candidates = [composed("A1", 5), composed("B1", 5), candidate([("甲", 5)], value: -60), candidate([("乙", 5)], value: -60)]
        #expect(placement.placed(candidates, reading: "あいうえお", isWholeInput: true).map(\.text) == ["A1", "甲", "乙", "B1"])
    }

    @Test("読みを確かめた印の無い語は，値が低くても動かさない")
    func leavesUnverifiedWords() {
        let candidates = [candidate([("株式会社", 8)], value: -8), candidate([("(株)", 8)], value: -12), composed("株式外者", 8), composed("株式外車", 8),
                          candidate([("中央映画貿易", 8)], value: -17.9), candidate([("三星産業貿易", 8)], value: -18), candidate([("銀座農園", 8)], value: -48.75)]
        #expect(placement.placed(candidates, reading: "かぶしきがいしゃ", isWholeInput: true) == candidates)
        let verified = candidates + [candidate([("株式街舎", 8)], value: -60)]
        #expect(placement.placed(verified, reading: "かぶしきがいしゃ", isWholeInput: true).map(\.text)
            == ["株式会社", "(株)", "株式街舎", "株式外者", "株式外車", "中央映画貿易", "三星産業貿易", "銀座農園"])
    }
}
