import Foundation
import Testing
@testable import HajimeDomain

@Suite("¥ キー")
struct YenKeyPolicyTests {
    @Test("R-04: 既定は \\")
    func defaultIsBackslash() {
        #expect(DefaultSettings.settings.yenKey.character(profile: .standard, optionPressed: false) == "\\")
    }

    @Test("R-04: Option で逆の文字")
    func optionInverts() {
        #expect(YenKeyPolicy.alwaysBackslash.character(profile: .standard, optionPressed: true) == "¥")
        #expect(YenKeyPolicy.alwaysYen.character(profile: .standard, optionPressed: true) == "\\")
    }

    @Test("R-04: 設定で決めるのは配列が入れる ¥ だけ．ほかの文字(Shift+¥ の |，US 配列の \\)はそのまま")
    func choosableCharacters() {
        #expect(YenKeyPolicy.isChoosable("¥"))
        #expect(!YenKeyPolicy.isChoosable("\\"))
        #expect(!YenKeyPolicy.isChoosable("|"))
        #expect(!YenKeyPolicy.isChoosable(""))
    }

    @Test("R-04: プログラミング用のアプリだけ \\")
    func programmingOnly() {
        #expect(YenKeyPolicy.backslashInProgramming.character(profile: .standard, optionPressed: false) == "¥")
        #expect(YenKeyPolicy.backslashInProgramming.character(profile: .terminal, optionPressed: false) == "\\")
    }
}

@Suite("プロファイルと記号")
struct ProfileTests {
    @Test("R-06: アプリの識別子からプロファイルを決める")
    func profiles() {
        let settings = DefaultSettings.settings
        #expect(settings.profile(forApplication: "com.microsoft.VSCode") == .programming)
        #expect(settings.profile(forApplication: "com.jetbrains.intellij") == .programming)
        #expect(settings.profile(forApplication: "com.apple.Terminal") == .terminal)
        #expect(settings.profile(forApplication: "com.apple.TextEdit") == .standard)
        #expect(settings.profile(forApplication: nil) == .standard)
    }

    @Test("R-06: プログラミングでは括弧を半角のまま，句読点は全角")
    func symbols() {
        let settings = Settings()
        #expect(SymbolTable.text(for: "(", profile: .programming, settings: settings) == "(")
        #expect(SymbolTable.text(for: "(", profile: .standard, settings: settings) == "（")
        #expect(SymbolTable.text(for: ",", profile: .programming, settings: settings) == "、")
    }

    @Test("句読点・括弧・スラッシュは設定の文字にする")
    func symbolSettings() {
        var settings = Settings()
        settings.punctuation = .commaPeriod
        settings.brackets = .square
        settings.slash = .slash
        #expect(SymbolTable.text(for: ",", profile: .standard, settings: settings) == "，")
        #expect(SymbolTable.text(for: ".", profile: .standard, settings: settings) == "．")
        #expect(SymbolTable.text(for: "[", profile: .standard, settings: settings) == "［")
        #expect(SymbolTable.text(for: "/", profile: .standard, settings: settings) == "／")
        #expect(SymbolTable.text(for: "[", profile: .programming, settings: settings) == "[")
    }

    @Test("ユーザー辞書の語は，読みがひらがなかローマ字・英字で，長さが上限以内のときだけ使える")
    func userDictionaryEntry() {
        #expect(UserDictionaryEntry(reading: "えすきゅーじゅう", word: "hajime").isValid)
        #expect(UserDictionaryEntry(reading: "Hajime", word: "hajime").isValid)
        #expect(!UserDictionaryEntry(reading: "漢字", word: "hajime").isValid)
        #expect(!UserDictionaryEntry(reading: "", word: "hajime").isValid)
        #expect(!UserDictionaryEntry(reading: "あ", word: String(repeating: "a", count: 65)).isValid)
    }
}

@Suite("タイプミスの補正の判定")
struct TypoCorrectionRuleTests {
    private func compose(_ keys: String) -> Composition {
        var composition = Composition()
        for key in keys { composition.insertRomaji(key) }
        return composition
    }

