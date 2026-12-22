import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 直した変換を，前後の語が同じときに先に出す(文脈学習．R-33)．打つ・Space・Esc・Backspace・ライブ変換・確定・確定の取り消しで食い違わないこと
@Suite("文脈学習を変換に使う")
@MainActor
struct ContextLearningScenarioTests {
    private static func word(_ text: String, _ count: Int) -> Candidate.Word { Candidate.Word(text: text, readingCount: count) }

    /// 「はしをわたる」→「端を渡る」，「はしをもつ」→「端を持つ」と変換する変換器
    private static func converter() -> FakeConverter {
        let converter = FakeConverter([
            "はしをわたる": [("端を渡る", nil)], "はしをもつ": [("端を持つ", nil)], "はしを": [("端を", nil), ("橋を", nil), ("箸を", nil)], "はし": [("端", nil), ("橋", nil)],
            "わたる": [("渡る", nil)], "もつ": [("持つ", nil)],
        ])
        converter.candidateWords = [
            "端を渡る": [word("端", 2), word("を", 1), word("渡る", 3)], "端を持つ": [word("端", 2), word("を", 1), word("持つ", 2)],
            "端を": [word("端", 2), word("を", 1)], "橋を": [word("橋", 2), word("を", 1)], "箸を": [word("箸", 2), word("を", 1)],
            "端": [word("端", 2)], "橋": [word("橋", 2)], "渡る": [word("渡る", 3)], "持つ": [word("持つ", 2)],
        ]
        return converter
    }

    private static func harness(_ adjust: (inout Settings) -> Void = { _ in }) -> Harness {
        var settings = DefaultSettings.settings
        settings.contextLearning = true
        adjust(&settings)
        return Harness(converter: converter(), settings: settings, calendar: FakeCalendar(), learnsContext: true)
    }

    /// 読みを打って Space で変換し，先頭の文節の候補を downs 個先に選び直して確定する
    private static func commit(_ harness: Harness, _ keys: String, downs: Int = 0) {
        harness.type(keys)
        harness.press(.space)
        while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
        for _ in 0..<downs { harness.press(.space) }
        harness.press(.enter)
    }

    /// 打鍵が止まったときのライブ変換の表示と，Space で変換した直後の文
    private static func shown(_ harness: Harness, _ keys: String) -> (live: String, converted: String) {
        harness.type(keys)
        harness.settle()
        let live = harness.marked.text
        harness.press(.space)
        let converted = harness.marked.text
        harness.press(.escape)
        harness.press(.escape)
        if !harness.marked.text.isEmpty { harness.press(.escape) }
        return (live, converted)
    }

