import HajimeDomain
import Testing

/// 直した変換の記録を，次の変換の文に当てる(文脈学習．R-33)
@Suite("直した変換を当てる場面(R-33)")
struct CorrectionIndexTests {
    /// 「読み:表記 読み:表記」の形で書いた文を，語の並びを持つ候補にする
    private static func sentence(_ text: String) -> (candidate: Candidate, reading: String) {
        let words = text.split(separator: " ").map { part in
            let sides = part.split(separator: ":").map(String.init)
            return (reading: sides[0], text: sides[sides.count - 1])
        }
        let reading = words.map(\.reading).joined()
        return (Candidate(text: words.map(\.text).joined(), readingCount: reading.count, origin: .engine(id: 1),
                          words: words.map { Candidate.Word(text: $0.text, readingCount: $0.reading.count) }), reading)
    }

    /// shown を committed に直した記録
    private static func correct(_ ledger: inout CorrectionLedger, _ shown: String, _ committed: String, day: Int = 1) {
        let before = sentence(shown), after = sentence(committed)
        for change in CorrectionDiff.changes(from: AlignedConversion.pieces(of: before.candidate), to: AlignedConversion.pieces(of: after.candidate), reading: before.reading) {
            ledger.record(CorrectionRecord(change, source: .reselected), day: day)
        }
    }

    private static func convert(_ text: String, with ledger: CorrectionLedger, leading: String = "") -> String {
        let (candidate, reading) = sentence(text)
        return (CorrectionIndex(ledger).corrected(candidate, reading: reading, leading: leading) ?? candidate).text
    }