    @Test("R-02: 読めない並びは補正の対象")
    func tails() {
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.tails(in: compose("python")).map(\.keys) == ["python"])
        #expect(rule.tails(in: compose("sakana")).isEmpty)
        #expect(rule.tails(in: compose("pyt")).isEmpty)
    }

    @Test("R-02: 打ちかけのローマ字(まだかなでない文字)は読めない並びに数えない")
    func pendingIsNotInvalid() {
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.tails(in: compose("konob")).isEmpty)
        #expect(rule.tails(in: compose("hunnik")).isEmpty)
    }

    @Test("R-02: 文の途中に打った英単語も，区切りから末尾までの部分として見つける")
    func tailsInSentence() {
        let tails = TypoCorrectionRule(level: .standard).tails(in: compose("konobanopython"))
        #expect(tails.contains { $0.keys == "python" && $0.kanaStart == 4 })
    }

    @Test("R-02: 綴りの誤りは，英字の打ち始め(ローマ字として読めない文字)から始まる部分を長い順に調べ，かなで始まる部分は調べない")
    func misspellingTails() {
        let rule = TypoCorrectionRule(level: .standard)
        // 「jゔぁscり」: 英単語の頭がかなになった綴りの誤り
        #expect(rule.misspellingTails(from: rule.tails(in: compose("jvascri"))).map(\.keys) == ["jvascri", "scri"])
        // 「このjゔぁscり」: かなで始まる「konojvascri」は調べない
        #expect(rule.misspellingTails(from: rule.tails(in: compose("konojvascri"))).map(\.keys) == ["jvascri", "scri"])
        // 「れあcとぉ」: かなで始まる「reactwo」は調べない(react にして助詞を飲み込まない)
        #expect(rule.misspellingTails(from: rule.tails(in: compose("reactwo"))).map(\.keys) == ["ctwo"])
    }

    @Test("R-02: 打ちかけのローマ字が残っていれば部分を返さない．英単語を延ばすときだけ打ちかけを含めて返す(「jvascrip」+「t」)")
    func tailsWithPending() {
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.tails(in: compose("jvascript")).isEmpty)
        #expect(rule.tails(in: compose("jvascript"), includingPending: true).map(\.keys) == ["jvascript", "script"])
    }

    @Test("R-02: 綴りの誤りは近い単語に直す")
    func spelling() {
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.correction(for: "pthon", isWord: false, suggestions: ["python"]) == "python")
        #expect(rule.correction(for: "pthon", isWord: false, suggestions: ["marathon"]) == nil)
        // 最初の文字の違う語，隣でないキーの取り違え，続きを足しただけの語，4 文字の並びは，別の名前を打ったものとみなす
        #expect(rule.correction(for: "rclone", isWord: false, suggestions: ["clone"]) == nil)
        #expect(rule.correction(for: "pydantic", isWord: false, suggestions: ["pedantic"]) == nil)
        #expect(rule.correction(for: "guesstima", isWord: false, suggestions: ["guesstimate"]) == nil)
        #expect(rule.correction(for: "sbme", isWord: false, suggestions: ["same"]) == nil)
    }

    @Test("控えめの設定では綴りの誤りを直さない")
    func conservative() {
        let rule = TypoCorrectionRule(level: .conservative)
        #expect(rule.correction(for: "python", isWord: true, suggestions: []) == "python")
        #expect(rule.correction(for: "pthon", isWord: false, suggestions: ["python"]) == nil)
    }

    @Test("切る設定では何もしない")
    func off() {
        #expect(TypoCorrectionRule(level: .off).tails(in: compose("python")).isEmpty)
    }

    @Test("R-02: ローマ字として読めてしまう英単語は，綴りの途中で切れ，助詞などが続き，日本語より確からしいときだけ英単語とみなす")
    func readsAsEnglish() {
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.readsAsEnglish(endsOnBoundary: false, japanese: -52, following: -16, followingReading: "をつかう"))
        // 区切りに合う(「kite」→ きて)
        #expect(!rule.readsAsEnglish(endsOnBoundary: true, japanese: -52, following: -16, followingReading: "をつかう"))
        // 日本語のほうが確からしい(「kitto」→ きっと)
        #expect(!rule.readsAsEnglish(endsOnBoundary: false, japanese: -8, following: -9, followingReading: "と"))
        // 助詞などで始まらない(「arigatoou」の「gat」)
        #expect(!rule.readsAsEnglish(endsOnBoundary: false, japanese: -40, following: -5, followingReading: "おおう"))
        #expect(!TypoCorrectionRule(level: .off).readsAsEnglish(endsOnBoundary: false, japanese: -52, following: -16, followingReading: "を"))
    }

    @Test("R-06: 識別子の続きと，日本語の文の中か")
    func identifierAndSentence() {
        #expect(TypoCorrectionRule.continuesIdentifier("_"))
        #expect(TypoCorrectionRule.continuesIdentifier("."))
        #expect(TypoCorrectionRule.continuesIdentifier("N"))
        #expect(TypoCorrectionRule.continuesIdentifier("2"))
        #expect(!TypoCorrectionRule.continuesIdentifier("の"))
        #expect(!TypoCorrectionRule.continuesIdentifier(" "))
        let rule = TypoCorrectionRule(level: .standard)
        #expect(rule.isInJapaneseSentence(before: "この", precedingCharacter: nil))
        #expect(rule.isInJapaneseSentence(before: "", precedingCharacter: "は"))
        #expect(!rule.isInJapaneseSentence(before: "", precedingCharacter: " "))
        #expect(!rule.isInJapaneseSentence(before: "", precedingCharacter: nil))
    }

    @Test("入れ替えは 1 回と数える")
    func distance() {
        #expect(EditDistance.damerauLevenshtein("pyhton", "python") == 1)
        #expect(EditDistance.damerauLevenshtein("pthon", "python") == 1)
    }
}

@Suite("候補ウィンドウの位置")
struct PanelPlacementTests {
    let screen = Rect(x: 0, y: 0, width: 1000, height: 800)
    let size = Rect(x: 0, y: 0, width: 200, height: 150)

    @Test("入力位置の下に出す")
    func below() {
        let origin = PanelPlacement.origin(caret: Rect(x: 100, y: 500, width: 2, height: 20), size: size, screen: screen)
        #expect(origin.x == 100)
        #expect(origin.y == 500 - PanelPlacement.gap - 150)
    }

