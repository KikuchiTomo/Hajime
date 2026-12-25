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
    private let typed = ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -30, cost: 0)
    private let rule = ReadingCorrectionRule(level: .standard)

    /// 言語モデルの点が，打ったままより gain だけ高い，直した読み
    private func fixed(_ gain: Double) -> ReadingCorrection {
        ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: typed.score + gain - 2, cost: 2)
    }

    @Test("直した読みのもっともらしさが，打ち間違いの起きにくさを十分に上回るときだけ直す．中くらいなら示し，足りなければ何もしない")
    func decides() {
        #expect(rule.decision(among: [fixed(16), typed], reading: "ようです") == .apply(fixed(16)))
        #expect(rule.decision(among: [fixed(9), typed], reading: "ようです") == .suggest(fixed(9)))
        #expect(rule.decision(among: [fixed(4), typed], reading: "ようです") == nil)
        #expect(ReadingCorrectionRule(level: .standard, suggests: false).decision(among: [fixed(9), typed], reading: "ようです") == nil)
    }

    @Test("直し先が割れていても，直した読みの確率の合計が高ければ，いちばん高いものを示す")
    func splitCandidates() {
        let other = ReadingCorrection(keys: "yondesu", reading: "ヨンデス", score: -30 + 13, cost: 2)
        #expect(rule.decision(among: [fixed(16), other, typed], reading: "ようです") == .suggest(fixed(16)))
    }

    @Test("言語モデルが直した読みを推しても，辞書での見立てで打ったとおりの読みのほうが見込みがあれば，直しも示しもしない(マージが を まんじが にしない)")
    func needsDictionarySupport() {
        func decide(typed: Double, fixed: Double) -> ReadingCorrectionRule.Decision? {
            rule.decision(among: [self.fixed(16), self.typed], reading: "ようです", dictionary: { $0 == "ようです" ? typed : fixed })
        }
        #expect(decide(typed: -20, fixed: -19) == nil)
        // 辞書でも少し見込みがあれば，直さずに示す
        #expect(decide(typed: -20, fixed: -13.7) == .suggest(fixed(16)))
        // 見込みが小さければ(3 割に届かなければ)示さない
        #expect(decide(typed: -20, fixed: -14.5) == nil)
        #expect(decide(typed: -30, fixed: -18) == .apply(fixed(16)))
        // 打ったとおりの読みが辞書で変換できなければ，直した読みを支持する．どちらも変換できなければ，手がかりにしない
        #expect(decide(typed: -.infinity, fixed: -20) == .apply(fixed(16)))
        #expect(decide(typed: -.infinity, fixed: -.infinity) == .apply(fixed(16)))
    }

    @Test("打鍵が止まったところで終われない読み(くださいい)は，打ち間違いらしいとみる．どちらも終われるなら変わらない")
    func clauseEnd() {
        func decide(typedEnd: Double?, fixedEnd: Double?) -> ReadingCorrectionRule.Decision? {
            var typed = typed, fixed = fixed(5)
            typed.endScore = typedEnd
            fixed.endScore = fixedEnd
            return rule.decision(among: [fixed, typed], reading: "ようです")
        }
        #expect(decide(typedEnd: nil, fixedEnd: -0.5) == nil)
        #expect(decide(typedEnd: -0.5, fixedEnd: -0.5) == nil)
        #expect(decide(typedEnd: -8, fixedEnd: -0.5) != nil)
        // 直した読みのほうが終われないなら，示さない
        #expect(decide(typedEnd: -0.5, fixedEnd: -8) == nil)
    }

    @Test("母音・y・な行の前の「ん」を n 1 つで打った形は，ほかの打ち間違いより低い境目で「ん」に読む．正しいな行の語のほうがもっともらしければ変えない")
    func singleNasalApplies() {
        let typed = ReadingCorrection(keys: "genninn", reading: "ゲンイン", score: -30, cost: 0)
        #expect(rule.decision(among: [typed], reading: "げんいん") == nil)
        let single = ReadingCorrection(keys: "geninn", reading: "ゲニン", score: -30, cost: 0)
        func nasal(_ gain: Double) -> ReadingCorrection { ReadingCorrection(keys: "genninn", reading: "ゲンイン", score: -30 + gain - 3, cost: 3) }
        #expect(rule.decision(among: [nasal(5), single], reading: "げにん") == .apply(nasal(5)))
        #expect(rule.decision(among: [nasal(2), single], reading: "げにん") == .suggest(nasal(2)))
        #expect(rule.decision(among: [nasal(-1), single], reading: "げにん") == nil)
        #expect(ReadingCorrectionRule(level: .standard, sensitivity: .cautious).decision(among: [nasal(5), single], reading: "げにん") == .suggest(nasal(5)))
        // 同じ点の差でも，ほかのキーの打ち忘れは直さない
        #expect(rule.decision(among: [fixed(5), self.typed], reading: "ようです") == nil)
    }

    @Test("覚え違い(見ずらい)は，どれほど確かでも自動では直さず示す．辞書にもその綴りの語が載っているので，辞書では確かめない")
    func habitsAreSuggested() {
        let typed = ReadingCorrection(keys: "mizurai", reading: "ミズライ", score: -30, cost: 0)
        func midurai(_ gain: Double) -> ReadingCorrection { ReadingCorrection(keys: "midurai", reading: "ミヅライ", score: -30 + gain - 1, cost: 1) }
        #expect(rule.decision(among: [midurai(20), typed], reading: "みずらい") == .suggest(midurai(20)))
        #expect(rule.decision(among: [midurai(3), typed], reading: "みずらい", dictionary: { $0 == "みずらい" ? -8 : -20 }) == .suggest(midurai(3)))
        // 打った綴りのほうがもっともらしければ，その綴りの別の語とみる
        #expect(rule.decision(among: [midurai(-2), typed], reading: "みずらい") == nil)
    }

    @Test("R-20: 手のずれは 1 回の誤りとみなす．直した読みをずらして打つと打った並びになるなら，ほかの誤りを数えない")
    func handShift() {
        let typed = ReadingCorrection(keys: "ohsyouhoxsimsdu", reading: "オhsヨウホxシmsヅ", score: -60, cost: 0)
        var fixed = ReadingCorrection(keys: "ohayougozaimasu", reading: "オハヨウゴザイマス", score: -48, cost: 2)
        fixed.shiftedKeys = "ohsyouhoxsimsdu"
        #expect(rule.decision(among: [fixed, typed], reading: KanaWidth.hiragana(from: typed.reading)) == .apply(fixed))
        // ずれただけでは説明できない打ち間違いが残れば，その分だけ確率が下がる
        fixed.shiftedKeys = "ohsyouhoxsimsdi"
        #expect(rule.decision(among: [fixed, typed], reading: KanaWidth.hiragana(from: typed.reading)) != .apply(fixed))
    }

    @Test("左の文脈では直さないが，文脈を使わなければ直すものは，自動で直さず「もしかして」で示す．示さない設定では何もしない")
    func contextFreeSuggestion() {
        var typedInContext = typed
        typedInContext.contextFreeScore = -46
        var fixedInContext = fixed(4)
        fixedInContext.contextFreeScore = -30
        #expect(rule.decision(among: [fixedInContext, typedInContext], reading: "ようです") == .suggest(fixedInContext))
        #expect(ReadingCorrectionRule(level: .standard, suggests: false).decision(among: [fixedInContext, typedInContext], reading: "ようです") == nil)
        typedInContext.contextFreeScore = nil
        #expect(rule.decision(among: [fixedInContext, typedInContext], reading: "ようです") == nil)
    }

    @Test("控えめ・切るの設定では直さない")
    func levels() {
        #expect(ReadingCorrectionRule(level: .conservative).decision(among: [fixed(30), typed], reading: "ようです") == nil)
        #expect(ReadingCorrectionRule(level: .off).decision(among: [fixed(30), typed], reading: "ようです") == nil)
    }

    @Test("打ったままの読みがこちらの読みと違えば直さない(nn の読み方の違いなど)")
    func differentReading() {
        #expect(rule.decision(among: [fixed(30), typed], reading: "よーです") == nil)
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

    @Test("打ったままの読みが候補に無ければ，最後の候補と同じもっともらしさとみなす")
    func typedMissing() {
        let last = ReadingCorrection(keys: "youdemo", reading: "ヨウデモ", score: -32, cost: 2)
        #expect(rule.decision(among: [fixed(16), last], reading: "ようです", typedKeys: "youdesu") == .apply(fixed(16)))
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
        // 副詞の「少し」は連用形ではない
        let little = ClauseSplitter.clauses(of: [Word(text: "少し", readingCount: 3, startsWithPredicate: true), Word(text: "遅れた", readingCount: 4, startsWithPredicate: true)])
        #expect(little.map(\.text) == ["少し", "遅れた"])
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

    private static let particle = Word(text: "が", readingCount: 1, startsWithParticle: true, endsWithParticle: true, isFunctionWord: true)

    private func particle(_ text: String) -> Word {
        Word(text: text, readingCount: text.count, startsWithParticle: true, endsWithParticle: true, isFunctionWord: true)
    }

    @Test("読みを渡すと，句がそのまま 1 語になっている語を，語の中の助詞のあとで分ける(「彼は｜学生です」「来週の｜予定」「その｜店」)")
    func splitsPhraseWords() {
        let student = ClauseSplitter.clauses(of: [Word(text: "彼は学生", readingCount: 7, startsWithNoun: true), Word(text: "です", readingCount: 2)],
                                             reading: "かれはがくせいです")
        #expect(student == [.init(text: "彼は", readingCount: 3), .init(text: "学生です", readingCount: 6)])
        let plan = ClauseSplitter.clauses(of: [Word(text: "来週の予定", readingCount: 9, startsWithNoun: true)], reading: "らいしゅうのよてい")
        #expect(plan == [.init(text: "来週の", readingCount: 6), .init(text: "予定", readingCount: 3)])
        let shop = ClauseSplitter.clauses(of: [Word(text: "その店", readingCount: 4), particle("に")], reading: "そのみせに")
        #expect(shop == [.init(text: "その", readingCount: 2), .init(text: "店に", readingCount: 3)])
        // 語の中のカタカナは読みのひらがなと比べる．助詞が 2 つあれば 2 か所で分ける
        let bus = ClauseSplitter.clauses(of: [Word(text: "駅からバスで家", readingCount: 9, startsWithNoun: true)], reading: "えきからばすでいえ")
        #expect(bus.map(\.text) == ["駅から", "バスで", "家"])
        #expect(bus.map(\.readingCount) == [4, 3, 2])
        // 読みを渡さなければ分けない
        #expect(ClauseSplitter.clauses(of: [Word(text: "来週の予定", readingCount: 9, startsWithNoun: true)]).map(\.text) == ["来週の予定"])
    }

    @Test("読みを渡すと，語の中の名詞に続く形のあとでも分ける(「静かな｜公園」「新しい｜カバン」「広い｜庭」「同じ｜意見」「少し｜寒い」)")
    func splitsAfterAdnominalForms() {
        let words: [(String, String, [String], [Int])] = [
            ("静かな公園", "しずかなこうえん", ["静かな", "公園"], [4, 4]), ("新しいカバン", "あたらしいかばん", ["新しい", "カバン"], [5, 3]),
            ("広い庭", "ひろいにわ", ["広い", "庭"], [3, 2]), ("同じ意見", "おなじいけん", ["同じ", "意見"], [3, 3]),
            ("少し寒い", "すこしさむい", ["少し", "寒い"], [3, 3]), ("大きな机", "おおきなつくえ", ["大きな", "机"], [4, 3]),
        ]
        for (text, reading, texts, counts) in words {
            let clauses = ClauseSplitter.clauses(of: [Word(text: text, readingCount: reading.count, startsWithPredicate: true)], reading: reading)
            #expect(clauses.map(\.text) == texts, "\(text)")
            #expect(clauses.map(\.readingCount) == counts, "\(text)")
        }
        // 動詞の連用形の「い」(「買い物」「言い訳」)では分けない
        for (text, reading) in [("買い物", "かいもの"), ("言い訳", "いいわけ"), ("夜な夜な", "よなよな")] {
            let clauses = ClauseSplitter.clauses(of: [Word(text: text, readingCount: reading.count, startsWithNoun: true)], reading: reading)
            #expect(clauses.map(\.text) == [text], "\(text)")
        }
    }

    @Test("助詞と同じ字でも語の一部のものと，読みの位置が 1 通りに決まらないものは分けない(「男の子」「我が家」「自由が丘」「茹で卵」「冷や汗」「母は歯医者」)")
    func keepsWordsWithParticleLikeCharacters() {
        let words: [(String, String)] = [
            ("男の子", "おとこのこ"), ("我が家", "わがや"), ("自由が丘", "じゆうがおか"), ("茹で卵", "ゆでたまご"), ("冷や汗", "ひやあせ"),
            ("死に神", "しにがみ"), ("お気に入り", "おきにいり"), ("思い出", "おもいで"), ("水彩絵の具", "すいさいえのぐ"),
            // 「は」が読みのどこに当たるかが決まらない
            ("母は歯医者", "ははははいしゃ"),
        ]
        for (text, reading) in words {
            let clauses = ClauseSplitter.clauses(of: [Word(text: text, readingCount: reading.count, startsWithNoun: true)], reading: reading)
            #expect(clauses == [.init(text: text, readingCount: reading.count)], "\(text)")
        }
        // 読みが語の並びより短ければ，そのままにする
        #expect(ClauseSplitter.clauses(of: [Word(text: "来週の予定", readingCount: 9, startsWithNoun: true)], reading: "らいしゅう").map(\.text) == ["来週の予定"])
    }

    @Test("助詞のあとの，ひらがなだけの用言から新しい文節を始める(「常識が｜かけている」)．「て」のあとの補助動詞と，助詞と組になる語は前に付ける")
    func startsAtKanaPredicate() {
        let lacks = ClauseSplitter.clauses(of: [
            Word(text: "常識", readingCount: 5, startsWithNoun: true), Self.particle, Word(text: "かけている", readingCount: 5, startsWithPredicate: true),
        ])
        #expect(lacks.map(\.text) == ["常識が", "かけている"])
        // 助詞で終わる語(「駅では」)のあとも同じ
        let exists = ClauseSplitter.clauses(of: [
            Word(text: "駅", readingCount: 2, startsWithNoun: true), particle("には"), Word(text: "ある", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(exists.map(\.text) == ["駅には", "ある"])
        // 「て」「で」のあとの補助動詞は付けたまま
        let watching = ClauseSplitter.clauses(of: [
            Word(text: "眺めて", readingCount: 4, endsWithParticle: true, startsWithPredicate: true), Word(text: "いる", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(watching.map(\.text) == ["眺めている"])
        let reading = ClauseSplitter.clauses(of: [
            Word(text: "読ん", readingCount: 2, startsWithPredicate: true),
            Word(text: "で", readingCount: 1, startsWithParticle: true, endsWithParticle: true, startsWithConjunctiveParticle: true, isFunctionWord: true),
            Word(text: "みる", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(reading.map(\.text) == ["読んでみる"])
        // 助詞で始まる語が「て」で終わるとき(「に乗って」)も，補助動詞は付けたまま
        let riding = ClauseSplitter.clauses(of: [
            Word(text: "馬", readingCount: 2, startsWithNoun: true), Word(text: "に乗って", readingCount: 4, startsWithParticle: true, endsWithParticle: true),
            Word(text: "みたかった", readingCount: 5, startsWithPredicate: true),
        ])
        #expect(riding.map(\.text) == ["馬に", "乗ってみたかった"])
        let working = ClauseSplitter.clauses(of: [
            Word(text: "課題", readingCount: 3, startsWithNoun: true), Word(text: "に取り組んで", readingCount: 6, startsWithParticle: true, endsWithParticle: true),
            Word(text: "いる", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(working.map(\.text) == ["課題に", "取り組んでいる"])
        // 助詞と組になる語(「について」「という」「である」「ではない」)は付けたまま
        let companions: [(String, String)] = [("に", "ついて"), ("と", "いう"), ("で", "ある"), ("では", "ない"), ("に", "よって")]
        for (first, second) in companions {
            let clauses = ClauseSplitter.clauses(of: [
                Word(text: "規則", readingCount: 3, startsWithNoun: true), particle(first), Word(text: second, readingCount: second.count, startsWithPredicate: true),
            ])
            #expect(clauses.map(\.text) == ["規則" + first + second], "\(first)\(second)")
        }
        // ひらがなの副詞のあとと，接続詞
        let adverb = ClauseSplitter.clauses(of: [
            Word(text: "漢字", readingCount: 3, startsWithNoun: true), Word(text: "がさっぱり", readingCount: 5, startsWithParticle: true),
            Word(text: "わからない", readingCount: 5, startsWithPredicate: true),
        ])
        #expect(adverb.map(\.text) == ["漢字が", "さっぱり", "わからない"])
        let conjunction = ClauseSplitter.clauses(of: [
            Word(text: "委員会", readingCount: 5, startsWithNoun: true), Word(text: "および", readingCount: 3, startsWithPredicate: true),
            Word(text: "理事会", readingCount: 4, startsWithNoun: true),
        ])
        #expect(conjunction.map(\.text) == ["委員会", "および", "理事会"])
        // 副詞に「する」が続くときは付けたまま
        let clear = ClauseSplitter.clauses(of: [
            Word(text: "理由", readingCount: 3, startsWithNoun: true), Word(text: "がすっかり", readingCount: 5, startsWithParticle: true),
            Word(text: "した", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(clear.map(\.text) == ["理由が", "すっかりした"])
        // 名詞としても辞書にある語(「ついて」)でも付ける
        let about = ClauseSplitter.clauses(of: [
            Word(text: "規則", readingCount: 3, startsWithNoun: true), particle("に"), Word(text: "ついて", readingCount: 3, startsWithNoun: true, startsWithPredicate: true),
        ])
        #expect(about.map(\.text) == ["規則について"])
        // 名詞のあとの「で」(「バスで」)は接続助詞ではないので，続く用言から文節を始める
        let bus = ClauseSplitter.clauses(of: [
            Word(text: "バス", readingCount: 2, startsWithNoun: true), particle("で"), Word(text: "いく", readingCount: 2, startsWithPredicate: true),
        ])
        #expect(bus.map(\.text) == ["バスで", "いく"])
    }

    @Test("助詞から始まる並び(区切りを変えたあとの「がある」)では，助詞だけの文節を作らない")
    func keepsLeadingParticle() {
        let exists = Word(text: "ある", readingCount: 2, startsWithPredicate: true)
        #expect(ClauseSplitter.clauses(of: [particle("が"), exists]).map(\.text) == ["がある"])
        #expect(ClauseSplitter.clauses(of: [Word(text: "問題", readingCount: 4, startsWithNoun: true), particle("が"), exists]).map(\.text) == ["問題が", "ある"])
    }

    @Test("助詞に「する」「いる」の頭が続く 2 字の語は，助詞のあとで分ける(「掃除を｜してもらった」「公園に｜いました」)")
    func splitsLightVerbAfterParticle() {
        let cleaned = ClauseSplitter.clauses(of: [
            Word(text: "掃除", readingCount: 3, startsWithNoun: true), Word(text: "をし", readingCount: 2, startsWithParticle: true),
            Word(text: "てもらった", readingCount: 5, startsWithConjunctiveParticle: true),
        ])
        #expect(cleaned.map(\.text) == ["掃除を", "してもらった"])
        #expect(cleaned.map(\.readingCount) == [4, 6])
        let stayed = ClauseSplitter.clauses(of: [
            Word(text: "公園", readingCount: 4, startsWithNoun: true), Word(text: "にい", readingCount: 2, startsWithParticle: true), Word(text: "ました", readingCount: 3),
        ])
        #expect(stayed.map(\.text) == ["公園に", "いました"])
        // 助詞と助動詞だけの語(「にも」)と，接続助詞で始まる語(「てい」)は分けない
        let also = ClauseSplitter.clauses(of: [Word(text: "公園", readingCount: 4, startsWithNoun: true), particle("にも")])
        #expect(also.map(\.text) == ["公園にも"])
        let doing = ClauseSplitter.clauses(of: [
            Word(text: "歩い", readingCount: 3, startsWithPredicate: true),
            Word(text: "てい", readingCount: 2, startsWithParticle: true, startsWithConjunctiveParticle: true), Word(text: "た", readingCount: 1),
        ])
        #expect(doing.map(\.text) == ["歩いていた"])
    }

    @Test("句読点のあとは，どの語からも新しい文節を始める(「、｜という」「、｜お客様」)")
    func startsAfterPunctuation() {
        let quote = ClauseSplitter.clauses(of: [
            Word(text: "無理だ", readingCount: 3, startsWithNoun: true), Word(text: "、", readingCount: 1), Word(text: "という", readingCount: 3, startsWithParticle: true),
            Word(text: "話", readingCount: 3, startsWithNoun: true),
        ])
        #expect(quote.map(\.text) == ["無理だ", "、", "という", "話"])
        let guest = ClauseSplitter.clauses(of: [
            Word(text: "なお", readingCount: 2, startsWithPredicate: true), Word(text: "、", readingCount: 1), Word(text: "お", readingCount: 1),
            Word(text: "客様", readingCount: 5, startsWithNoun: true),
        ])
        #expect(guest.map(\.text) == ["なお", "、", "お客様"])
    }

    @Test("助詞のあとの，ひらがなで始まる用言は，前の文節に付けない(「彼に｜やり直す」「花が｜とても｜美しく」)")
    func keepsMixedPredicate() {
        let redo = ClauseSplitter.clauses(of: [
            Word(text: "彼", readingCount: 2, startsWithNoun: true), particle("に"), Word(text: "やり直す", readingCount: 5, startsWithPredicate: true),
        ])
        #expect(redo.map(\.text) == ["彼に", "やり直す"])
        #expect(redo.map(\.readingCount) == [3, 5])
        // 文の頭でも分けない
        #expect(ClauseSplitter.clauses(of: [Word(text: "やり直す", readingCount: 5, startsWithPredicate: true)]).map(\.text) == ["やり直す"])
        // 助詞で始まる語の中の複合動詞も，助詞のあとで分ける
        let again = ClauseSplitter.clauses(of: [Word(text: "彼", readingCount: 2, startsWithNoun: true), Word(text: "にやり直す", readingCount: 6, startsWithParticle: true)])
        #expect(again.map(\.text) == ["彼に", "やり直す"])
        // 連用形でないひらがな(副詞など)のあとは分ける
        let pretty = ClauseSplitter.clauses(of: [
            Word(text: "花", readingCount: 2, startsWithNoun: true), particle("が"), Word(text: "とても美しく", readingCount: 8, startsWithPredicate: true),
        ])
        #expect(pretty.map(\.text) == ["花が", "とても", "美しく"])
        #expect(pretty.map(\.readingCount) == [3, 3, 5])
        // 名詞のあと(「勉強した時」)は，これまでどおり前の文節に付ける
        let studied = ClauseSplitter.clauses(of: [Word(text: "勉強", readingCount: 5, startsWithNoun: true), Word(text: "した時", readingCount: 4, startsWithPredicate: true)])
        #expect(studied.map(\.text) == ["勉強した", "時"])
    }

    @Test("ひらがなの名詞と助詞に漢字の語が続く語は，助詞のあとでも分ける(「ことを｜思い出し」「うちの｜犬」)．「ひと言」は分けない")
    func splitsAfterKanaNounAndParticle() {
        let recall = ClauseSplitter.clauses(of: [
            Word(text: "昔", readingCount: 3, startsWithNoun: true), particle("の"), Word(text: "ことを思い出し", readingCount: 8, startsWithNoun: true),
            Word(text: "た", readingCount: 1),
        ])
        #expect(recall.map(\.text) == ["昔の", "ことを", "思い出した"])
        #expect(recall.map(\.readingCount) == [4, 3, 6])
        let dog = ClauseSplitter.clauses(of: [Word(text: "うちの犬", readingCount: 5, startsWithNoun: true)])
        #expect(dog.map(\.text) == ["うちの", "犬"])
        let word = ClauseSplitter.clauses(of: [Word(text: "ひと言", readingCount: 4, startsWithNoun: true)])
        #expect(word.map(\.text) == ["ひと言"])
    }

    @Test("接頭辞の「お」「ご」は，前の文節に付けず，続く語と同じ文節にする(「返事を｜お待ちしています」「もう｜お体は」「座って｜お待ちください」)")
    func movesHonorificPrefixToNextWord() {
        let waiting = ClauseSplitter.clauses(of: [
            Word(text: "返事", readingCount: 3, startsWithNoun: true), Word(text: "をお待ちし", readingCount: 5, startsWithParticle: true),
            Word(text: "ています", readingCount: 4, startsWithConjunctiveParticle: true),
        ])
        #expect(waiting.map(\.text) == ["返事を", "お待ちしています"])
        #expect(waiting.map(\.readingCount) == [4, 8])
        let body = ClauseSplitter.clauses(of: [
            Word(text: "もう", readingCount: 2, startsWithPredicate: true), Word(text: "お", readingCount: 1), Word(text: "体", readingCount: 3, startsWithNoun: true),
            particle("は"),
        ])
        #expect(body.map(\.text) == ["もう", "お体は"])
        let sitting = ClauseSplitter.clauses(of: [
            Word(text: "座っ", readingCount: 3, startsWithPredicate: true),
            Word(text: "てお", readingCount: 2, startsWithParticle: true, startsWithConjunctiveParticle: true),
            Word(text: "待ち", readingCount: 2, startsWithPredicate: true), Word(text: "ください", readingCount: 4, startsWithPredicate: true),
        ])
        #expect(sitting.map(\.text) == ["座って", "お待ちください"])
        #expect(sitting.map(\.readingCount) == [4, 7])
        // 続きがひらがなの「ておく」は，これまでどおり前に付ける
        let keeping = ClauseSplitter.clauses(of: [
            Word(text: "座っ", readingCount: 3, startsWithPredicate: true),
            Word(text: "てお", readingCount: 2, startsWithParticle: true, startsWithConjunctiveParticle: true), Word(text: "く", readingCount: 1),
        ])
        #expect(keeping.map(\.text) == ["座っておく"])
    }

    @Test("助詞で始まる語が動詞の連用形で終わるときも，続く補助動詞を付ける(「ボタンを｜押し間違えた」)")
    func attachesCompoundVerbAfterParticleWord() {
        let wrong = ClauseSplitter.clauses(of: [
            Word(text: "ボタン", readingCount: 3, startsWithNoun: true), Word(text: "を押し", readingCount: 3, startsWithParticle: true),
            Word(text: "間違え", readingCount: 4, startsWithPredicate: true), Word(text: "た", readingCount: 1),
        ])
        #expect(wrong.map(\.text) == ["ボタンを", "押し間違えた"])
        let begin = ClauseSplitter.clauses(of: [
            Word(text: "色", readingCount: 2, startsWithNoun: true), Word(text: "が変わり", readingCount: 4, startsWithParticle: true),
            Word(text: "始めた", readingCount: 4, startsWithPredicate: true),
        ])
        #expect(begin.map(\.text) == ["色が", "変わり始めた"])
    }

    @Test("敬称，「ような」「みたいな」，「て」のあとの「頂く」は前の文節に付ける(「山田さんは」「山のように」「空みたいな」「見せて頂きました」)")
    func attachesSuffixWords() {
        let name = ClauseSplitter.clauses(of: [
            Word(text: "山田", readingCount: 3, startsWithNoun: true), Word(text: "さんは", readingCount: 3, endsWithParticle: true, startsWithNoun: true),
            Word(text: "元気だ", readingCount: 4, startsWithNoun: true),
        ])
        #expect(name.map(\.text) == ["山田さんは", "元気だ"])
        // 助詞のあとの「さん」で始まる語と，副詞の「ちゃんと」は別の語
        let fish = ClauseSplitter.clauses(of: [Word(text: "猫", readingCount: 2, startsWithNoun: true), particle("に"), Word(text: "さんま", readingCount: 3, startsWithNoun: true)])
        #expect(fish.map(\.text) == ["猫に", "さんま"])
        let properly = ClauseSplitter.clauses(of: [Word(text: "毎日", readingCount: 4, startsWithNoun: true), Word(text: "ちゃんと", readingCount: 4, startsWithNoun: true)])
        #expect(properly.map(\.text) == ["毎日", "ちゃんと"])
        let like = ClauseSplitter.clauses(of: [
            Word(text: "山", readingCount: 2, startsWithNoun: true), particle("の"), Word(text: "ように", readingCount: 3, endsWithParticle: true, startsWithNoun: true),
            Word(text: "高い", readingCount: 3, startsWithPredicate: true),
        ])
        #expect(like.map(\.text) == ["山のように", "高い"])
        let sky = ClauseSplitter.clauses(of: [
            Word(text: "空", readingCount: 2, startsWithNoun: true), Word(text: "みたいな", readingCount: 4, startsWithNoun: true), Word(text: "色", readingCount: 2, startsWithNoun: true),
        ])
        #expect(sky.map(\.text) == ["空みたいな", "色"])
        // 助詞のあとの「みたい」は「見たい」
        let see = ClauseSplitter.clauses(of: [Word(text: "空", readingCount: 2, startsWithNoun: true), particle("を"), Word(text: "みたい", readingCount: 3, startsWithNoun: true)])
        #expect(see.map(\.text) == ["空を", "みたい"])
        let shown = ClauseSplitter.clauses(of: [
            Word(text: "見せ", readingCount: 2, startsWithPredicate: true),
            Word(text: "て", readingCount: 1, startsWithParticle: true, endsWithParticle: true, startsWithConjunctiveParticle: true, isFunctionWord: true),
            Word(text: "頂きました", readingCount: 7, startsWithPredicate: true),
        ])
        #expect(shown.map(\.text) == ["見せて頂きました"])
        // 名詞と助詞のあとの「下さい」は別の文節
        let water = ClauseSplitter.clauses(of: [Word(text: "水", readingCount: 2, startsWithNoun: true), particle("を"), Word(text: "下さい", readingCount: 4, startsWithPredicate: true)])
        #expect(water.map(\.text) == ["水を", "下さい"])
        // 敬称と助詞のあとに漢字の語が続く語は，その語から新しい文節を始める
        let video = ClauseSplitter.clauses(of: [Word(text: "山田", readingCount: 3, startsWithNoun: true), Word(text: "さんの写真", readingCount: 7, startsWithNoun: true)])
        #expect(video.map(\.text) == ["山田さんの", "写真"])
        #expect(video.map(\.readingCount) == [6, 4])
        // 名詞としても辞書にある補助動詞(「しまう」)も，「て」「で」のあとでは前に付ける
        let done = ClauseSplitter.clauses(of: [
            Word(text: "選ん", readingCount: 3, startsWithPredicate: true),
            Word(text: "で", readingCount: 1, startsWithParticle: true, endsWithParticle: true, startsWithConjunctiveParticle: true, isFunctionWord: true),
            Word(text: "しまう", readingCount: 3, startsWithNoun: true, startsWithPredicate: true),
        ])
        #expect(done.map(\.text) == ["選んでしまう"])
    }

    @Test("名詞のあとの 1 字の接尾辞は前の文節に付ける(「会員向けの」「県内の」「配布用として」)．動詞や名詞の「用」は別の文節")
    func attachesNounSuffix() {
        let members = ClauseSplitter.clauses(of: [
            Word(text: "会員", readingCount: 4, startsWithNoun: true), Word(text: "向けの", readingCount: 3, startsWithNoun: true), Word(text: "案内", readingCount: 4, startsWithNoun: true),
        ])
        #expect(members.map(\.text) == ["会員向けの", "案内"])
        let area = ClauseSplitter.clauses(of: [Word(text: "県", readingCount: 2, startsWithNoun: true), Word(text: "内の", readingCount: 3, startsWithNoun: true)])
        #expect(area.map(\.text) == ["県内の"])
        let handout = ClauseSplitter.clauses(of: [Word(text: "配布", readingCount: 3, startsWithNoun: true), Word(text: "用として", readingCount: 5, startsWithNoun: true)])
        #expect(handout.map(\.text) == ["配布用として"])
        // 送り仮名の付く動詞(「上がる」「感じる」)と，名詞の「用が」は付けない
        for text in ["上がる", "感じる", "用がある"] {
            let clauses = ClauseSplitter.clauses(of: [Word(text: "今日", readingCount: 3, startsWithNoun: true), Word(text: text, readingCount: text.count + 1, startsWithPredicate: true)])
            #expect(clauses.first?.text == "今日", "\(text)")
        }
        // 助詞のあとでは付けない
        let top = ClauseSplitter.clauses(of: [Word(text: "机", readingCount: 3, startsWithNoun: true), particle("の"), Word(text: "上に", readingCount: 3, startsWithNoun: true)])
        #expect(top.map(\.text) == ["机の", "上に"])
    }

    @Test("2 字の助詞で始まる語は，その助詞のあとで分ける(「昼寝でも｜してきたら」「学生では｜ない」)．「にもらう」は「に」「もらう」")
    func splitsAfterCompoundParticle() {
        let nap = ClauseSplitter.clauses(of: [
            Word(text: "散歩", readingCount: 3, startsWithNoun: true), Word(text: "でもし", readingCount: 3, startsWithParticle: true),
            Word(text: "てきたら", readingCount: 4, startsWithConjunctiveParticle: true),
        ])
        #expect(nap.map(\.text) == ["散歩でも", "してきたら"])
        #expect(nap.map(\.readingCount) == [5, 5])
        let student = ClauseSplitter.clauses(of: [Word(text: "学生", readingCount: 4, startsWithNoun: true), Word(text: "ではない", readingCount: 4, startsWithParticle: true)])
        #expect(student.map(\.text) == ["学生では", "ない"])
        let given = ClauseSplitter.clauses(of: [Word(text: "友人", readingCount: 4, startsWithNoun: true), Word(text: "にもらう", readingCount: 4, startsWithParticle: true)])
        #expect(given.map(\.text) == ["友人に", "もらう"])
    }

    @Test("語の途中で切れていた文節を付ける: 1 字の接尾辞・数と助数詞・1 字の接頭辞(「優勝者に」「二時半まで」「各都道府県」)")
    func attachesSuffixesAndCounters() {
        let winner = ClauseSplitter.clauses(of: [Word(text: "優勝", readingCount: 4, startsWithNoun: true), Word(text: "者に", readingCount: 3, startsWithNoun: true)])
        #expect(winner.map(\.text) == ["優勝者に"])
        // 時を表す語のあとの「家」は接尾辞ではない
        let home = ClauseSplitter.clauses(of: [Word(text: "今日", readingCount: 3, startsWithNoun: true), Word(text: "家に", readingCount: 2, startsWithNoun: true)])
        #expect(home.map(\.text) == ["今日", "家に"])
        let hour = ClauseSplitter.clauses(of: [Word(text: "二", readingCount: 1, startsWithNoun: true), Word(text: "時半まで", readingCount: 5, startsWithNoun: true)])
        #expect(hour.map(\.text) == ["二時半まで"])
        let each = ClauseSplitter.clauses(of: [Word(text: "各", readingCount: 2, startsWithNoun: true), Word(text: "都道府県", readingCount: 6, startsWithNoun: true)])
        #expect(each.map(\.text) == ["各都道府県"])
        let katakana = ClauseSplitter.clauses(of: [Word(text: "ユーティリティー", readingCount: 8, startsWithNoun: true), Word(text: "性が", readingCount: 3, startsWithNoun: true)])
        #expect(katakana.map(\.text) == ["ユーティリティー性が"])
    }

    @Test("「の」と「で」のあとの語を分けない: 「悪夢のような」「出かけるのやめ」「新しいのと」「寝込んでいる」「遊んでるよ」")
    func keepsFunctionWordsTogether() {
        let like = ClauseSplitter.clauses(of: [Word(text: "悪夢", readingCount: 3, startsWithNoun: true), Word(text: "のよう", readingCount: 3, startsWithParticle: true), Word(text: "な出来事", readingCount: 5)])
        #expect(like.map(\.text) == ["悪夢のような", "出来事"])
        let quit = ClauseSplitter.clauses(of: [Word(text: "出かける", readingCount: 4, startsWithPredicate: true), Word(text: "のやめ", readingCount: 3, startsWithNoun: true)])
        #expect(quit.map(\.text) == ["出かけるの", "やめ"])
        let thing = ClauseSplitter.clauses(of: [Word(text: "新しい", readingCount: 3, startsWithPredicate: true), Word(text: "のと", readingCount: 2, startsWithNoun: true)])
        #expect(thing.map(\.text) == ["新しいのと"])
        let sleep = ClauseSplitter.clauses(of: [
            Word(text: "寝込ん", readingCount: 3, startsWithPredicate: true),
            Word(text: "でいる", readingCount: 3, startsWithParticle: true, startsWithConjunctiveParticle: true),
        ])
        #expect(sleep.map(\.text) == ["寝込んでいる"])
        let play = ClauseSplitter.clauses(of: [
            Word(text: "遊ん", readingCount: 3, startsWithPredicate: true),
            Word(text: "でるよ", readingCount: 3, startsWithParticle: true, endsWithParticle: true, startsWithConjunctiveParticle: true, endsWithSentenceFinalParticle: true, isFunctionWord: true),
        ])
        #expect(play.map(\.text) == ["遊んでるよ"])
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
        let unknown = Data(#"{"keyboardLayout":"unknownLayout"}"#.utf8)
        #expect(try JSONDecoder().decode(Settings.self, from: unknown).keyboardLayout == .system)
    }

    @Test("大西配列・Colemak-DH・Workman も保存して読み直せる．macOS の OS が持つのは，それ以外の配列だけ")
    func englishLayouts() throws {
        for layout in [KeyboardLayout.onishi, .colemakDH, .workman] {
            var settings = Settings()
            settings.keyboardLayout = layout
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(Settings.self, from: data).keyboardLayout == layout)
            #expect(!layout.isProvidedByMacOS)
        }
        #expect(KeyboardLayout.allCases.filter(\.isProvidedByMacOS) == [.system, .abc, .us, .dvorak, .dvorakQwertyCommand, .colemak])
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

    @Test("先頭に BOM があっても，見出しと 1 行目の規則を読む")
    func byteOrderMark() {
        let rule = ProfileRule(applicationPrefix: "com.apple.Terminal", profile: .terminal)
        #expect(ProfileRuleCSV.parse("\u{FEFF}com.apple.Terminal,terminal\n") == [rule])
        #expect(ProfileRuleCSV.parse("\u{FEFF}app_id,mode\ncom.apple.Terminal,terminal\n") == [rule])
        #expect(ProfileRuleCSV.ruleLineCount("\u{FEFF}app_id,mode\ncom.apple.Terminal,terminal\n") == 1)
    }

    @Test("書き出すと注釈の行になる # で始まる名前は使えない．途中の # は使える")
    func numberSign() {
        #expect(!ProfileRuleCSV.isValidIdentifier("#tool.exe"))
        #expect(ProfileRuleCSV.isValidIdentifier("tool#1.exe"))
        let rules = [ProfileRule(applicationPrefix: "tool#1.exe", profile: .direct)]
        #expect(ProfileRuleCSV.parse(ProfileRuleCSV.write(rules)) == rules)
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
        theme.textDetail = HexColor("#AAAAAA")!
        #expect(theme.lowContrastPairs == [.textDetail, .textMuted, .selectionText, .correction])
    }

    @Test("薄くした色は，読めるコントラスト比に届くところまで濃くする．もとの色が届かなければ変えない")
    func fadedColor() {
        let white = HexColor("#FFFFFF")!
        #expect(white.faded(toward: HexColor("#336699")!, opacity: DefaultSettings.detailTextOpacity).hex == "#D8E2EC")
        #expect(HexColor("#999999")!.faded(toward: white, opacity: DefaultSettings.detailTextOpacity).hex == "#999999")
    }

    @Test("説明の文字の色が無い古いカスタムテーマは，補助の文字から決める．既定のままなら書かず，選んだ色は書く")
    func customThemeWithoutTextDetail() throws {
        func read(textMuted: String) throws -> CustomTheme {
            let json = ##"{"id":"t","name":"夕焼け","base":"automatic","surface":"#1E1E1E","text":"#FFFFFF","textMuted":"\##(textMuted)","selection":"#0169FF","##
                + ##""selectionText":"#FFFFFF","correction":"#FF375F","line":"#A9A8B6","cornerRadius":8,"branchStyle":"straight"}"##
            return try JSONDecoder().decode(CustomTheme.self, from: Data(json.utf8))
        }
        func written(_ theme: CustomTheme) throws -> [String: JSONValue] {
            try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(theme))
        }
        var theme = try read(textMuted: "#A9A8B6")
        #expect(theme.textDetail == theme.textMuted)
        #expect(try written(theme)["textDetail"] == nil)
        // 補助の文字が文字と同じ色なら，背景に近づけて薄くする．値は候補ウィンドウ(theme.rs)のテストと同じ
        #expect(try read(textMuted: "#FFFFFF").textDetail.hex == "#BCBCBC")
        // 補助の文字を変えても，説明の文字は変わらない(読み直しても同じ)
        theme.textMuted = HexColor("#CCCCCC")!
        #expect(try written(theme)["textDetail"] == .string("#A9A8B6"))
        #expect(try JSONDecoder().decode(CustomTheme.self, from: JSONEncoder().encode(theme)) == theme)
    }

    @Test("説明の文字を薄くする濃さは，デザイントークンの値と同じ")
    func detailOpacityMatchesToken() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let tokens = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: root.appendingPathComponent("design/tokens/tokens.json")))
        var value = tokens
        for key in ["opacity", "candidate", "selected-detail", "$value"] {
            guard case .object(let object) = value else { break }
            value = try #require(object[key])
        }
        #expect(value == .number(DefaultSettings.detailTextOpacity))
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
        let typed = ReadingCorrection(keys: "youdesu", reading: "ヨウデス", score: -9, cost: 0)
        // 直した読みの確率がおよそ 95% と 60% になる点数
        let likely = ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -1.4, cost: 2.5)
        let possible = ReadingCorrection(keys: "yoidesu", reading: "ヨイデス", score: -3.9, cost: 2.5)
        func decide(_ fixed: ReadingCorrection, _ sensitivity: CorrectionSensitivity) -> ReadingCorrectionRule.Decision? {
            ReadingCorrectionRule(level: .standard, sensitivity: sensitivity).decision(among: [fixed, typed], reading: "ようです")
        }
        #expect(decide(likely, .aggressive) == .apply(likely) && decide(likely, .standard) == .suggest(likely) && decide(likely, .cautious) == .suggest(likely))
        #expect(decide(possible, .aggressive) == .suggest(possible) && decide(possible, .standard) == .suggest(possible) && decide(possible, .cautious) == nil)
        #expect(ReadingCorrectionRule(level: .standard, suggests: false).decision(among: [likely, typed], reading: "ようです") == nil)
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

@Suite("学習の一時停止")
struct LearningPauseTests {
    @Test("止めているあいだは，学習する設定だけ「読むだけ」と同じになる．読むだけ・無効は変わらない")
    func effectiveLearning() {
        var settings = Settings()
        #expect(!settings.learningPaused)
        for mode in LearningMode.allCases {
            settings.learning = mode
            settings.learningPaused = false
            #expect(settings.effectiveLearning == mode)
            settings.learningPaused = true
            #expect(settings.effectiveLearning == (mode == .enabled ? .readOnly : mode))
        }
    }

    @Test("止めているかどうかは，設定のファイルの形に出ない")
    func notEncoded() throws {
        var settings = Settings()
        let plain = try SettingsCoding.encode(settings)
        settings.learningPaused = true
        #expect(try SettingsCoding.encode(settings) == plain)
        #expect(try SettingsCoding.decode(plain).learningPaused == false)
    }
}
