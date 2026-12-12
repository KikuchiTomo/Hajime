import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 確定する文は，見えている文と同じにする．AI モデルが遅い環境では，打っているあいだは速い変換で見せ，AI モデルの変換は止まったあとに求めるので，
/// 止まる前に確定すると 2 つの文が違うことがある．変換して見せた所は変えず，かなのまま見せている所だけを変換する
@MainActor
@Suite("見えている文をそのまま確定する")
struct CommitShownScenarioTests {
    private static func words(_ pairs: [(String, Int)]) -> [Candidate.Word] { pairs.map { Candidate.Word(text: $0.0, readingCount: $0.1) } }

    /// 打っているあいだは「機会を生かしたい」，AI モデルの変換は「機会を活かしたい」
    private static func converter() -> FakeConverter {
        let converter = FakeConverter(["きかいをいかしたい": [("機会を活かしたい", nil)], "きかいをいかしたい。": [("機会を活かしたい。", nil)], "。": [("。", nil)],
                                       "きかいをいかしたいな": [("機会を活かしたいな", nil)], "な": [("な", nil)], "あめ": [("雨", nil)],
                                       "きかいをいかしたいあめ": [("機会を活かしたい飴", nil)], "きょうはあめ": [("今日は雨", nil)]])
        converter.typingTable = ["きかいをいかしたい": [("機会を生かしたい", nil)], "きかいをいかしたい。": [("機会を生かしたい。", nil)],
                                 "きかいをいかしたいな": [("機会を生かしたいな", nil)], "きかいをいかしたいあめ": [("機会を生かしたい雨", nil)]]
        for text in ["機会を生かしたい", "機会を活かしたい"] {
            converter.candidateWords[text] = words([("機会", 3), ("を", 1), (String(text.dropFirst(3)), 5)])
        }
        for (reading, text, count) in [("きかいをいかしたいな", "な", 1), ("きかいをいかしたい。", "。", 1), ("きかいをいかしたいあめ", "飴", 2)] {
            converter.words[reading] = words([("機会", 3), ("を", 1), ("活かしたい", 5), (text, count)])
        }
        converter.trailingWords["機会を生かしたい雨"] = .init(readingCount: 2, textCount: 1)
        converter.trailingWords["今日は雨"] = .init(readingCount: 2, textCount: 1)
        return converter
    }

    private static func harness(_ change: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        change(&settings)
        return Harness(converter: converter(), settings: settings)
    }

    private static let keys = "kikaiwoikasitai"

    @Test("止まる前に Enter を押しても，見えている文を確定し，その文の語を学習に渡す．AI モデルの変換は求めない")
    func enterBeforePause() {
        let harness = Self.harness()
        harness.type(Self.keys)
        #expect(harness.marked.text == "機会を生かしたい")
        harness.press(.enter)
        #expect(harness.committed == "機会を生かしたい")
        #expect(harness.converter.committed.map(\.text) == ["機会を生かしたい"])
        #expect(!harness.converter.requests.contains { $0.reading == "きかいをいかしたい" && !$0.typing })
    }

    @Test("止まって AI モデルの文に替わったあとは，その文を確定する")
    func enterAfterPause() {
        let harness = Self.harness()
        harness.type(Self.keys)
        harness.settle()
        #expect(harness.marked.text == "機会を活かしたい")
        harness.press(.enter)
        #expect(harness.committed == "機会を活かしたい")
    }

    @Test("変換が届くのを待っているあいだの Enter でも，変換して見せた所は変えない")
    func enterWhileWaiting() {
        let harness = Self.harness()
        harness.deferConversions()
        harness.type(Self.keys)
        harness.deliverConversions()
        #expect(harness.marked.text == "機会を生かしたい")
        harness.type("na")
        #expect(harness.marked.text == "機会を生かしたいな")
        harness.press(.enter)
        #expect(harness.committed == "機会を生かしたいな")
    }