    @Test("下に入らなければ上に出す")
    func above() {
        let origin = PanelPlacement.origin(caret: Rect(x: 100, y: 50, width: 2, height: 20), size: size, screen: screen)
        #expect(origin.y == 70 + PanelPlacement.gap)
    }

    @Test("右端で切れないようにずらす")
    func rightEdge() {
        let origin = PanelPlacement.origin(caret: Rect(x: 950, y: 500, width: 2, height: 20), size: size, screen: screen)
        #expect(origin.x == 800)
    }

    @Test("一度上に移ったら，ウィンドウが低くなって下に入るようになっても上のまま")
    func staysAbove() {
        // 下に 100 しか空いていないので，高さ 150 のウィンドウは上に置く．高さ 80 なら下に入るが，上のまま
        let caret = Rect(x: 100, y: 100, width: 2, height: 20)
        let tall = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: .below)
        #expect(tall.side == .above)
        let short = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 200, height: 80), screen: screen, keeping: tall.side)
        #expect(short.side == .above)
        #expect(short.frame.y == caret.maxY + PanelPlacement.gap)
    }

    @Test("下に置いているあいだは，入る限り下のまま")
    func staysBelow() {
        let caret = Rect(x: 100, y: 500, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        #expect(first.side == .below)
        #expect(PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 200, height: 400), screen: screen, keeping: first.side).side == .below)
    }

    @Test("候補を選んでいるあいだは，入力位置の行が数ポイント高くなってもウィンドウを動かさない．1 行ぶん動いたら置き直す")
    func ignoresSmallLineChange() {
        let caret = Rect(x: 100, y: 500, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        // 組み立て中の文字が絵文字になり，行の長方形が下へ 5 伸びた: ウィンドウは動かず，覚えている行も前のまま
        let taller = Rect(x: 100, y: 495, width: 2, height: 25)
        let second = PanelPlacement.place(caret: taller, size: size, screen: screen, keeping: first.side, holding: first)
        #expect(second.frame == first.frame && second.caret == caret)
        // 元の行に戻っても同じ
        #expect(PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: second.side, holding: second).frame == first.frame)
        // 1 行下へ移った: 置き直す
        let next = Rect(x: 100, y: 480, width: 2, height: 20)
        let third = PanelPlacement.place(caret: next, size: size, screen: screen, keeping: second.side, holding: second)
        #expect(third.frame.y == first.frame.y - 20 && third.caret == next)
        // 前のウィンドウを渡さなければ，数ポイントの変化でも置き直す
        #expect(PanelPlacement.place(caret: taller, size: size, screen: screen, keeping: first.side).frame.y == first.frame.y - 5)
    }

    @Test("上に置いていて上に入らなければ下に戻す")
    func returnsBelowWhenAboveIsFull() {
        let caret = Rect(x: 100, y: 700, width: 2, height: 20)
        #expect(PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: .above).side == .below)
    }

    @Test("候補を選んでいるあいだは，上に置いたウィンドウの上の辺を保つ")
    func holdsTopEdgeAbove() {
        // 下に 100 しか空いていないので上に置く．ウィンドウの上の辺は 120 + 4 + 150 = 274
        let caret = Rect(x: 100, y: 100, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        #expect(first.side == .above)
        #expect(first.frame.maxY == 274)
        // 低くなっても上の辺は動かず，候補の行は同じ位置に並ぶ(ウィンドウの下と入力位置の行のあいだが空く)
        let short = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 200, height: 80), screen: screen, keeping: first.side, holding: first)
        #expect(short.frame.maxY == 274)
        #expect(short.frame.y == 194)
        // 前より高くならないあいだは，上の辺を保ったまま下に伸ばす
        let back = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: short.side, holding: short)
        #expect(back.frame.maxY == 274)
        // 入力位置の行に重なるほど高くなったら，下の辺を入力位置の行の上に付けて上に伸ばす
        let tall = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 200, height: 200), screen: screen, keeping: back.side, holding: back)
        #expect(tall.frame.y == caret.maxY + PanelPlacement.gap)
        #expect(tall.frame.maxY == 324)
    }

    @Test("上の辺を保たないとき(打っているあいだ)と，入力位置の行が上下に動いたときは，入力位置の行に寄せる")
    func dropsToCaretWithoutHolding() {
        let caret = Rect(x: 100, y: 100, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        let short = Rect(x: 0, y: 0, width: 200, height: 80)
        #expect(PanelPlacement.place(caret: caret, size: short, screen: screen, keeping: first.side).frame.y == caret.maxY + PanelPlacement.gap)
        let moved = Rect(x: 100, y: 80, width: 2, height: 20)
        #expect(PanelPlacement.place(caret: moved, size: short, screen: screen, keeping: first.side, holding: first).frame.y == moved.maxY + PanelPlacement.gap)
    }

    @Test("下に置いたウィンドウは，保っても保たなくても上の辺が入力位置の行の下にある")
    func holdingBelowKeepsTopEdge() {
        let caret = Rect(x: 100, y: 500, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        let short = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 200, height: 80), screen: screen, keeping: first.side, holding: first)
        #expect(short.side == .below)
        #expect(short.frame.maxY == first.frame.maxY)
        #expect(short.frame.maxY == caret.y - PanelPlacement.gap)
    }

    @Test("候補を選んでいるあいだは，右端に寄せたウィンドウの左の辺を保つ")
    func holdsLeftEdgeAtRightEdge() {
        // 右端に寄せて左の辺は 800
        let caret = Rect(x: 950, y: 500, width: 2, height: 20)
        let first = PanelPlacement.place(caret: caret, size: size, screen: screen, keeping: nil)
        #expect(first.frame.x == 800)
        // 狭くなっても左の辺は動かない
        let narrow = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 120, height: 150), screen: screen, keeping: first.side, holding: first)
        #expect(narrow.frame.x == 800)
        // 右からはみ出すほど広くなったら左に寄せる
        let wide = PanelPlacement.place(caret: caret, size: Rect(x: 0, y: 0, width: 300, height: 150), screen: screen, keeping: narrow.side, holding: narrow)
        #expect(wide.frame.x == 700)
        // 入力位置が左右に動いたら(文節を移った)，入力位置に寄せて置き直す
        let moved = Rect(x: 600, y: 500, width: 2, height: 20)
        #expect(PanelPlacement.place(caret: moved, size: size, screen: screen, keeping: wide.side, holding: wide).frame.x == 600)
    }
}