    @Test("1 回直すと，次から同じ場面ではライブ変換でも Space でも直した表記が出る．後ろの語が違う文は変わらない")
    func learnsFromOneCorrection() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        #expect(harness.committed == "橋を渡る")
        #expect(harness.corrections.ledger.records.map(\.next) == [.word("を渡")])
        let same = Self.shown(harness, "hashiwowataru")
        #expect(same.live == "橋を渡る")
        #expect(same.converted == "橋を渡る")
        let other = Self.shown(harness, "hashiwomotu")
        #expect(other.live == "端を持つ")
        #expect(other.converted == "端を持つ")
    }

    @Test("直した表記が出たあと，Backspace で消して打ち直しても，Esc で読みに戻してから変換しても同じ表記になる")
    func staysConsistentWhileEditing() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.type("hashiwowataru")
        harness.settle()
        harness.press(.backspace)
        harness.type("ru")
        harness.settle()
        #expect(harness.marked.text == "橋を渡る")
        harness.press(.space)
        harness.press(.escape)
        harness.press(.space)
        #expect(harness.marked.text == "橋を渡る")
        harness.press(.enter)
        #expect(harness.committed == "橋を渡る橋を渡る")
        // そのまま確定しても回数は増えない(自分で出した表記で学習を強めない)
        #expect(harness.corrections.ledger.records.map(\.chosenCount) == [1])
    }

    @Test("元の表記は 2 番目の候補に残る．元の表記に戻して確定すると，その場面の直しを消し，次から元の表記が出る")
    func revertsWhenCorrectedBack() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.type("hashiwowataru")
        harness.press(.space)
        while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
        #expect(harness.focusedAlternatives?.prefix(2) == ["橋を", "端を"])
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "橋を渡る端を渡る")
        #expect(harness.corrections.ledger.isEmpty)
        #expect(Self.shown(harness, "hashiwowataru").converted == "端を渡る")
    }

    @Test("直した表記が出たあと，さらに別の表記に直すと，次からは新しい表記が出る")
    func replacesWithAnotherChoice() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        // 「橋を」「端を」「箸を」の順に並ぶ
        Self.commit(harness, "hashiwowataru", downs: 2)
        #expect(harness.committed == "橋を渡る箸を渡る")
        #expect(harness.corrections.ledger.records.map(\.rejected) == ["端"])
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["箸"])
        #expect(Self.shown(harness, "hashiwowataru").converted == "箸を渡る")
    }

    @Test("選び直した語は，違う場面で直しがそろうまで変換エンジンに学ばせない．文脈学習を切れば，今までどおり語ごとに学ばせる")
    func holdsEngineLearning() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        #expect(harness.converter.committed.isEmpty)
        #expect(harness.converter.committedWithoutLearning.map(\.text) == ["橋を", "渡る"])
        // 選び直した所のある入力は，全体も学ばせない
        #expect(harness.converter.learnedPhrases.isEmpty)
        // 記録から出した文節をそのまま確定しても，まだ学ばせない
        Self.commit(harness, "hashiwowataru")
        #expect(harness.converter.committed.isEmpty)
        for scene in ["長い", "赤い"] {
            harness.corrections.update {
                $0.record(CorrectionRecord(source: .reselected, reading: "はし", rejected: "端", chosen: "橋", ending: "を", previous: .word(scene), next: .unclear), day: 1)
            }
        }
        Self.commit(harness, "hashiwowataru")
        #expect(harness.converter.committed.map(\.text) == ["橋を"])

        let plain = Self.harness { $0.contextLearning = false }
        Self.commit(plain, "hashiwowataru", downs: 1)
        #expect(plain.converter.committed.map(\.text) == ["橋を", "渡る"])
        #expect(plain.converter.learnedPhrases.isEmpty)
    }

    @Test("第 1 候補のまま確定した文は，短い語を 1 つずつではなく，全体を 1 つの語句として学ばせる")
    func teachesPhrases() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru")
        #expect(harness.converter.committed.isEmpty)
        #expect(harness.converter.learnedPhrases == ["端を渡る"])
        // ライブ変換のまま Enter で確定しても同じ
        harness.type("hashiwomotu")
        harness.settle()
        harness.press(.enter)
        #expect(harness.converter.committed.isEmpty)
        #expect(harness.converter.learnedPhrases == ["端を渡る", "端を持つ"])
    }

    @Test("確定を取り消すと直しの記録も戻り，次の変換は元の表記に戻る．戻した直しも，取り消せば戻る")
    func undoRestoresRecords() {
        let harness = Self.harness()
        harness.context.precedingText = ""
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.context.precedingText = harness.committed
        harness.press(.backspace, .control)
        #expect(harness.corrections.ledger.isEmpty)
        harness.press(.enter)
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["橋"])
        harness.context.precedingText = ""
        // 直しを消す確定を取り消すと，消した行が戻る
        Self.commit(harness, "hashiwowataru", downs: 1)
        #expect(harness.corrections.ledger.isEmpty)
        harness.context.precedingText = "端を渡る"
        harness.press(.backspace, .control)
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["橋"])
    }

    @Test("別の場面で退けた表記のまま確定すると，使い分けている印を付ける．ライブ変換のまま Enter で確定しても付ける")
    func marksKeptUse() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.type("hashiwomotu")
        harness.settle()
        harness.press(.enter)
        #expect(harness.committed == "橋を渡る端を持つ")
        #expect(harness.corrections.ledger.records.map(\.keptCount) == [1])
        #expect(Self.shown(harness, "hashiwowataru").converted == "橋を渡る")
    }

    @Test("文脈学習を切ると変換に使わない．学習が無効のときと，学習を使わずに変換するときも使わない．読むだけなら使うが，書かない")
    func followsSettings() throws {
        let harness = Self.harness { $0.keymap = KeymapPreset.windows.keymap }
        Self.commit(harness, "hashiwowataru", downs: 1)
        try harness.settings.update { $0.contextLearning = false }
        #expect(Self.shown(harness, "hashiwowataru").converted == "端を渡る")
        try harness.settings.update { $0.contextLearning = true }
        harness.type("hashiwowataru")
        harness.press(.function(2))
        #expect(harness.marked.text == "端を渡る")
        harness.press(.enter)
        #expect(harness.corrections.ledger.records.map(\.keptCount) == [0])
        try harness.settings.update { $0.learning = .readOnly }
        #expect(Self.shown(harness, "hashiwowataru").converted == "橋を渡る")
        Self.commit(harness, "hashiwowataru", downs: 1)
        try harness.settings.update { $0.learning = .disabled }
        #expect(Self.shown(harness, "hashiwowataru").converted == "端を渡る")
        try harness.settings.update { $0.learning = .enabled }
        #expect(harness.corrections.ledger.records.count == 1)
    }

    @Test("学習から削除すると，次から元の表記に戻る")
    func forgets() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.type("hashiwowataru")
        harness.press(.space)
        while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
        harness.press(.backspace, .control)
        #expect(harness.corrections.ledger.isEmpty)
    }

    @Test("記録から先頭に出した候補には「前に選択」と添える")
    func marksRecalledCandidate() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        for (keys, note) in [("hashiwowataru", "前に選択"), ("hashiwomotu", nil)] as [(String, String?)] {
            harness.type(keys)
            harness.press(.space)
            while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
            #expect(harness.lattice?.columns.first?.alternativeNotes.first == .some(note))
            for _ in 0..<3 { harness.press(.escape) }
        }
    }

    @Test("記録から先頭に出した候補には，選んだ回数と最後に使った日を理由として添える．ほかの文と，ほかの候補には添えない")
    func explainsRecalledCandidate() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        for (keys, detail) in [("hashiwowataru", "1 回選択・今日"), ("hashiwomotu", nil)] as [(String, String?)] {
            harness.type(keys)
            harness.press(.space)
            while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
            let details = harness.lattice?.columns.first?.alternativeDetails
            #expect(details?.first ?? nil == detail)
            #expect(details?.dropFirst().allSatisfy { $0 == nil } ?? true)
            for _ in 0..<3 { harness.press(.escape) }
        }
    }

    @Test("理由の言い方は，日数が 0 と 1 のときは今日と昨日にする")
    func recalledDetailWording() {
        #expect(CandidatePanel.recalledDetail(count: 3, daysAgo: 0) == "3 回選択・今日")
        #expect(CandidatePanel.recalledDetail(count: 1, daysAgo: 1) == "1 回選択・昨日")
        #expect(CandidatePanel.recalledDetail(count: 12, daysAgo: 30) == "12 回選択・30 日前")
    }

    @Test("記録から候補を先に出した最初の 1 回だけ，学習がオンであることと止め方・消し方を案内する．読みや表記は含めない")
    func introducesLearningOnce() {
        let harness = Self.harness()
        Self.commit(harness, "hashiwowataru", downs: 1)
        // 直した直後(記録から出していない)は案内しない
        #expect(!harness.corrections.learningNoticeShown)
        harness.type("hashiwowataru")
        harness.press(.space)
        let note = harness.lattice?.note
        #expect(note?.title.contains("学習を一時停止") == true)
        #expect(note?.keyAction == "学習から削除")
        #expect(note?.text.contains("端") == false && note?.text.contains("渡") == false)
        #expect(harness.corrections.learningNoticeShown)
        for _ in 0..<3 { harness.press(.escape) }
        // 2 回目からは出さない
        harness.type("hashiwowataru")
        harness.press(.space)
        #expect(harness.lattice?.note == nil)
    }

    @Test("送り仮名を許容の形に直すことが 3 語分そろったら，次に分岐図を出すとき 1 回だけ設定の変更を提案する．読みや表記は含めず，設定は変えない")
    func proposesStyleOnce() {
        let harness = Self.harness()
        harness.corrections.update { ledger in
            for (reading, standard, allowed, ending) in [("おこな", "行", "行な", "う"), ("あらわ", "表", "表わ", "す"), ("あらわ", "現", "現わ", "れ")] {
                for scene in ["明日の", "今日の", "毎日の"] {
                    ledger.record(CorrectionRecord(source: .reselected, reading: reading, rejected: standard, chosen: allowed, ending: ending, previous: .word(scene)), day: 20_000)
                }
            }
        }
        Self.commit(harness, "hashiwowataru", downs: 1)
        harness.type("hashiwomotu")
        harness.press(.space)
        #expect(harness.lattice?.note?.title.contains("「送り仮名」") == true)
        // 「行なう」は決まった例なので，ほかの 2 語と読みで確かめる
        for word in ["おこな", "あらわ", "表", "現"] { #expect(harness.lattice?.note?.text.contains(word) == false) }
        #expect(harness.settings.current.okuriganaStyle == .standard)
        #expect(harness.corrections.shownProposals == [.okuriganaAllowed])
        for _ in 0..<3 { harness.press(.escape) }
        harness.type("hashiwomotu")
        harness.press(.space)
        #expect(harness.lattice?.note == nil)
    }

    @Test("記録から出していない変換では案内を出さず，案内を出したことも覚えない")
    func staysSilentWithoutRecall() {
        let harness = Self.harness()
        harness.type("hashiwomotu")
        harness.press(.space)
        #expect(harness.lattice?.note == nil)
        #expect(!harness.corrections.learningNoticeShown)
    }

    @Test("先頭の文節だけを確定しても，後ろの語と一緒に記録する")
    func recordsPartialCommit() {
        let harness = Self.harness { $0.keymap = KeymapPreset.windows.keymap }
        harness.type("hashiwowataru")
        harness.press(.space)
        while harness.lattice?.columns.first?.isFocused == false { harness.press(.left) }
        harness.press(.space)
        harness.press(.down, .control)
        #expect(harness.committed == "橋を")
        #expect(harness.corrections.ledger.records.map(\.next) == [.word("を渡")])
        harness.press(.enter)
        #expect(harness.committed == "橋を渡る")
        #expect(harness.corrections.ledger.records.map(\.chosen) == ["橋"])
    }

    @Test("名前を 1 回直すと，別の文で打ったときも直した名前が出る．別の文で元の名前に戻すと，すぐ広げなくなる")
    func spreadsNames() {
        let harness = Self.harness()
        func name(_ text: String) -> Candidate.Word { Candidate.Word(text: text, readingCount: 4, nameKind: .person) }
        harness.converter.table["さいとうさん"] = [("斉藤さん", nil), ("齋藤さん", nil)]
        harness.converter.table["さいとうがくる"] = [("斉藤が来る", nil)]
        harness.converter.table["さいとうが"] = [("斉藤が", nil), ("齋藤が", nil)]
        harness.converter.table["くる"] = [("来る", nil)]
        harness.converter.candidateWords["斉藤さん"] = [name("斉藤"), Self.word("さん", 2)]
        harness.converter.candidateWords["齋藤さん"] = [name("齋藤"), Self.word("さん", 2)]
        harness.converter.candidateWords["斉藤が来る"] = [name("斉藤"), Self.word("が", 1), Self.word("来る", 2)]
        harness.converter.candidateWords["斉藤が"] = [name("斉藤"), Self.word("が", 1)]
        harness.converter.candidateWords["齋藤が"] = [name("齋藤"), Self.word("が", 1)]
        harness.converter.candidateWords["来る"] = [Self.word("来る", 2)]
        Self.commit(harness, "saitousan", downs: 1)
        #expect(harness.committed == "齋藤さん")
        let other = Self.shown(harness, "saitougakuru")
        #expect(other.live == "齋藤が来る")
        #expect(other.converted == "齋藤が来る")
        Self.commit(harness, "saitougakuru", downs: 1)
        #expect(harness.committed == "齋藤さん斉藤が来る")
        #expect(Self.shown(harness, "saitougakuru").converted == "斉藤が来る")
    }

    @Test("文節ごとに確定していく打ち方でも，前に確定した語が同じなら使う．アプリの文字は記録に残さず，覚えない欄で打った文字も使わない")
    func learnsAcrossCommits() {
        let harness = Self.harness()
        harness.converter.table["ながい"] = [("長い", nil)]
        harness.context.precedingText = ""
        Self.commit(harness, "nagai")
        harness.context.precedingText = "長い"
        Self.commit(harness, "hashiwo", downs: 1)
        #expect(harness.committed == "長い橋を")
        #expect(harness.corrections.ledger.records.map(\.previous) == [.word("長い")])
        // 打っていない文字(アプリの文書)でも，同じ語のあとなら使う
        harness.context.precedingText = "とても長い"
        #expect(Self.shown(harness, "hashiwo").converted == "橋を")
        harness.context.precedingText = "赤い"
        #expect(Self.shown(harness, "hashiwo").converted == "端を")
        // 打っていない文字のあとの直しには，その文字を残さない
        Self.commit(harness, "hashiwo", downs: 1)
        #expect(harness.corrections.ledger.records.map(\.previous) == [.word("長い"), .edge])
        // 覚えない欄で打った文字は，あとの直しにも残さない
        harness.context.isPrivate = true
        harness.context.precedingText = ""
        Self.commit(harness, "nagai")
        harness.context.isPrivate = false
        harness.context.precedingText = "長い"
        harness.corrections.removeAll()
        Self.commit(harness, "hashiwo", downs: 1)
        #expect(harness.corrections.ledger.records.map(\.previous) == [.edge])
    }

    @Test("文全体の一覧で候補を選んで確定しても，違う語だけを記録する")
    func recordsFromList() {
        let harness = Self.harness { $0.candidatePresentation = .list }
        harness.converter.table["はしをわたる"] = [("端を渡る", nil), ("橋を渡る", nil)]
        harness.converter.candidateWords["橋を渡る"] = [Self.word("橋", 2), Self.word("を", 1), Self.word("渡る", 3)]
        harness.type("hashiwowataru")
        harness.press(.space)
        harness.press(.space)
        harness.press(.enter)
        #expect(harness.committed == "橋を渡る")
        let record = harness.corrections.ledger.records.first
        #expect(record?.reading == "はし")
        #expect(record?.next == .word("を渡"))
        #expect(Self.shown(harness, "hashiwowataru").converted == "橋を渡る")
    }
}