    @Test("文節の違う部分だけを，続くかな・前後の語と一緒に取り出す", arguments: [
        ("こたえ:答え が あい:会い ます", "こたえ:答え が あい:合い ます", "あ", "会", "合", "い", CorrectionNeighbor.word("答えが"), CorrectionNeighbor.weak("います")),
        ("はし:端 を わたる:渡る", "はし:橋 を わたる:渡る", "はし", "端", "橋", "を", .edge, .word("を渡")),
        ("それは できる:出来る", "それは できる:できる", "でき", "出来", "でき", "る", .weak("それは"), .edge),
        ("わたし:私 は かいとう:解答 を まつ:待つ", "わたし:私 は かいとう:回答 を まつ:待つ", "かいとう", "解答", "回答", "を", .weak("私は"), .word("を待")),
        ("かいとう:解答", "かいとう:回答", "かいとう", "解答", "回答", "", .edge, .edge),
        ("とうきょうと:東京都 の ちじ:知事 が はなす:離す 。", "とうきょうと:東京都 の ちじ:知事 が はなす:話す 。", "はな", "離", "話", "す", .word("知事が"), .edge),
    ])
    func extractsWord(shown: String, committed: String, reading: String, rejected: String, chosen: String, ending: String,
                      previous: CorrectionNeighbor, next: CorrectionNeighbor) {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, shown, committed)
        #expect(ledger.records.count == 1)
        let record = ledger.records.first
        #expect(record?.reading == reading)
        #expect(record?.rejected == rejected)
        #expect(record?.chosen == chosen)
        #expect(record?.ending == ending)
        #expect(record?.previous == previous)
        #expect(record?.next == next)
    }

    @Test("文節の長さを変えて直したときは，区切りのそろう所までをまとめて 1 つの直しにする")
    func extractsResizedSpan() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "きょうは:教は いしゃ:医者 に いく:行く", "きょう:今日 はいしゃ:歯医者 に いく:行く")
        #expect(ledger.records.map(\.reading) == ["きょうはいしゃ"])
        #expect(ledger.records.map(\.chosen) == ["今日歯医者"])
        #expect(Self.convert("きょうは:教は いしゃ:医者 に いく:行く", with: ledger) == "今日歯医者に行く")
    }

    @Test("区切りの分からない文は，もう一方の文と前後の同じ部分で切って，違う語だけを取り出す")
    func extractsFromWholeText() {
        let shown = Self.sentence("ながい:長い はし:端 を わたる:渡る")
        let pieces = AlignedConversion.pieces(of: shown.candidate), whole = [AlignedConversion.Piece(text: "長い橋を渡る", readingCount: shown.reading.count)]
        let change = CorrectionDiff.changes(from: pieces, to: whole, reading: shown.reading).first
        #expect(change?.reading == "はし")
        #expect(change?.chosen == "橋")
        #expect(change?.previous == .word("長い"))
        #expect(change?.next == .word("を渡"))
        #expect(CorrectionDiff.changes(from: pieces, to: pieces, reading: shown.reading).isEmpty)
    }

    @Test("1 回の直しは，前か後ろの語が同じ文でだけ使う")
    func appliesInSameScene() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "きかい:機会 を うごかす:動かす", "きかい:機械 を うごかす:動かす")
        // 後ろの語が同じ
        #expect(Self.convert("あの きかい:機会 を うごかす:動かす ひと:人", with: ledger) == "あの機械を動かす人")
        // 後ろの語が違う．間のかなが違う
        #expect(Self.convert("きかい:機会 を まつ:待つ", with: ledger) == "機会を待つ")
        #expect(Self.convert("きかい:機会 に うごく:動く", with: ledger) == "機会に動く")
        #expect(Self.convert("きかい:機会", with: ledger) == "機会")
        // 別の語の一部には当てない
        #expect(Self.convert("きかいきんとう:機会均等 を うごかす:動かす", with: ledger) == "機会均等を動かす")
    }

    @Test("同じ場面なら，変換した表記が退けた表記と違っていても，選んだ表記にする")
    func appliesToOtherHomophones() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "これ を こうぎ:講義 と かいしゃく:解釈", "これ を こうぎ:抗議 と かいしゃく:解釈")
        #expect(Self.convert("これ を こうぎ:広義 と かいしゃく:解釈", with: ledger) == "これを抗議と解釈")
        #expect(Self.convert("これ を こうぎ:広義 と よぶ:呼ぶ", with: ledger) == "これを広義と呼ぶ")
    }

    @Test("隣り合う語をどちらも直した文でも，次から両方が直る．片方だけが同じ文では，場面の合う直しだけを当てる")
    func appliesNeighboringCorrections() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "ぼん:本 に かえら:帰ら ず", "ぼん:盆 に かえら:返ら ず")
        #expect(ledger.records.map(\.chosen) == ["盆", "返"])
        #expect(Self.convert("ぼん:本 に かえら:帰ら ず", with: ledger) == "盆に返らず")
        #expect(Self.convert("いえ:家 に かえら:帰ら ず", with: ledger) == "家に帰らず")
        #expect(Self.convert("ぼん:本 に のる:乗る", with: ledger) == "本に乗る")
    }

    @Test("かなの語は，語の並びの途中から始まっていても，前の語が同じなら直す")
    func appliesInsideKana() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "じかん:時間 が かかります:かかります", "じかん:時間 が かかります:掛かります")
        #expect(Self.convert("ながい:長い じかん:時間 がかかります:がかかります", with: ledger) == "長い時間が掛かります")
        #expect(Self.convert("おかね:お金 がかかります:がかかります", with: ledger) == "お金がかかります")
    }

    @Test("文節の中の，変わっていない漢字の語は，語の並びが分かれば鍵に入れない")
    func extractsWordInsideClause() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "え:絵 を みる:見る たび:たび に", "え:絵 を みる:見る たび:度 に")
        #expect(ledger.records.map(\.reading) == ["たび"])
        #expect(ledger.records.map(\.previous) == [.word("見る")])
        #expect(Self.convert("ほし:星 を みる:見る たび:たび に", with: ledger) == "星を見る度に")
    }

    @Test("かなだけの語と，「は」「も」で受けた話題は，前と後ろの両方がそろったときだけ同じ場面とみる")
    func needsBothWeakNeighbors() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "わたし:私 は あう:会う", "わたし:私 は あう:合う")
        #expect(ledger.records.map(\.previous) == [.weak("私は")])
        #expect(Self.convert("わたし:私 は あう:会う", with: ledger) == "私は合う")
        #expect(Self.convert("わたし:私 は あう:会う ひと:人", with: ledger) == "私は会う人")
        #expect(Self.convert("かれ:彼 は あう:会う", with: ledger) == "彼は会う")
        // 隣が記号なら手がかりが無いので，場面では使わない
        var unclear = CorrectionLedger()
        Self.correct(&unclear, "みず:水 は 、:、 あたたか:温か かった", "みず:水 は 、:、 あたたか:暖か かった")
        #expect(unclear.records.map(\.previous) == [.unclear])
        #expect(Self.convert("みず:水 は 、:、 あたたか:温か かった", with: unclear) == "水は、温かかった")
    }

    @Test("1 語だけの入力の直しは，1 語だけの入力でだけ使う．前にアプリの文字があれば 2 回そろうまで使わない")
    func appliesAlone() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "かいとう:解答", "かいとう:回答")
        #expect(Self.convert("かいとう:解答", with: ledger) == "回答")
        #expect(Self.convert("かいとう:解答 を", with: ledger) == "回答を")
        #expect(Self.convert("かいとう:解答 を みる:見る", with: ledger) == "解答を見る")
        #expect(Self.convert("かいとう:解答", with: ledger, leading: "前の文の") == "解答")
        Self.correct(&ledger, "かいとう:解答", "かいとう:回答")
        #expect(Self.convert("かいとう:解答", with: ledger, leading: "前の文の") == "回答")
    }

    /// 「頂く」を「いただく」に，違う 3 つの場面で直した記録
    private static func notation() -> CorrectionLedger {
        var ledger = CorrectionLedger()
        for scene in ["おちゃ:お茶 を", "しょるい:書類 を", "じかん:時間 を"] { correct(&ledger, "\(scene) いただく:頂く", "\(scene) いただく:いただく") }
        return ledger
    }

    @Test("文節ごとに確定していく打ち方でも，入力の前の語が同じなら使う．アプリから受け取っただけの文字は記録に残さない")
    func appliesAcrossCommits() {
        let shown = Self.sentence("かいとう:解答 を"), committed = Self.sentence("かいとう:回答 を")
        func ledger(typedBefore: String) -> CorrectionLedger {
            var ledger = CorrectionLedger()
            for change in CorrectionDiff.changes(from: AlignedConversion.pieces(of: shown.candidate), to: AlignedConversion.pieces(of: committed.candidate),
                                                 reading: shown.reading, typedBefore: typedBefore) {
                ledger.record(CorrectionRecord(change, source: .reselected), day: 1)
            }
            return ledger
        }
        let typed = ledger(typedBefore: "これは質問の")
        #expect(typed.records.map(\.previous) == [.word("質問の")])
        #expect(Self.convert("かいとう:解答 を", with: typed, leading: "前の質問の") == "回答を")
        #expect(Self.convert("しつもん:質問 の かいとう:解答 を", with: typed) == "質問の回答を")
        #expect(Self.convert("かいとう:解答 を", with: typed, leading: "試験の") == "解答を")
        #expect(Self.convert("かいとう:解答 を", with: typed) == "解答を")
        #expect(ledger(typedBefore: "").records.map(\.previous) == [.edge])
    }

    @Test("漢字とかなの書き方の直しは，違う 3 つの場面でそろえば，その語のすべての場面で使う．活用しても使う")
    func spreadsNotation() {
        var ledger = CorrectionLedger()
        for (count, scene) in ["こまった:困った", "ねる:寝る", "でかける:出かける"].enumerated() {
            #expect(Self.convert("よむ:読む とき:時 に", with: ledger) == "読む時に", "\(count) 回目の前")
            Self.correct(&ledger, "\(scene) とき:時 に", "\(scene) とき:とき に")
        }
        #expect(Self.convert("よむ:読む とき:時 に", with: ledger) == "読むときに")
        #expect(Self.convert("しごと:仕事 を いただい:頂い た", with: Self.notation()) == "仕事をいただいた")
    }

    @Test("同じ場面の直しは，何回しても 1 つの場面と数える")
    func countsScenes() {
        var ledger = CorrectionLedger()
        for day in 1...5 { Self.correct(&ledger, "おちゃ:お茶 を いただく:頂く", "おちゃ:お茶 を いただく:いただく", day: day) }
        #expect(Self.convert("しごと:仕事 を いただく:頂く", with: ledger) == "仕事を頂く")
    }

    @Test("退けた表記のまま確定したことか，戻したことがあれば，すべての場面には広げない．同じ場面では使う")
    func keepsDistinctUses() {
        let ledger = Self.notation()
        for change in [\CorrectionRecord.keptCount, \CorrectionRecord.revertedCount] {
            var marked = ledger
            var row = marked.records[0]
            row[keyPath: change] = 1
            marked.change(marked.records[0], to: row)
            #expect(Self.convert("しごと:仕事 を いただく:頂く ひ:日", with: marked) == "仕事を頂く日")
            #expect(Self.convert("おちゃ:お茶 を いただく:頂く", with: marked) == "お茶をいただく")
        }
        // 退けた表記のままの文から，印を付ける行が求まる
        let kept = Self.sentence("いただき:頂き に のぼる:登る")
        #expect(AlignedConversion(kept.candidate, reading: kept.reading).map { CorrectionIndex(ledger).kept(in: $0).count } == 3)
    }

    @Test("漢字どうしの直し(同音の語)と 1 字の読みの語は，何回直しても，ほかの場面には広げない")
    func keepsHomophones() {
        var ledger = CorrectionLedger()
        for scene in ["あたらしい:新しい", "おおきな:大きな", "ふるい:古い", "あおい:青い", "たかい:高い"] {
            Self.correct(&ledger, "\(scene) きかい:機会 が", "\(scene) きかい:機械 が")
            Self.correct(&ledger, "\(scene) め:目 が", "\(scene) め:め が")
        }
        #expect(Self.convert("しろい:白い きかい:機会 が", with: ledger) == "白い機会が")
        #expect(Self.convert("しろい:白い め:目 が", with: ledger) == "白い目が")
        #expect(Self.convert("ふるい:古い きかい:機会 が", with: ledger) == "古い機械が")
    }

    @Test("活用で形が変わる直しは，続くかなが同じときだけ使う．かなの並びは，語の頭でだけ当てる")
    func respectsEndings() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "いえ:家 に かえる:変える", "いえ:家 に かえる:帰る")
        #expect(Self.convert("いえ:家 に かえる:変える ひ:日", with: ledger) == "家に帰る日")
        #expect(Self.convert("いえ:家 に かえた:変えた", with: ledger) == "家に変えた")
        var kana = CorrectionLedger()
        Self.correct(&kana, "ほん:本 を ください:ください", "ほん:本 を ください:下さい")
        #expect(Self.convert("ほん:本 を ください:ください ね", with: kana) == "本を下さいね")
        #expect(Self.convert("ほん:本 を おください:おください", with: kana) == "本をおください")
    }

    @Test("同じ場面の直しが 2 つあれば，最後に使った方にする")
    func prefersLatest() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "かいとう:解答", "かいとう:回答", day: 1)
        Self.correct(&ledger, "かいとう:解答", "かいとう:解凍", day: 2)
        #expect(Self.convert("かいとう:解答", with: ledger) == "解凍")
    }

    @Test("替えた候補は，語の並びと末尾の語もそろい，エンジンの学習には渡らない")
    func keepsWords() throws {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "はし:端 を わたる:渡る", "はし:橋 を わたる:渡る")
        var (candidate, reading) = Self.sentence("ながい:長い はしを:端を わたる:渡る")
        candidate.trailingWord = Candidate.TrailingWord(readingCount: 3, textCount: 2)
        let corrected = try #require(CorrectionIndex(ledger).corrected(candidate, reading: reading))
        #expect(corrected.text == "長い橋を渡る")
        #expect(corrected.words.map(\.text) == ["長い", "橋を", "渡る"])
        #expect(corrected.words.map(\.readingCount) == [3, 3, 3])
        #expect(corrected.trailingWord == candidate.trailingWord)
        #expect(!corrected.isLearnable)
        // 語の並びの無い候補は，読みのどこに当たるか分からないので替えない
        candidate.words = []
        #expect(CorrectionIndex(ledger).corrected(candidate, reading: reading) == nil)
    }

    @Test("記録が上限まで埋まっていても，文に当てる時間は短い(打鍵ごとに行うため)")
    func isFastWithFullLedger() {
        // すべての行の読みの頭が文の語と同じで，文の語と同じ読みの行も多い場合
        var ledger = CorrectionLedger()
        let kana = Array("あいうえおかきくけこさしすせそたちつてとなにぬねの")
        for index in 0..<DefaultSettings.maximumCorrectionRecords {
            let reading = "は" + (index % 20 == 0 ? "し" : String(kana[index % kana.count]) + String(kana[index / kana.count % kana.count]))
            ledger.record(CorrectionRecord(source: .reselected, reading: reading, rejected: "端", chosen: "橋\(index)", previous: .word("長い\(index)")), day: 1)
        }
        #expect(ledger.records.count == DefaultSettings.maximumCorrectionRecords)
        let index = CorrectionIndex(ledger)
        let (candidate, reading) = Self.sentence(Array(repeating: "ながい:長い はしを:端を わたる:渡る", count: 4).joined(separator: " "))
        let clock = ContinuousClock()
        let elapsed = clock.measure { for _ in 0..<10 { _ = index.corrected(candidate, reading: reading) } }
        // デバッグビルドでの上限．実際のビルドの時間は評価(--evaluate-learning)で測る
        #expect(elapsed / 10 < .milliseconds(100))
    }

    @Test("説明の文字列に読みや表記を出さない")
    func redactedDescriptions() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "はし:端 を わたる:渡る", "はし:橋 を わたる:渡る")
        let (candidate, reading) = Self.sentence("はし:端 を わたる:渡る")
        let texts = [String(reflecting: CorrectionIndex(ledger)), String(reflecting: AlignedConversion(candidate, reading: reading)),
                     String(reflecting: ledger.records[0].next), String(reflecting: AlignedConversion.pieces(of: candidate)),
                     String(reflecting: CorrectionDiff.changes(from: [.init(text: "端", readingCount: 2)], to: [.init(text: "橋", readingCount: 2)], reading: "はし"))]
        for text in texts {
            for secret in ["はし", "端", "橋", "渡"] { #expect(!text.contains(secret)) }
        }
    }
}