@Suite("設定の読み込み")
struct SettingsDecodingTests {
    @Test("古い設定ファイルに無い項目は既定値で埋める")
    func missingKeys() throws {
        let json = #"{"liveConversion": false}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(settings.liveConversion == false)
        #expect(settings.candidatePresentation == DefaultSettings.settings.candidatePresentation)
        #expect(settings.yenKey == DefaultSettings.settings.yenKey)
    }

    @Test("読めない値の項目だけを既定値にし，ほかの項目は読む")
    func invalidValue() throws {
        let json = #"{"liveConversion": false, "punctuation": "unknown", "spaceWidth": "fullwidth"}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(settings.liveConversion == false)
        #expect(settings.punctuation == .toutenKuten)
        #expect(settings.spaceWidth == .fullwidth)
    }

    @Test("書き出した設定を読み戻すと同じになる")
    func roundTrip() throws {
        var settings = Settings()
        settings.learning = .readOnly
        settings.userDictionary = [UserDictionaryEntry(reading: "えすきゅーじゅう", word: "hajime")]
        settings.numberWidth = .fullwidth
        let decoded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}

@Suite("候補の出し方の設定")
struct CandidatePresentationTests {
    @Test("古いバージョンが保存した文節格子(lattice)は，分岐図として読む")
    func legacyLattice() throws {
        let decoded = try JSONDecoder().decode([CandidatePresentation].self, from: Data(#"["lattice","list"]"#.utf8))
        #expect(decoded == [CandidatePresentation.automatic, .list])
    }
}

@Suite("日本語の打ち間違いを直すかの判定")
struct ReadingCorrectionRuleTests {
    private let typed = ReadingCorrection(keys: "you", reading: "ヨウ", score: -9, cost: 0)
    private let fixed = ReadingCorrection(keys: "yoi", reading: "ヨイ", score: -1, cost: 1)

    @Test("十分にもっともらしければ直す")
    func corrects() {
        #expect(ReadingCorrectionRule(level: .standard).correction(among: [fixed, typed], reading: "よう") == fixed)
    }

    @Test("左の文脈では直さないが，文脈を使わなければ直すものは，自動で直さず「もしかして」で示す．示さない設定では何もしない")
    func contextFreeSuggestion() {
        var typedInContext = typed
        typedInContext.score = -1
        typedInContext.contextFreeScore = -9
        var fixedInContext = fixed
        fixedInContext.score = -1.5
        fixedInContext.contextFreeScore = -1
        let rule = ReadingCorrectionRule(level: .standard)
        #expect(rule.decision(among: [fixedInContext, typedInContext], reading: "よう") == .suggest(fixedInContext))
        #expect(ReadingCorrectionRule(level: .standard, suggests: false).decision(among: [fixedInContext, typedInContext], reading: "よう") == nil)
        // 文脈を使わない点数が無ければ，これまでどおり
        typedInContext.contextFreeScore = nil
        #expect(rule.decision(among: [fixedInContext, typedInContext], reading: "よう") == nil)
    }

    @Test("控えめ・切るの設定では直さない")
    func levels() {
        #expect(ReadingCorrectionRule(level: .conservative).correction(among: [fixed, typed], reading: "よう") == nil)
        #expect(ReadingCorrectionRule(level: .off).correction(among: [fixed, typed], reading: "よう") == nil)
    }

    @Test("打ったままの読みがこちらの読みと違えば直さない(nn の読み方の違いなど)")
    func differentReading() {
        #expect(ReadingCorrectionRule(level: .standard).correction(among: [fixed, typed], reading: "よー") == nil)
    }

    @Test("差が中くらいなら示すだけにする")
    func suggests() {
        let close = ReadingCorrection(keys: "yoi", reading: "ヨイ", score: 0.5, cost: 2.5)
        #expect(ReadingCorrectionRule(level: .standard).decision(among: [close, typed], reading: "よう") == .suggest(close))
        #expect(ReadingCorrectionRule(level: .standard).correction(among: [close, typed], reading: "よう") == nil)
    }

    @Test("同じキーの重なりは，母音の 2 回と 3 回以上の重なりだけを 1 回にして試す", arguments: [
        ("koonnichiha", ["konnichiha"]),
        ("kitte", []),
        ("konnnichiha", []),
        ("aaaru", ["aaru"]),
        ("ookii", ["okii", "ooki"]),
    ])
    func repeatedKeys(keys: String, expected: [String]) {
        #expect(ReadingCorrectionRule.repeatedKeyVariants(of: keys) == expected)
    }

    @Test("打ったままの読みが候補に無ければ，最後の候補より下とみなす")
    func typedMissing() {
        let other = ReadingCorrection(keys: "yoe", reading: "ヨエ", score: -9, cost: 2)
        #expect(ReadingCorrectionRule(level: .standard).correction(among: [fixed, other], reading: "よう") == fixed)
    }
}

@Suite("使い方の記録")
struct UsageCountsTests {
    @Test("候補を開かずに確定したものと，開いて選び直さなかったものを，第 1 候補のまま確定した割合に数える")
    func firstCandidateRate() {
        var counts = UsageCounts()
        #expect(counts.firstCandidateRate == nil)
        counts.record(.committed(changedSegments: 0, viaConversion: false))
        counts.record(.committed(changedSegments: 0, viaConversion: true))
        counts.record(.committed(changedSegments: 2, viaConversion: true))
        counts.record(.committed(changedSegments: 0, viaConversion: false))
        #expect(counts.firstCandidateRate == 0.75)
        #expect(counts.segmentsChanged == 2)
    }
}

@Suite("文節の区切り")
struct ClauseSplitterTests {
    private typealias Word = Candidate.Word

    @Test("漢字で始まる語から文節を始め，語の中のひらがなのあとの漢字でも分ける(「非常な人だ」)")
    func splitsInsideWord() {
        let clauses = ClauseSplitter.clauses(of: [Word(text: "非常", readingCount: 4), Word(text: "な人だ", readingCount: 4)])
        #expect(clauses == [.init(text: "非常な", readingCount: 5), .init(text: "人だ", readingCount: 3)])
    }

    @Test("用言のあとの「の」は前の文節に付け，続きから新しい文節を始める(「話すのを｜やめた」「証明するのは｜難しい」)．名詞の「のり」は分けない")
    func attachesNominalizer() {
        let quit = ClauseSplitter.clauses(of: [
            Word(text: "話す", readingCount: 3, startsWithPredicate: true), Word(text: "のをやめ", readingCount: 4, startsWithNoun: true),
            Word(text: "た", readingCount: 1),
        ])
        #expect(quit == [.init(text: "話すのを", readingCount: 5), .init(text: "やめた", readingCount: 3)])
        let hard = ClauseSplitter.clauses(of: [
            Word(text: "証明する", readingCount: 7, startsWithPredicate: true), Word(text: "のは難しい", readingCount: 7, startsWithNoun: true),
        ])
        #expect(hard == [.init(text: "証明するのは", readingCount: 9), .init(text: "難しい", readingCount: 5)])
        let copula = ClauseSplitter.clauses(of: [
            Word(text: "いい", readingCount: 2, startsWithPredicate: true), Word(text: "のでしょうか", readingCount: 6, startsWithNoun: true),
        ])
        #expect(copula.map(\.text) == ["いいのでしょうか"])
        // 助動詞のあと(「なかったのだろうと」)でも付ける
        let guess = ClauseSplitter.clauses(of: [
            Word(text: "なかった", readingCount: 4), Word(text: "のだろうと", readingCount: 5, startsWithNoun: true),
        ])
        #expect(guess.map(\.text) == ["なかったのだろうと"])
        // 名詞の「のり」は，新しい文節を始める
        let seaweed = ClauseSplitter.clauses(of: [
            Word(text: "焼く", readingCount: 2, startsWithPredicate: true), Word(text: "のり", readingCount: 2, startsWithNoun: true),
        ])
        #expect(seaweed.map(\.text) == ["焼く", "のり"])
    }

    @Test("動詞の連用形に続く補助動詞と接尾辞「方」は前の文節に付ける(「降り始めた」「読み終わって」「笑い方が」)．連用形でない語のあとでは分ける")
    func attachesCompoundVerb() {
        let rain = ClauseSplitter.clauses(of: [
            Word(text: "降り", readingCount: 2, startsWithPredicate: true), Word(text: "始めた", readingCount: 4, startsWithPredicate: true),
        ])
        #expect(rain == [.init(text: "降り始めた", readingCount: 6)])
        let way = ClauseSplitter.clauses(of: [
            Word(text: "笑い", readingCount: 3, startsWithNoun: true), Word(text: "方", readingCount: 2, startsWithNoun: true),
            Word(text: "が好きだ", readingCount: 4, startsWithParticle: true),
        ])
        #expect(way.map(\.text) == ["笑い方が", "好きだ"])
        // 名詞のあと(「この方」)と，連用形でない動詞のあと(「走る 方」)では分ける
        let person = ClauseSplitter.clauses(of: [Word(text: "仕事", readingCount: 3, startsWithNoun: true), Word(text: "始めた", readingCount: 4, startsWithPredicate: true)])
        #expect(person.map(\.text) == ["仕事", "始めた"])
        // 助詞のあとの「方法」は別の語
        let method = ClauseSplitter.clauses(of: [
            Word(text: "彼女", readingCount: 4, startsWithNoun: true), Word(text: "に", readingCount: 1, startsWithParticle: true, endsWithParticle: true, isFunctionWord: true),
            Word(text: "方法", readingCount: 4, startsWithNoun: true),
        ])
        #expect(method.map(\.text) == ["彼女に", "方法"])
        let run = ClauseSplitter.clauses(of: [Word(text: "走る", readingCount: 3, startsWithPredicate: true), Word(text: "方", readingCount: 2, startsWithNoun: true)])
        #expect(run.map(\.text) == ["走る", "方"])
    }

    @Test("「お茶」「ご飯」の接頭辞は分けない")
    func keepsHonorificPrefix() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "今日", readingCount: 3), Word(text: "は", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Word(text: "お茶", readingCount: 3), Word(text: "を", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ])
        #expect(clauses.map(\.text) == ["今日は", "お茶を"])
    }

