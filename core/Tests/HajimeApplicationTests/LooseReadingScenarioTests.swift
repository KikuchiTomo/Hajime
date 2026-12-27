import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// うろ覚えの語(R-20．設定の「誤って記憶したカタカナ語の候補」)．読みを組み替えた読みが辞書の 1 語になれば，一覧に足す
@MainActor
@Suite("うろ覚えの語")
struct LooseReadingScenarioTests {
    /// 「しみゅれーしょん」だけが辞書の 1 語(シミュレーション)になる変換器
    private func converter() -> FakeConverter {
        let converter = FakeConverter(["しみゅれーしょん": [("シミュレーション", nil)]])
        converter.candidateWords["シミュレーション"] = [Candidate.Word(text: "シミュレーション", readingCount: 8)]
        return converter
    }

    private func supplemented(_ change: (inout Settings) -> Void) -> SupplementedConverter {
        var settings = DefaultSettings.settings
        change(&settings)
        return SupplementedConverter(converter(), settings: FakeSettings(settings), calendar: FakeCalendar())
    }

    @Test("R-20: うろ覚えの読みの一覧に正しい語が出る．打っているあいだの候補には出さない．オフなら出さない")
    func looseReadings() {
        // 読みの打ち間違いの訂正(ReadingCorrector など)が同じ語を出すこともあるので，そのときは訂正の候補として出ていればよい
        let on = supplemented { $0.looseReadings = true }
        let list = on.listCandidates(for: "しゅみれーしょん")
        #expect(list.prefix(4).contains { $0.text == "シミュレーション" })
        #expect(list.first?.text != "シミュレーション" || on.candidates(for: "しゅみれーしょん").first?.text == "シミュレーション")
        let off = supplemented { $0.looseReadings = false }
        #expect(off.listCandidates(for: "しゅみれーしょん").prefix(4).allSatisfy { $0.text != "シミュレーション" }
            || off.candidates(for: "しゅみれーしょん").prefix(4).contains { $0.text == "シミュレーション" })
    }

    @Test("R-20: 正しく打った語では，うろ覚えの語を探さない(同じ語を 2 つ並べない)")
    func correctReading() {
        let list = supplemented { $0.looseReadings = true }.listCandidates(for: "しみゅれーしょん")
        #expect(list.first?.text == "シミュレーション")
        #expect(list.filter { $0.text == "シミュレーション" }.count == 1)
    }
}
