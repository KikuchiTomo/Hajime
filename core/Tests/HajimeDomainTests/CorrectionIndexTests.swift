import HajimeDomain
import Testing

/// 直した変換の記録を，次の変換の文に当てる(文脈学習．R-33)
@Suite("直した変換を当てる場面(R-33)")
struct CorrectionIndexTests {
    /// 「読み:表記 読み:表記」の形で書いた文を，語の並びを持つ候補にする．表記のあとに「/人」「/地」「/他」を付けると，その種類の固有名詞
    private static func sentence(_ text: String) -> (candidate: Candidate, reading: String) {
        let words = text.split(separator: " ").map { part in
            let sides = part.split(separator: ":").map(String.init)
            let marked = sides[sides.count - 1].split(separator: "/").map(String.init)
            let kind: NameKind? = marked.count > 1 ? ["人": .person, "地": .place, "他": .other][marked[1]] : nil
            return (reading: sides[0], text: marked[0], kind: kind)
        }
        let reading = words.map(\.reading).joined()
        return (Candidate(text: words.map(\.text).joined(), readingCount: reading.count, origin: .engine(id: 1),
                          words: words.map { Candidate.Word(text: $0.text, readingCount: $0.reading.count, nameKind: $0.kind) }), reading)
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
        ("こたえ:答え が あい:会い ます", "こたえ:答え が あい:合い ます", "あい", "会い", "合い", "ま", CorrectionNeighbor.word("答えが"), CorrectionNeighbor.weak("います")),
        ("はし:端 を わたる:渡る", "はし:橋 を わたる:渡る", "はし", "端", "橋", "を", .edge, .word("を渡")),
        ("それは できる:出来る", "それは できる:できる", "できる", "出来る", "できる", "", .weak("それは"), .edge),
        ("わたし:私 は かいとう:解答 を まつ:待つ", "わたし:私 は かいとう:回答 を まつ:待つ", "かいとう", "解答", "回答", "を", .weak("私は"), .word("を待")),
        ("かいとう:解答", "かいとう:回答", "かいとう", "解答", "回答", "", .edge, .edge),
        ("とうきょうと:東京都 の ちじ:知事 が はなす:離す 。", "とうきょうと:東京都 の ちじ:知事 が はなす:話す 。", "はなす", "離す", "話す", "", .word("知事が"), .edge),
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

    @Test("送りがなは語に含め，語の途中で切らない．語の区切りを持たない文節でも，後ろの助詞は含めない", arguments: [
        ("かえる:変える", "かえる:買える", "かえる", "変える", "買える", ""),
        ("かえるの:変えるの", "かえるの:買えるの", "かえる", "変える", "買える", "の"),
        ("あいに:会いに", "あいに:合いに", "あい", "会い", "合い", "に"),
        ("よんで:読んで", "よんで:呼んで", "よんで", "読んで", "呼んで", ""),
        ("いどうします:移動します", "いどうします:異動します", "いどう", "移動", "異動", "し"),
        ("はなします:離します", "はなします:話します", "はなします", "離します", "話します", ""),
        ("さいとうさんに:斉藤さんに", "さいとうさんに:斎藤さんに", "さいとう", "斉藤", "斎藤", "さ"),
    ])
    func keepsOkurigana(shown: String, committed: String, reading: String, rejected: String, chosen: String, ending: String) {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, shown, committed)
        #expect(ledger.records.map(\.reading) == [reading])
        #expect(ledger.records.map(\.rejected) == [rejected])
        #expect(ledger.records.map(\.chosen) == [chosen])
        #expect(ledger.records.map(\.ending) == [ending])
        // 次は，変換がどの表記を出しても，選び直した表記になる
        #expect(Self.convert(shown, with: ledger) == Self.sentence(committed).candidate.text)
    }

    @Test("送りがなのすぐ後ろが読点でも，同じ文なら次から選び直した表記になる")
    func appliesBeforeComma() {
        var ledger = CorrectionLedger()
        let shown = "にんじん:人参 は かえる:変える 、 ほか:他 の"
        Self.correct(&ledger, shown, "にんじん:人参 は かえる:買える 、 ほか:他 の")
        #expect(ledger.records.map(\.chosen) == ["買える"])
        #expect(Self.convert(shown, with: ledger) == "人参は買える、他の")
    }