    @Test("ひらがなの名詞から文節を始める(「ないという｜ところですかね」)")
    func startsAtKanaNoun() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "ないという", readingCount: 5),
            Word(text: "ところ", readingCount: 3, startsWithNoun: true),
            Word(text: "ですかね", readingCount: 4),
        ])
        #expect(clauses.map(\.text) == ["ないという", "ところですかね"])
    }

    @Test("1 文字の助詞のあとのひらがなの自立語で分ける(「今日は｜いい｜天気ですね」)")
    func splitsAfterParticle() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "今日", readingCount: 3),
            Word(text: "はいい", readingCount: 3, startsWithParticle: true),
            Word(text: "天気です", readingCount: 5),
            Word(text: "ね", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
        ])
        #expect(clauses.map(\.text) == ["今日は", "いい", "天気ですね"])
        #expect(clauses.map(\.readingCount) == [4, 2, 6])
    }

    @Test("1 文字の助詞のあとで分け，助詞と助動詞だけの語は前の文節に付ける(「問題点が｜あれば」「天気ですね」)")
    func attachesFunctionWords() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "問題点", readingCount: 6),
            Word(text: "があれば", readingCount: 4, startsWithParticle: true, endsWithParticle: true),
            Word(text: "GitHub", readingCount: 5),
        ])
        #expect(clauses.map(\.text) == ["問題点が", "あれば", "GitHub"])
    }

    @Test("カタカナだけの語が続くときは 1 つの文節にまとめる(「ウブ｜ン｜ツ」でなく「ウブンツ」)")
    func joinsKatakanaWords() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "ウブ", readingCount: 2), Word(text: "ン", readingCount: 1), Word(text: "ツ", readingCount: 1),
            Word(text: "を", readingCount: 1, startsWithParticle: true, endsWithParticle: true),
            Word(text: "入れる", readingCount: 3),
        ])
        #expect(clauses.map(\.text) == ["ウブンツを", "入れる"])
        #expect(clauses.map(\.readingCount) == [5, 3])
    }

    @Test("語の頭に来ない字(「ん」「っ」，小さいかな，長音)で始まる語は前の文節に付ける(「ウブ｜んつ」と切らない)")
    func attachesNonInitialCharacters() {
        let clauses = ClauseSplitter.clauses(of: [
            Word(text: "ウブ", readingCount: 2), Word(text: "ン", readingCount: 1, startsWithNoun: true), Word(text: "つ", readingCount: 1),
        ])
        #expect(clauses.map(\.text) == ["ウブンつ"])
        let hiragana = ClauseSplitter.clauses(of: [Word(text: "初", readingCount: 2), Word(text: "んつ", readingCount: 2, startsWithNoun: true)])
        #expect(hiragana.map(\.text) == ["初んつ"])
        #expect(ClauseSplitter.canStartClause(with: "ウ"))
        #expect(!["ん", "ン", "っ", "ャ", "ー", "ﾝ"].contains { ClauseSplitter.canStartClause(with: $0) })
    }

    @Test("英字 1 文字ずつの語は 1 つの文節にまとめる(「python｜が」でなく「pythonが」，「この｜IMEは」)")
    func joinsLatinLetters() {
        let python = ClauseSplitter.clauses(of: "python".map { Word(text: String($0), readingCount: 1) }
            + [Word(text: "がすごい", readingCount: 4, startsWithParticle: true)])
        #expect(python.map(\.text) == ["pythonが", "すごい"])
        #expect(python.map(\.readingCount) == [7, 3])
        let ime = ClauseSplitter.clauses(of: [Word(text: "この", readingCount: 2)] + "IME".map { Word(text: String($0), readingCount: 1) }
            + [Word(text: "は", readingCount: 1, startsWithParticle: true)])
        #expect(ime.map(\.text) == ["この", "IMEは"])
        // 全角の英数字もまとめる
        let fullwidth = ClauseSplitter.clauses(of: "ＡＡＡ".map { Word(text: String($0), readingCount: 1) } + [Word(text: "まで", readingCount: 2, startsWithParticle: true)])
        #expect(fullwidth.map(\.text) == ["ＡＡＡまで"])
    }
}

