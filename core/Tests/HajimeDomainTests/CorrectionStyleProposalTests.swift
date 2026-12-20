import HajimeDomain
import Testing

@Suite("書き方の偏りの提案(文脈学習の段 3．R-33)")
struct CorrectionStyleProposalTests {
    /// 送り仮名の語(読み，本則の語幹，許容の語幹，続くかな)
    private static let words: [(reading: String, standard: String, allowed: String, ending: String)] = [
        ("おこな", "行", "行な", "う"), ("あらわ", "表", "表わ", "す"), ("あらわ", "現", "現わ", "れ"),
    ]
    private static let scenes: [CorrectionNeighbor] = [.word("明日の"), .word("今日の"), .word("毎日の")]

    private func ledger(towardAllowed: Bool = true, words: Int = 3, scenes: Int = 3, extra: [CorrectionRecord] = []) -> CorrectionLedger {
        var ledger = CorrectionLedger()
        for word in Self.words.prefix(words) {
            for scene in Self.scenes.prefix(scenes) {
                let record = CorrectionRecord(source: .reselected, reading: word.reading, rejected: towardAllowed ? word.standard : word.allowed,
                                              chosen: towardAllowed ? word.allowed : word.standard, ending: word.ending, previous: scene)
                ledger.record(record, day: 20_000)
            }
        }
        for record in extra { ledger.record(record, day: 20_000) }
        return ledger
    }

    private func proposal(_ ledger: CorrectionLedger, okurigana: OkuriganaStyle = .standard, width: CharacterWidth = .halfwidth,
                          dismissed: Set<CorrectionStyleProposal> = []) -> CorrectionStyleProposal? {
        CorrectionStyleProposal.make(from: ledger, okurigana: okurigana, numberWidth: width) { dismissed.contains($0) }
    }

    @Test("違う 3 つの語が，それぞれ違う 3 つの場面で許容の送り仮名に直されたとき，送り仮名の設定を提案する")
    func proposesOkurigana() {
        #expect(proposal(ledger()) == .okuriganaAllowed)
        #expect(proposal(ledger(towardAllowed: false), okurigana: .allowed) == .okuriganaStandard)
    }

    @Test("語が 2 つだけ，場面が 2 つだけ，今の設定がすでにその書き方，提案を出したあとは，提案しない")
    func staysSilent() {
        #expect(proposal(ledger(words: 2)) == nil)
        #expect(proposal(ledger(scenes: 2)) == nil)
        #expect(proposal(ledger(), okurigana: .allowed) == nil)
        #expect(proposal(ledger(), dismissed: [.okuriganaAllowed]) == nil)
        #expect(proposal(CorrectionLedger()) == nil)
    }

    @Test("逆向きの直しが 1 つでもあれば提案しない")
    func staysSilentOnCounterExample() {
        let back = CorrectionRecord(source: .reselected, reading: "おこな", rejected: "行な", chosen: "行", ending: "う", previous: .word("昨日の"))
        #expect(proposal(ledger(extra: [back])) == nil)
    }

    @Test("書き方の直しでない語は数えない")
    func ignoresOtherCorrections() {
        let other = CorrectionRecord(source: .reselected, reading: "こうえん", rejected: "公園", chosen: "講演", previous: .word("明日の"))
        #expect(CorrectionStyleProposal.kind(of: other) == nil)
        #expect(proposal(ledger(words: 2, extra: [other])) == nil)
    }

    @Test("数字を全角に直すことが 3 語分そろえば，数字の幅を提案する")
    func proposesNumberWidth() {
        var ledger = CorrectionLedger()
        for (reading, digits, full) in [("さん", "3", "３"), ("じゅうに", "12", "１２"), ("ひゃく", "100", "１００")] {
            for scene in Self.scenes {
                ledger.record(CorrectionRecord(source: .reselected, reading: reading, rejected: digits, chosen: full, previous: scene), day: 20_000)
            }
        }
        #expect(proposal(ledger) == .numberFullwidth)
        #expect(proposal(ledger, width: .fullwidth) == nil)
    }
}