    @Test("変換が語の途中まで届いているときは，打ちかけの語だけを変換し直し，その前は見えているまま残す")
    func keepsBeforeUnfinishedWord() {
        let reading = "このへんをさんしょうください"
        let converter = FakeConverter(["このへんをさんしょうくださ": [("この辺を参照くださ", nil)], reading: [("このへんを参照ください", nil)], "ください": [("ください", nil)]])
        converter.supportsDeferring = true
        converter.words[reading] = Self.words([("この", 2), ("辺", 2), ("を", 1), ("参照", 5), ("ください", 4)])
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        let harness = Harness(converter: converter, settings: settings)
        harness.deferConversions()
        harness.type("konohennwosannshoukudasa")
        harness.deliverConversions()
        #expect(harness.marked.text == "この辺を参照くださ")
        harness.type("i")
        #expect(harness.marked.text == "この辺を参照ください")
        harness.press(.enter)
        #expect(harness.committed == "この辺を参照ください")
    }

    @Test("変換が語の途中まで届いたときに確定しても，最後の語を表示と同じ変換で仕上げる(ドメイん にしない)．その前と，見えている表記は変えない")
    func finishesLastWord() {
        let reading = "とったどめいん"
        let converter = FakeConverter(["とったどめい": [("取ったドメイ", nil)], reading: [("取ったドメイン", nil)]])
        converter.typingTable = ["とったどめい": [("撮ったドメイ", nil)], reading: [("撮ったドメイン", nil)]]
        converter.supportsDeferring = true
        converter.words[reading] = Self.words([("取った", 3), ("ドメイン", 4)])
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        let harness = Harness(converter: converter, settings: settings)
        harness.deferConversions()
        harness.type("tottadomei")
        harness.deliverConversions()
        #expect(harness.marked.text == "撮ったドメイ")
        harness.type("nn")
        harness.press(.enter)
        #expect(harness.committed == "撮ったドメイン")
    }

    @Test("見せた所の終わりが語の途中で，残せる語が無ければ，読み全体を変換する(船えn → 千円)")
    func reconvertsUnfinishedWord() {
        let converter = FakeConverter(["せんえ": [("船絵", nil)], "せんえん": [("千円", nil)], "えん": [("塩", nil)]])
        converter.trailingWords["船絵"] = .init(readingCount: 1, textCount: 1)
        converter.words["せんえん"] = Self.words([("千円", 4)])
        var settings = DefaultSettings.settings
        settings.liveConversion = true
        let harness = Harness(converter: converter, settings: settings)
        harness.type("sennen")
        harness.press(.enter)
        #expect(harness.committed == "千円")
    }

    @Test("すぐ Space を押したあとの Enter は，Space のあとに見えている文を確定する")
    func spaceThenEnter() {
        let harness = Self.harness()
        harness.type(Self.keys)
        harness.press(.space)
        let shown = harness.marked.text
        harness.press(.enter)
        #expect(harness.committed == shown)
    }

    @Test("句読点で確定する設定でも，見えていた文に句点を付けて確定する")
    func punctuationCommits() {
        let harness = Self.harness { $0.punctuationCommits = true }
        harness.type(Self.keys)
        harness.type(".")
        #expect(harness.committed == "機会を生かしたい。")
    }

    @Test("別の入力欄に移ったときも，見えている文を確定する")
    func leavingField() {
        let harness = Self.harness()
        harness.type(Self.keys)
        let committed = harness.session.deactivate().compactMap { if case .commit(let text) = $0 { text } else { nil } }.joined()
        #expect(committed == "機会を生かしたい")
    }

    @Test("かなのまま見せている末尾の語は，Enter で変換する．その前の，変換して見せた所は変えない")
    func convertsOnlyHeldWord() {
        let short = Self.harness()
        short.type("kyouhaame")
        #expect(short.marked.text == "今日はあめ")
        short.press(.enter)
        #expect(short.committed == "今日は雨")

        let long = Self.harness()
        long.type(Self.keys + "ame")
        #expect(long.marked.text == "機会を生かしたいあめ")
        long.press(.enter)
        #expect(long.committed == "機会を生かしたい雨")
    }
}