@Suite("キー配列の設定")
struct KeyboardLayoutSettingTests {
    @Test("保存して読み直せ，知らない値は既定に戻す")
    func roundTrip() throws {
        var settings = Settings()
        settings.keyboardLayout = .dvorak
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(Settings.self, from: data).keyboardLayout == .dvorak)
        let unknown = Data(#"{"keyboardLayout":"workman"}"#.utf8)
        #expect(try JSONDecoder().decode(Settings.self, from: unknown).keyboardLayout == .system)
    }
}

@Suite("除外設定の CSV")
struct ProfileRuleCSVTests {
    @Test("「アプリの ID,扱い」の行を読む．扱いは英語の値と画面の名前のどちらでもよく，形の誤った行は読み飛ばす")
    func parse() {
        let text = """
        app_id,mode
        # コメント
        com.apple.Terminal,terminal
        com.example.Game, IME を使わない
        com.example.Editor,記号を半角
        bad/id,terminal
        com.example.Unknown,なにか
        com.apple.Terminal,direct
        """
        #expect(ProfileRuleCSV.parse(text) == [
            ProfileRule(applicationPrefix: "com.apple.Terminal", profile: .terminal),
            ProfileRule(applicationPrefix: "com.example.Game", profile: .direct),
            ProfileRule(applicationPrefix: "com.example.Editor", profile: .programming),
        ])
    }
}