    @Test("片側の短い語だけが同じ文には，送りがなの後ろが短くても使わない")
    func countsOkuriganaAsFollowingKana() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "いぬ:犬 が こわい:怖い", "いぬ:犬 が こわい:恐い")
        #expect(Self.convert("いぬ:犬 が こわい:怖い", with: ledger) == "犬が恐い")
        #expect(Self.convert("いぬ:犬 が こわい:怖い のよ:のよ", with: ledger) == "犬が怖いのよ")
    }

    @Test("一覧に出す形には，「する」の頭と，語に含めた送りがなのあとのかなを付けない．前の版が送りがなを除いて書いた行には送りがなを補う")
    func displaysWords() {
        func shown(_ reading: String, _ rejected: String, _ chosen: String, _ ending: String) -> [String] {
            let record = CorrectionRecord(source: .reselected, reading: reading, rejected: rejected, chosen: chosen, ending: ending)
            return [record.displayReading, record.displayRejected, record.displayChosen]
        }
        #expect(shown("いどう", "移動", "異動", "し") == ["いどう", "移動", "異動"])
        #expect(shown("はし", "端", "橋", "を") == ["はしを", "端を", "橋を"])
        #expect(shown("か", "変", "買", "え") == ["かえ", "変え", "買え"])
        #expect(shown("かえる", "変える", "買える", "の") == ["かえる", "変える", "買える"])
    }

    @Test("語の全体の直しは，あとに続くかなが違っても使う")
    func wholeWordIgnoresEnding() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "たんじょうび:誕生日 に かえる:変える", "たんじょうび:誕生日 に かえる:買える")
        #expect(Self.convert("たんじょうび:誕生日 に かえる:カエル ので:ので", with: ledger) == "誕生日に買えるので")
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

    @Test("語の区切りを持たない文節と，語をつないだ辞書の語は，辞書の語に切り直すと，名前の直しだけが 1 行で残り，種類も付く")
    func refinesWholeClauses() {
        let reading = "ふくしまさんにあう"
        // 見せた文は「福島産」が 1 つの語．確定した文は語の区切りを持たない文節
        let shown = [AlignedConversion.Piece(text: "福島産", readingCount: 6), .init(text: "に", readingCount: 1), .init(text: "会う", readingCount: 2)]
        let committed = [AlignedConversion.Piece(text: "福嶋さんに", readingCount: 7), .init(text: "会う", readingCount: 2)]
        let dictionary: [String: [Candidate.Word]] = [
            "福島産": [.init(text: "福島産", readingCount: 6)],
            "福島": [.init(text: "福島", readingCount: 4, nameKind: .place)],
            "産": [.init(text: "産", readingCount: 2)],
            "福嶋さんに": [.init(text: "福嶋", readingCount: 4, nameKind: .person), .init(text: "さん", readingCount: 2), .init(text: "に", readingCount: 1)],
        ]
        let refined = CorrectionRefinement.refined(shown: shown, committed: committed, reading: reading) { text, part in
            // 読みの長さが合う表記だけ引ける
            dictionary[text].flatMap { $0.reduce(0) { $0 + $1.readingCount } == part.count ? $0 : nil }
        }
        #expect(refined.shown.map(\.text) == ["福島", "産", "に", "会う"])
        #expect(refined.committed.map(\.text) == ["福嶋", "さん", "に", "会う"])
        var ledger = CorrectionLedger()
        for change in CorrectionDiff.changes(from: refined.shown, to: refined.committed, reading: reading) {
            ledger.record(CorrectionRecord(change, source: .reselected), day: 1)
        }
        let name = ledger.records.first { $0.reading == "ふくしま" }
        #expect(name?.chosen == "福嶋")
        #expect(name?.nameKind == .person)
        // 同じ文が違わない所は引かない
        var asked: [String] = []
        _ = CorrectionRefinement.refined(shown: shown, committed: shown, reading: reading) { text, _ in asked.append(text); return nil }
        #expect(asked.isEmpty)
    }

    @Test("前に直した表記を含む文は，場面が違っても弱い証拠になる．戻されたことのある直しと，1 字の読みの語は数えない")
    func supportsSentencesWithChosenWord() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "きかい:機会 を うごかす:動かす", "きかい:機械 を うごかす:動かす")
        let index = CorrectionIndex(ledger)
        func supports(_ text: String) -> Bool {
            let (candidate, reading) = Self.sentence(text)
            return AlignedConversion(candidate, reading: reading).map(index.supports) ?? false
        }
        #expect(supports("あたらしい:新しい きかい:機械 が とどく:届く"))
        #expect(!supports("あたらしい:新しい きかい:機会 が とどく:届く"))
        var reverted = ledger
        if let row = reverted.records.first {
            var marked = row
            marked.revertedCount = 1
            reverted.change(row, to: marked)
        }
        let (candidate, reading) = Self.sentence("あたらしい:新しい きかい:機械 が とどく:届く")
        #expect(AlignedConversion(candidate, reading: reading).map(CorrectionIndex(reverted).supports) == false)
        var single = CorrectionLedger()
        Self.correct(&single, "は:歯 が いたい:痛い", "は:葉 が いたい:痛い")
        let (word, wordReading) = Self.sentence("は:葉 を みる:見る")
        #expect(AlignedConversion(word, reading: wordReading).map(CorrectionIndex(single).supports) == false)
    }

    @Test("1 回の直しは，前と後ろの語が同じ文か，前か後ろの長い語が同じ文でだけ使う")
    func appliesInSameScene() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "きかい:機会 を そうさ:操作", "きかい:機械 を そうさ:操作")
        // 後ろの語(「を操作」．3 字)が同じ
        #expect(Self.convert("あの きかい:機会 を そうさ:操作 する:する", with: ledger) == "あの機械を操作する")
        // 後ろの語が違う．間のかなが違う
        #expect(Self.convert("きかい:機会 を まつ:待つ", with: ledger) == "機会を待つ")
        #expect(Self.convert("きかい:機会 に うごく:動く", with: ledger) == "機会に動く")
        #expect(Self.convert("とても きかい:機会 は", with: ledger) == "とても機会は")
        // 別の語の一部には当てない
        #expect(Self.convert("きかいきんとう:機会均等 を そうさ:操作", with: ledger) == "機会均等を操作")
    }

    @Test("片側の語だけが同じ文では，その語が短いと使わない．前も後ろも同じなら，短くても使う")
    func ignoresShortSingleSideNeighbor() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "きかい:機会 を うごかす:動かす", "きかい:機械 を うごかす:動かす")
        // 後ろの語(「を動」．2 字)だけが同じ．前は違う
        #expect(Self.convert("あの きかい:機会 を うごかす:動かす ひと:人", with: ledger) == "あの機会を動かす人")
        // 前も後ろも同じ
        #expect(Self.convert("きかい:機会 を うごかす:動かす", with: ledger) == "機械を動かす")
        // 前の語が同じなら(長いとき)使う．後ろが違っても
        var before = CorrectionLedger()
        Self.correct(&before, "せいみつ:精密 な きかい:機会 を まつ:待つ", "せいみつ:精密 な きかい:機械 を まつ:待つ")
        #expect(before.records.map(\.previous) == [.word("精密な")])
        #expect(Self.convert("せいみつ:精密 な きかい:機会 を そうさ:操作", with: before) == "精密な機械を操作")
        #expect(Self.convert("あの きかい:機会 を そうさ:操作", with: before) == "あの機会を操作")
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
        #expect(ledger.records.map(\.chosen) == ["盆", "返ら"])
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

    @Test("1 語だけの入力では，前に選んだ表記を先に出す．文の中で選んだものも使う．前の文があるときは，1 語だけで直した，退けた表記が出た所にだけ使う")
    func appliesAlone() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "かいとう:解答", "かいとう:回答")
        #expect(Self.convert("かいとう:解答", with: ledger) == "回答")
        #expect(Self.convert("かいとう:解答 を", with: ledger) == "回答を")
        #expect(Self.convert("かいとう:解答 を みる:見る", with: ledger) == "解答を見る")
        #expect(Self.convert("かいとう:解答", with: ledger, leading: "前の文の") == "回答")
        #expect(Self.convert("かいとう:解凍", with: ledger, leading: "前の文の") == "解凍")
        var sentence = CorrectionLedger()
        Self.correct(&sentence, "しつもん:質問 の かいとう:解答 を まつ:待つ", "しつもん:質問 の かいとう:回答 を まつ:待つ")
        #expect(Self.convert("かいとう:解答", with: sentence) == "回答")
        #expect(Self.convert("かいとう:解答", with: sentence, leading: "前の文の") == "解答")
        // 使い分けているなら，文の中での選択を 1 語だけの入力に使わない
        var row = sentence.records[0]
        row.keptCount = 1
        sentence.change(sentence.records[0], to: row)
        #expect(Self.convert("かいとう:解答", with: sentence) == "解答")
    }

    @Test("固有名詞は 1 回直せば，ほかの文の同じ読みの名前にも使う．名前でない語と，地名には使わない．戻せば広げない")
    func spreadsNames() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "さいとう:斉藤/人 さん に あう:会う", "さいとう:齋藤/人 さん に あう:会う")
        #expect(ledger.records.map(\.nameKind) == [.person])
        #expect(Self.convert("きのう:昨日 さいとう:斉藤/人 が きた:来た", with: ledger) == "昨日齋藤が来た")
        #expect(Self.convert("さいとう:斎藤/人 が きた:来た", with: ledger) == "齋藤が来た")
        #expect(CorrectionLedger(decoding: ledger.encoded()) == ledger)
        // 敬称や役職が続けば，カタカナの語にも使う．名前でない漢字やひらがなの語と，敬称と同じ読みの別の字(産)には使わない
        #expect(Self.convert("さいとう:サイトウ さん が きた:来た", with: ledger) == "齋藤さんが来た")
        #expect(Self.convert("さいとう:再投 ぶちょう:部長 が", with: ledger) == "再投部長が")
        #expect(Self.convert("さいとう:サイトウ さん:産 が", with: ledger) == "サイトウ産が")
        var minna = CorrectionLedger()
        Self.correct(&minna, "みな:美菜/人 は いく:行く", "みな:美奈/人 は いく:行く")
        var ten = CorrectionLedger()
        Self.correct(&ten, "たかし:天 さん に あう:会う", "たかし:孝/人 さん に あう:会う")
        #expect(Self.convert("きのう:昨日 たかし:天 さん から", with: ten) == "昨日孝さんから")
        #expect(Self.convert("たかし:天 を みる:見る", with: ten) == "天を見る")
        for text in ["皆", "みな"] { #expect(Self.convert("みな:\(text) さん が", with: minna) == "\(text)さんが") }
        var row = ledger.records[0]
        row.revertedCount = 1
        ledger.change(ledger.records[0], to: row)
        #expect(Self.convert("きのう:昨日 さいとう:斉藤/人 が きた:来た", with: ledger) == "昨日斉藤が来た")

        var other = CorrectionLedger()
        Self.correct(&other, "ふくしま:福島/人 さん が", "ふくしま:福嶋/人 さん が")
        #expect(Self.convert("ふくしま:福島/地 けん:県 に いく:行く", with: other) == "福島県に行く")
        Self.correct(&other, "ゆうし:有志 が あつまる:集まる", "ゆうし:裕司/人 が あつまる:集まる")
        #expect(Self.convert("ゆうし:有志 を つのる:募る", with: other) == "有志を募る")
        #expect(Self.convert("ゆうし:雄志/他 は やさしい:優しい", with: other) == "裕司は優しい")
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
        #expect(Self.convert("その かいとう:解答 を", with: typed) == "その解答を")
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

    @Test("同音の語も，違う 3 つの場面で同じ直しがそろえば広げる．逆の直しがあれば広げない．1 字の読みの語は広げない")
    func spreadsAgreedHomophones() {
        var ledger = CorrectionLedger()
        for (count, scene) in ["きき:機器 を", "せんさ:センサー を", "まいつき:毎月 の"].enumerated() {
            #expect(Self.convert("そうち:装置 の こうせい:校正 が", with: ledger) == "装置の校正が", "\(count) 回目の前")
            Self.correct(&ledger, "\(scene) こうせい:校正 する", "\(scene) こうせい:較正 する")
            Self.correct(&ledger, "\(scene) め:目 が", "\(scene) め:芽 が")
        }
        #expect(Self.convert("そうち:装置 の こうせい:校正 が", with: ledger) == "装置の較正が")
        #expect(Self.convert("そうち:装置 の こうせい:構成 が", with: ledger) == "装置の構成が")
        #expect(Self.convert("そうち:装置 の め:目 が", with: ledger) == "装置の目が")
        Self.correct(&ledger, "げんこう:原稿 を こうせい:較正 する", "げんこう:原稿 を こうせい:校正 する")
        #expect(Self.convert("そうち:装置 の こうせい:校正 が", with: ledger) == "装置の校正が")
    }

    @Test("活用で形が変わる直しは，続くかなが同じときだけ使う．かなの並びは，語の頭でだけ当てる")
    func respectsEndings() {
        var ledger = CorrectionLedger()
        Self.correct(&ledger, "じもと:地元 に かえる:変える", "じもと:地元 に かえる:帰る")
        // 後ろの語が違っても，前の語(3 字以上)が同じなら使う
        #expect(Self.convert("じもと:地元 に かえる:変える ひ:日", with: ledger) == "地元に帰る日")
        #expect(Self.convert("じもと:地元 に かえた:変えた", with: ledger) == "地元に変えた")
        var kana = CorrectionLedger()
        Self.correct(&kana, "しりょう:資料 を ください:ください", "しりょう:資料 を ください:下さい")
        #expect(Self.convert("しりょう:資料 を ください:ください ね", with: kana) == "資料を下さいね")
        #expect(Self.convert("しりょう:資料 を おください:おください", with: kana) == "資料をおください")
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
        Self.correct(&ledger, "はし:端 を おうだん:横断", "はし:橋 を おうだん:横断")
        var (candidate, reading) = Self.sentence("ながい:長い はしを:端を おうだん:横断")
        candidate.trailingWord = Candidate.TrailingWord(readingCount: 4, textCount: 2)
        let corrected = try #require(CorrectionIndex(ledger).corrected(candidate, reading: reading))
        #expect(corrected.text == "長い橋を横断")
        #expect(corrected.words.map(\.text) == ["長い", "橋を", "横断"])
        #expect(corrected.words.map(\.readingCount) == [3, 3, 4])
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