@Suite("カスタムテーマと設定の範囲")
struct CustomThemeTests {
    @Test("色は #RRGGBB の形で読み書きする")
    func hexColor() {
        #expect(HexColor("#FF6600") == HexColor(red: 255, green: 102, blue: 0))
        #expect(HexColor("ff6600")?.hex == "#FF6600")
        #expect(HexColor("#FF66") == nil)
        #expect(HexColor("#GG6600") == nil)
    }

    @Test("コントラスト比は WCAG の式で求める(白と黒で 21，同じ色で 1)")
    func contrastRatio() {
        let white = HexColor(red: 255, green: 255, blue: 255), black = HexColor(red: 0, green: 0, blue: 0)
        #expect(abs(white.contrastRatio(with: black) - 21) < 0.01)
        #expect(abs(black.contrastRatio(with: white) - 21) < 0.01)
        #expect(abs(white.contrastRatio(with: white) - 1) < 0.01)
        // check_contrast.py で求めた値: #767676 と白で 4.54
        #expect(abs(HexColor("#767676")!.contrastRatio(with: white) - 4.54) < 0.01)
    }

    @Test("文字と地が基準に届かない組み合わせを挙げる．修正の印は 3 で足りる")
    func lowContrastPairs() {
        let white = HexColor("#FFFFFF")!
        var theme = CustomTheme(id: "t", name: "t", base: .automatic, surface: white, text: HexColor("#000000")!, textMuted: HexColor("#767676")!,
                                selection: HexColor("#0057D9")!, selectionText: white, correction: HexColor("#808080")!, line: HexColor("#CCCCCC")!)
        #expect(theme.lowContrastPairs == [])
        theme.textMuted = HexColor("#AAAAAA")!
        theme.selectionText = HexColor("#0057D9")!
        theme.correction = HexColor("#EEEEEE")!
        #expect(theme.lowContrastPairs == [.textMuted, .selectionText, .correction])
    }

    @Test("色を選ぶ部品の sRGB の成分を #RRGGBB にする．範囲の外の成分は端に寄せる")
    func hexColorFromComponents() {
        #expect(HexColor(srgbRed: 0.2, green: 0.4, blue: 0.6).hex == "#336699")
        #expect(HexColor(srgbRed: 0.999, green: 0.501, blue: 0.001).hex == "#FF8000")
        // 拡張 sRGB の色(Display P3 の鮮やかな色など)は成分が 0〜1 の外になる
        #expect(HexColor(srgbRed: 1.2, green: -0.1, blue: 0.5).hex == "#FF0080")
        #expect(HexColor(srgbRed: .nan, green: .infinity, blue: -.infinity).hex == "#00FF00")
    }

    @Test("カスタムテーマを保存すると，同じ id のテーマを置き換えて使う．無ければ後ろに足す")
    func saveCustomTheme() throws {
        let white = HexColor("#FFFFFF")!
        let theme = CustomTheme(id: "t", name: "夕焼け", base: .automatic, surface: white, text: HexColor("#000000")!, textMuted: HexColor("#767676")!,
                                selection: HexColor("#0057D9")!, selectionText: white, correction: HexColor("#808080")!, line: HexColor("#CCCCCC")!)
        var settings = Settings()
        try settings.saveCustomTheme(theme)
        #expect(settings.customThemes == [theme])
        #expect(settings.activeCustomTheme == theme)

        var edited = theme
        edited.text = HexColor(srgbRed: 0.2, green: 0.4, blue: 0.6)
        try settings.saveCustomTheme(edited)
        #expect(settings.customThemes.map(\.text.hex) == ["#336699"])
        #expect(settings.activeCustomTheme?.text.hex == "#336699")

        var other = theme
        other.id = "u"
        try settings.saveCustomTheme(other)
        #expect(settings.customThemes.map(\.id) == ["t", "u"])
        #expect(settings.customThemeID == "u")

        var unnamed = theme
        unnamed.name = ""
        #expect(throws: Settings.CustomThemeRejection.invalid) { try settings.saveCustomTheme(unnamed) }
        settings.customThemes = (0..<DefaultSettings.maximumCustomThemes).map { number in
            var copy = theme
            copy.id = "full\(number)"
            return copy
        }
        #expect(throws: Settings.CustomThemeRejection.full) { try settings.saveCustomTheme(other) }
        // 上限まであっても，今あるテーマは書き換えられる
        var full = settings.customThemes[0]
        full.line = white
        try settings.saveCustomTheme(full)
        #expect(settings.customThemes[0].line == white)
    }

    @Test("使っているテーマが無くなったら既成のテーマに戻す")
    func missingActiveTheme() {
        var settings = Settings()
        settings.customThemeID = "gone"
        settings.clampToValidRanges()
        #expect(settings.customThemeID == nil)
        #expect(settings.activeCustomTheme == nil)
    }

    @Test("打ち間違いを直す基準で，直す差と示す差が変わる")
    func sensitivity() {
        let typed = ReadingCorrection(keys: "you", reading: "ヨウ", score: -9, cost: 0)
        let fixed = ReadingCorrection(keys: "yoi", reading: "ヨイ", score: 0.5, cost: 2.5)
        #expect(ReadingCorrectionRule(level: .standard, sensitivity: .standard).decision(among: [fixed, typed], reading: "よう") == .suggest(fixed))
        #expect(ReadingCorrectionRule(level: .standard, sensitivity: .aggressive).decision(among: [fixed, typed], reading: "よう") == .apply(fixed))
        #expect(ReadingCorrectionRule(level: .standard, sensitivity: .cautious).decision(among: [fixed, typed], reading: "よう") == nil)
        #expect(ReadingCorrectionRule(level: .standard, suggests: false).decision(among: [fixed, typed], reading: "よう") == nil)
    }
}

@Suite("使い分けと誤用の注釈")
struct UsageGuideTests {
    @Test("同音異義語は，活用した形でも読みと漢字の部分で当てはめる", arguments: [
        ("撮った", "とった", "撮る: 写真や動画を写す　ほかに 取る・採る・執る・捕る"),
        ("会えて", "あえて", "会う: 人と顔を合わせる　ほかに 合う・遭う"),
        ("精算", "せいさん", "精算: 料金などを細かく計算し直す　ほかに 清算・成算"),
    ])
    func homophone(text: String, reading: String, expected: String) {
        #expect(UsageGuide.homophoneNote(for: text, reading: reading)?.text == expected)
    }

    @Test("送り仮名のある語は，漢字の部分のあとが送り仮名のときだけ当てはめる(「取引」には出さない)")
    func homophoneNeedsOkurigana() {
        #expect(UsageGuide.homophoneNote(for: "取引", reading: "とりひき") == nil)
        #expect(UsageGuide.homophoneNote(for: "天気", reading: "てんき") == nil)
    }

    @Test("誤用の言い回しには本来の形を添える")
    func misuse() {
        #expect(UsageGuide.misuseNote(for: "汚名挽回する") == "「汚名挽回」は「汚名返上」か「名誉挽回」が本来の形です")
        #expect(UsageGuide.misuseNote(for: "名誉挽回する") == nil)
    }
}

@Suite("取り込んだ辞書の設定(R-16)")
struct ImportedDictionarySettingTests {
    @Test("保存して読み直せ，条件も残る")
    func roundTrip() throws {
        var settings = Settings()
        settings.importedDictionaries = [
            ImportedDictionary(id: "6F1C2B0A-3D4E-4F50-8A9B-0C1D2E3F4A5B", name: "法律", field: "法律", condition: .apps(["com.microsoft.Word"]), wordCount: 3,
                               revision: String(repeating: "ab", count: 32)),
            ImportedDictionary(id: "7A2B3C4D-5E6F-4071-8293-A4B5C6D7E8F9", name: "電気", isEnabled: false, condition: .context, wordCount: 5),
        ]
        let decoded = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings))
        #expect(decoded.importedDictionaries == settings.importedDictionaries)
    }

    @Test("同期のファイルから来た設定でも，UUID の形でない id と 16 進でないバージョンの辞書は捨てる(パスを差し込ませない)")
    func dropsUnsafeIdentity() throws {
        var settings = Settings()
        settings.importedDictionaries = [
            ImportedDictionary(id: "../../Library/x", name: "a", wordCount: 1),
            ImportedDictionary(id: "6F1C2B0A-3D4E-4F50-8A9B-0C1D2E3F4A5B", name: "b", wordCount: 1, revision: "../x"),
            ImportedDictionary(id: "7A2B3C4D-5E6F-4071-8293-A4B5C6D7E8F9", name: "c", wordCount: 1),
        ]
        let decoded = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings))
        #expect(decoded.importedDictionaries.map(\.name) == ["c"])
    }
}
