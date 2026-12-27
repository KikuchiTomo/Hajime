import HajimeDomain

/// 入力欄ひとつぶんの入力の状態を進める．キーを受け取り，画面への操作(ClientAction)の列を返す．
///
/// 状態は 4 つある．
/// - 何も組み立てていない
/// - 読みを組み立てている(ライブ変換の結果か読みを表示する)
/// - 候補を一覧から選んでいる(候補ウィンドウを出す)
/// - 文節格子で文節ごとに候補を選んでいる(格子のウィンドウを出す)
/// - 連想の一覧から選んでいる(R-18．元の一覧か文節格子の上で，選んでいる文節を連想の語に置き換えて見せる)
///
/// キーの意味はキー設定の表(Keymap．R-17)で決める．表の状態は，何も組み立てていない(入力文字なし)・読みを組み立てている(入力中)・
/// 候補を選んでいる(変換中．一覧と文節格子の両方)と，英数モード(英数)
@MainActor
public final class InputSession {
    private enum Phase: Equatable {
        case composing
        case selecting(CandidateSelection)
        case lattice(SegmentLattice)
        /// 連想の一覧(R-18)．origin は連想に切り替える前の一覧か文節格子．Esc でそこに戻る
        indirect case association(AssociationList, origin: Phase)
    }


    private let converter: any KanaKanjiConverting
    /// 候補を文脈で並べ替えるもの(検証木)．使うかは設定の candidateReranking で決める(rerankingScorer)
    private let scorer: (any CandidateScoring)?
    /// 別のモデルとの合議(ADR 0016 の案 2)．使うかは設定の jinenModel で決める(activeFusing)
    private let fusing: (any CandidateFusing)?
    private let lexicon: CachingLexicon
    private let usageDictionary: (any UsageDictionaryProviding)?
    private let settings: any SettingsReading

    public private(set) var mode: InputMode = .japanese
    /// いま処理しているキーが，決まったモードにするキー(handleModeKey)なら，そのコマンド
    private var modeKeyCommand: KeymapCommand?
    /// 今の入力先のプロファイル(最後に受けたキーの文脈)．表示の決まり(R-06 のライブ変換を控えめにする)に使う
    private var profile = AppProfile.standard
    /// 英数のときと IME を使わないアプリでも，IME の機能のキーを受け取るか(DefaultSettings.takesToolKeysInDirectMode)
    public let takesToolKeysInDirectMode: Bool
    private var composition = Composition()
    /// ローマ字の表．使う表の選択・カスタムの表の行・利用者が足した綴りが変わったときだけ作り直す
    private var romajiTable: (choice: RomajiTableChoice, rows: [RomajiRule], rules: [RomajiRule], table: RomajiTable) = (.standard, [], [], .standard)
    /// 記号をまとめる決まり．利用者の変えた決まりが変わったときだけ作り直す
    private var symbolSequences: (rules: [SymbolRule], set: SymbolSequenceSet) = ([], .standard)
    private var phase: Phase = .composing {
        didSet {
            // 読みの入力から変換へ移ったら，新しい変換(確定・取り消しでいったん読みの入力に戻るので，始め直しも数える)
            if case .composing = oldValue, !isComposingPhase(phase) { conversionSerial &+= 1 }
        }
    }
    /// 変換を始めた回数．分岐図に載せ，描く側が始め直しを見分けるのに使う(LatticePanel.conversionID)
    private var conversionSerial: UInt32 = 0

    private func isComposingPhase(_ phase: Phase) -> Bool {
        if case .composing = phase { return true }
        return false
    }
    /// 英単語の補正(R-02)
    private let corrector: EnglishWordCorrector
    /// ローマ字入力以外の入力方式．ローマ字入力は共通の処理が受け持つ
    private let styleHandlers: [InputStyle: any InputStyleHandling]
    /// 方式の側で文字を組み立てているもの(入力方式を途中で変えたときは，前の方式のものが残っていることがある)
    private var composingStyles: [any InputStyleHandling] { styleHandlers.values.filter(\.isComposing) }
    /// 親指シフト入力の同時打鍵の判定．ほかの入力方式では使わない
    private var thumbShift = ThumbShiftJudge()
    /// 取り込んだ同時打鍵の配列を使うときの判定(Settings.chordLayout)．NICOLA のときは使わない
    private var chordJudge = ChordJudge()
    /// 配列を作り直さないよう，設定の行と親指キーが変わったときだけ作る
    private var chordLayoutCache: (rules: [ChordRule], keys: ThumbShiftKeys, layout: ChordLayout?)?
    /// 決まっていない打鍵を受けたときの入力先
    private var thumbShiftContext = InputContext()
    /// ターミナルで打っている行(R-07)
    private let terminal = TerminalLine()
    /// 前のキーのときの入力方式．メニューなどで変わったら，組み立て中の文字を確定する
    private var lastInputStyle: InputStyle?
    /// 日本語の打ち間違いの補正(R-02)
    private let readingCorrector: ReadingCorrector
    /// 打鍵が止まったか．止まるまでは打っている途中の語をかなのまま見せる(LiveConversionRule)
    private var isSettled = false
    /// Space で出した分岐図を，利用者がまだ動かしていないか．自動で選ぶ文節は，候補が揃ってから選び直す(動かしたあとは変えない)
    private var latticeUntouched = false
    /// 注目している文節の長さを変えたときの先読み(読みと文節の位置ごと)．分岐図を出してから求めて足す
    private var resizePreviews: [ResizePreviewKey: (shorter: String?, longer: String?)] = [:]
    /// 文節の長さを変えたあと，打鍵の合間に分け直す残りの文節(長さを変えた文節の位置と読み)．分け直したら nil
    private var pendingRestResegmentation: RestResegmentation?
    /// 一覧で，打鍵が止まったあいだに候補を求め終えた文節の読み(変換器は読みごとに候補をためる．確定などで捨てるときに空にする)．
    /// Space で文節を入れ替えた文を作るときは，ここにある文節だけをすぐに使い，残りは打鍵の合間に求めて足す(listSubstitutionPending)
    private var listWarmedSegments: Set<String> = []
    /// 一覧を出したあと，打鍵の合間に文節の候補と並べ替えに使う変換を求めて，文節を入れ替えた文を出し直す読み．出し直したら nil
    private var listSubstitutionPending: String?

    /// 一覧に出す，文節を 1 か所だけ替えた文を作る格子の作り手．複合名詞の内側の境を切らずにまとめた文節は，まとめる前の区切りで分けて使う
    /// (まとめても，一覧での文節ごとの言い換えの順位を変えない)
    private var listLatticeBuilder: LatticeBuilder {
        var builder = latticeBuilder
        builder.usesBaselineClauses = true
        return builder
    }
    /// 合議を求め終える前に Space で出した一覧か．求め終えたら，合議の候補を足す
    private var listAwaitsFusion = false
    /// 一覧を出してから，利用者がまだ何もしていないか．あとから候補を足すとき，見せた候補をどこまで動かさないかを決める(extending)
    private var listUntouched = false
    /// 一覧で，文節を入れ替えた文の並べ替えに使う前後の語を含めた変換を求め終えた読み(打鍵の合間に求める)
    private var listContextReading: String?
    /// 予測のウィンドウに出す，続く語句の予測(読みごと)．打った文字を出してから求めて足す
    private var suggestionPredictions: (reading: String, candidates: [Candidate])?
    /// 予測のウィンドウに出している予測．出していなければ nil
    private var shownPrediction: ShownPrediction?
    /// 確定した直後に，確定する前に戻せる確定．次のキーまで持つ(キー設定の表の「確定の取り消し」「予測の確定を取り消し」)
    private var undoableCommit: UndoableCommit?
    /// 今受けているキーで取り消せる確定(キーを受けたときに undoableCommit から移す)
    private var undoingCommit: UndoableCommit?
    /// 打鍵が止まってから予測を出す設定(predictionDisplay が afterPause)で，打鍵が設定の時間止まったか．キーを受けるたびに false に戻す
    private var predictionPauseElapsed = false
    /// 予測を選んで読みを補った(設定 predictionKeepsComposing)読みと，その予測の候補．読みを変えるまでは予測の語句で見せ，その語句で確定する
    private var acceptedPrediction: (composition: Composition, candidate: Candidate)?
    /// 予測を選んで読みを補った直後に，補う前の読みに戻せる記録．次のキーまで持つ
    private var completedPrediction: PredictionCompletion?
    /// 今受けているキーで戻せる，予測で補った読み(キーを受けたときに completedPrediction から移す)
    private var undoingCompletion: PredictionCompletion?
    /// 確定を取り消した予測の読みと語句．同じ読みのあいだは出し直さない
    private var declinedPrediction: (reading: String, text: String)?
    /// 最後に出した入力中の候補のウィンドウ．変換を待っているあいだはこれを出しておく
    private var shownSuggestionPanel: CandidatePanel?
    /// 最後に求めた入力中の候補と，その読み．子音を打ちかけているあいだは，同じ読みならこれを使う
    private var suggestionMemo: (reading: String, candidates: [Candidate], prefix: SuggestionPrefix?)?
    /// carryingPending の中か
    private var carriesPending = false
    /// 最後に出した案内(学習の取り消しなど)．あとから足して出し直すときにも同じ案内を出す
    private var renderedNote: Note?
    /// 最後に出した組み立て中の文字
    private var renderedMarkedText: MarkedText?
    /// 入力先に見えている組み立て中の文字(どの経路で出したものも．読みのウィンドウを出すかを決めるのに使う)
    private var displayedText = ""
    /// 読みの全体が一致する辞書の語を，候補の上のほうに集める規則．nil なら集めない
    private let exactWords: ExactWordPlacement?
    /// 読みのウィンドウ(R-31)に出している読み．出していなければ nil
    private var shownReading: String?

    /// 打鍵が止まったあとの読み直し(複数の変換器の結果を比べ，変換が分かれた所に別の候補を示す)の状態
    private var rereading = RereadingState()
    /// 読み直しのチップ(別の候補のウィンドウ)を今出しているか．出しているあいだだけ，Tab とマウスで表記を入れ替える
    public private(set) var showsRereadingChip = false
    private struct ResizePreviewKey: Hashable {
        var reading: String
        var start: Int
        var length: Int
    }
    /// 前に打鍵が止まったときにライブ変換で見せた文と読み．打っている途中の文の先頭をこれに合わせ，ちらつかせない(LiveConversionRule.stabilized)
    private var settledLive: (candidate: Candidate, reading: String)?
    /// Space を押したときに見えていた，読み全体を変換した文(sentenceShownBeforeConversion)．変換しているあいだ，この文を 1 番目に置く．
    /// 合議は打鍵が止まったときの表示より先に求め終えることがあり，間に合うかは前に打った文や PC の速さで変わる．
    /// 変換器の今の第 1 候補をそのまま使うと，Space を押したときに見えている字が，間に合った回だけ別の字に変わる
    private var sentenceKeptInConversion: (candidate: Candidate, reading: String)?
    /// 打っているあいだの変換を待たずに裏で求めるか(setConversionArrivalHandler で届いたときの処理を入れたアプリだけ)．
    /// 待たないあいだは，前に見せた文にあとから打ったかなを足して見せ，届いたら出し直す(conversionDidArrive)
    private var defersLiveConversion = false
    /// 表示を出し直してもらう処理(setConversionArrivalHandler)．打鍵の合間に合議を求め終えたときにも呼ぶ
    private var conversionArrivalHandler: (@MainActor () -> Void)?
    /// 今の表示を作るあいだに，待たずに裏へ回した変換があったか
    private var renderAwaitsConversion = false
    /// 英単語の補正を，読みのもっともらしさを待たずに裏で求めているか．届いたときか，次のキーの前に決める
    private var correctionPending = false
    /// 最後にライブ変換で見せた文と，その読み．変換を待つあいだの表示の土台にする
    private var lastLive: ShownSentence?
    /// 最後に見せた，英単語の補正の前の部分．確定するときに同じ字を使う
    private var lastPrefix: (reading: String, text: String)?
    /// 最後に見せた，打っている途中に入れた区切りで分けて変換した文．確定するときに同じ字を使う
    private var lastPieces: (reading: String, boundaries: [Int], text: String)?

    /// ライブ変換で見せた文
    private struct ShownSentence {
        /// 見せた文字．末尾の短い語はかなのことがある
        var shown: String
        var reading: String
        /// 見せた文のもとの候補．無ければ読みのまま見せた
        var candidate: Candidate?
        /// 見せた文字のうち，変換して見せた所(末尾のかなのままの語を除く)と，その読みの長さ
        var converted: String
        var convertedCount: Int

        /// - Parameter held: かなのまま見せた末尾(LiveConversionRule.heldTail)
        init(candidate: Candidate?, shown: String, reading: String, held: Candidate.TrailingWord? = nil) {
            self.candidate = candidate
            self.shown = shown
            self.reading = reading
            if let candidate, candidate.text == shown {
                (converted, convertedCount) = (shown, reading.count)
            } else if let candidate, shown != reading, let held {
                (converted, convertedCount) = (String(candidate.text.dropLast(held.textCount)), reading.count - held.readingCount)
            } else {
                (converted, convertedCount) = ("", 0)
            }
        }
    }
    /// Shift を押して英字を打ち始め，英字のまま入れているところか(設定 shiftStartsAlphabet)
    private var alphabetRun = false
    /// 読みの先頭の「:」から打ったキー(「:bow」)．「:」で閉じたショートコードを絵文字にするのに使う(R-26)．
    /// 打ったキーと読みが対応しなくなったら(文字のキー以外を押したら)nil にする
    private var typedShortcode: String?
    /// 読みの先頭から打ったキー(アドレスに使う文字が続いているあいだ)．メールアドレスや URL の形になったら，打ったとおりの文字を読みにする(R-28)．
    /// 打ったキーと読みが対応しなくなったら(文字のキー以外を押したら)nil にする
    private var typedAddress: String?
    /// 色の値(「#ff8」)を打ったとおりに入れる前の，ふつうに読んだ組み立て中の文字．続きで色の値でないと分かったら(「#10dai」)，ここから読み直す
    private var typedCodeReading: Composition?
    /// Space で変換したときに，まだ求め終わっていなかった訂正のキーの並びと左の文脈．
    /// 訂正が届いたら applyLateCorrections で変換を直す．次のキーが来たら捨てる
    private var lateCorrection: (keys: [String], leftContext: String?)?
    /// 利用者が打っている途中に入れた文節の区切り(読みの先頭からの文字数)．分岐図ではここを必ず区切る
    private var forcedBoundaries: [Int] = []
    /// 分岐図で，注目している文節を数字で区切る状態か
    private var splitMode = false
    /// 分岐図で，その場で読みを打ち直している文節の位置と，打った読み(editSegment)．
    /// 分岐図は出したままにし，文節を移るキー・Space・Enter で打ち直した読みに替えて変換する
    /// direct は，打ち直しているあいだだけの英数入力(入力モードを切り替えるキーで替える．打った字をそのまま入れる)
    private var inlineEdit: (index: Int, typed: Composition, direct: Bool)?
    /// 今の時刻．候補を並べ替えて出し直してから番号キーを押すまでの時間を測る
    private let now: () -> ContinuousClock.Instant
    /// 注目している文節の候補を，出したあとで並べ替える前の並びと，並べ替えた時刻(selectInLattice)
    private var reordered: (start: Int, length: Int, texts: [String], at: ContinuousClock.Instant)?
    /// 分岐図を出したあとで，注目している文節の候補の点数を裏で求めているところ(採点が遅い環境)．出した時刻から
    /// DefaultSettings.shownReorderWindow のうちに求め終えたときだけ並べ替える．キーを押したらやめる
    private var shownScoring: ShownScoring?
    private typealias ShownScoring = (segment: SegmentLattice.Segment, context: LatticeBuilder.SegmentContext, reading: String, index: Int, since: ContinuousClock.Instant)
    /// 入力中の読みの途中に置いた入力位置(R-38)．末尾で打っているあいだは nil
    private var readingCaret: ReadingCaret?
    /// 英字入力の Tab で日本語にした語の英字．分岐図で Esc を押したら英字に戻す
    private var convertedFromEnglish: String?
    /// 再変換している元の文字．Esc で読みに戻さず，この文字のまま確定して元に戻す
    private var reconverting: String?
    /// 再変換している文字の，変換に使っている読みのほかの読み(「君」の きみ)．その読みの候補も並べる
    private var otherReadings: [String] = []
    /// 確定済みの文字の読みを辞書から求めるもの(再変換)．nil なら，OS が読みを教えた文字とかなだけの文字に限る
    private let surfaceReadings: (any SurfaceReadingLookup)?
    /// 組み立てを始めたときの，入力位置の前の文字列(打ち間違いの訂正の手がかり)
    private var compositionLeftContext: String?
    /// 打鍵が止まったときに読み全体を英単語として確定させる前の読み．止まったところが語の終わりとは限らないので，
    /// 続けてローマ字を打ったら(「san」で止まって「ntannsi」と続けたら)この読みに戻してから足す．次のキーを処理したら捨てる
    private var typedBeforeEnglishWord: Composition?
    /// Esc で打ったままに戻した英単語．そのまま日本語で確定したら，次から日本語にする(spellingsToRemember)
    private var declinedSpellings: [ShownSpelling] = []
    /// 見直した直後の表示か．打ち間違いの案内は見直した直後だけ出し，次のキーで消す
    /// (打つたびに直す前の文も変換すると，1 キーの処理が重くなるため)
    private var showsCorrectionNote = false
    /// 分岐図か一覧の足元に 1 回だけ出す案内(学習から消したとき)
    private var pendingNote: Note?
    /// 次に分岐図か一覧を出すときに 1 回だけ案内する，設定の変更の提案(文脈学習の段 3)
    private var pendingStyleProposal: CorrectionStyleProposal?
    /// 候補を表に広げているか(KeymapCommand.expandCandidates)．変換を終えるか読みに戻ると閉じる
    private var expandedCandidates = false
    /// 表示項目を減らす設定で，選んでいる候補の先の枝(語の意味・連想)を開いたか．連想変換のキーで開き，変換を始め直すまで開いたままにする
    private var branchDetailShown = false
    /// 先の枝の，今いる丸の位置(branchStations)．候補にいるあいだは nil．丸の中身に入っているあいだも，入った丸を覚えておく
    private var branchStation: Int?
    /// 描く側が，候補と先の枝を左へ出しているか(ウィンドウの右に入らないときは，枝を左右に反転して出す)．
    /// 矢印キーを表示の向きに効かせるために，描く側がキーを渡す前に入れる．先の枝へ入る矢印と，丸を進む矢印が左になる
    public var branchMirrored = false
    /// 矢印キーで木をたどるとき，今いる所が幹の上(文節)か．false なら候補の上にいる．
    /// 幹の上では，左右で文節を移り，下で候補へ下り，上で文字種へ上る．候補を移るキー(Space など)を押すと候補へ戻る
    private var trunkLevel = false
    /// 矢印キーで木をたどれるか．候補の先の枝へ移るキーが割り当てられているときだけ(ほかのキー設定では，幹の上にいる状態を作らない)
    private var treeNavigation: Bool {
        branchStations && !settings.current.keymap.strokes(for: .enterBranch, in: .converting).isEmpty
    }
    /// 入力文字なしで案内を出したか．出したら次のキーで消す
    private var showsTransientNote = false
    /// 変換中の候補の選択(表記)と文節の区切りの変更．直前の変更の取り消し(KeymapCommand.undoConversionEdit)で戻す
    private var conversionHistory = ConversionHistory<ConversionSnapshot>(depth: DefaultSettings.conversionUndoDepth)
    /// 全文を読みに戻したときの読み(KeymapCommand.backToReading)．読みを変えるまでは，ライブ変換がオンでも読みのまま見せ，
    /// 読みのまま確定する
    private var heldReading: Composition?
    /// Esc で英単語を戻した読みのうち，変換するとまた同じ英単語になるもの．読みを変えるまで，読みのまま(末尾の n は ん)見せて，そのまま確定する
    private var declinedReading: Composition?
    /// 打ったとおりの文字を読みにしたもの(メールアドレス・URL・0xff・#ff8800)．読みがこれと同じあいだは，Space の 1 番目も打ったとおりの文字にする
    private var typedLiteral: Composition?
    /// 開き括弧を打ったときに置いた，まだ確定していない閉じ括弧(R-28)．内側の括弧のものが先頭．
    /// 読みには入れず，組み立て中の文字の入力位置の右に見せ，確定するときに後ろへ付ける
    private var pendingClosers = ""
    /// いま足している開き括弧の後ろに，設定によらず置く閉じ括弧(配列の行が括弧の組を出すとき)
    private var placedCloser: Character?
    /// 入力位置の前にある文字列の終わり(打ち始めに受け取ったものに，そのあと確定した文字を足したもの)．
    /// 確定する文字とのあいだに空白を入れるか(AlphanumericSpacing)を決めるのに使う
    private var textBeforeCommit = ""
    /// 最後に確定した文字の長さ．次の入力の前に，その終わりが消されたかを見る(settleLastPhrase)
    private var lastCommittedLength = 0
    /// 入力欄を離れたために確定しているか(deactivate)．選んでいた候補を，選び直したものとして学習にも記録にも残さない
    private var commitsByLeaving = false
    /// 確定しても閉じ括弧を置いたままにするか(確定してから打ち続けるとき・句読点までの確定・予測の確定)
    private var keepsClosers = false

    /// 取り消しの段．変える前の表示と，そのときの読み(読みが変わったら戻さない)
    private struct ConversionSnapshot {
        var phase: Phase
        var reading: String
    }

    /// 変換中のキーを処理する前の状態．処理したあとと比べ，候補の選択や文節の区切りが変わっていれば取り消しの段にする
    private struct EditBaseline {
        var snapshot: ConversionSnapshot
        var look: EditLook
        var run: ConversionHistory<ConversionSnapshot>.Run?
        var undoes: Bool
    }

    /// 取り消しの段を作るかを決めるための見た目．文節の区切りと選んでいる文字だけを比べ，注目している文節の位置は比べない
    private enum EditLook: Equatable {
        case lattice([Piece])
        case list(text: String, readingCount: Int)
        case none

        struct Piece: Equatable {
            var start: Int
            var length: Int
            var text: String
        }
    }

    /// 使い方の記録(回数だけ)．記録しないときは nil
    private let usage: (any UsageRecording)?
    /// 直した変換の記録(文脈学習．R-33)に書くもの．記録しないときは nil
    private let correctionRecorder: CorrectionRecorder?
    /// 今の入力を，学習を使わずに変換しているか(「学習を使わずに変換」)．入力を終えるまで，直した変換も記録しない
    private var learningSuspended = false
    /// 最後に受けた操作の入力欄が，打った内容を覚えてほしくない欄か(InputContext.isPrivate)
    private var isPrivateField = false
    /// 今の入力の内容(選び直した候補，戻した補正など)を記録してよいか．打った内容を記録するものは，書く前にこれを確かめる．
    /// パスワードなどの秘密の欄の入力は，ここに来る前に分かれる(leaveForSecureField)
    private var recordsInput: Bool { !learningSuspended && !isPrivateField }
    /// 今の入力が，確定を取り消して戻したものか．確定し直したときの直しを，取り消したあとの選び直しとして記録する
    private var reopenedCommit = false
    /// Space で出した分岐図の，利用者が動かす前の形．文節の長さを変えて確定したときに，最初に見せた文と比べて直した語を求める
    private var shownLattice: SegmentLattice?
    /// この入力欄で打って確定した文字の末尾．直した語の前の語を知るのに使い，ファイルには直した変換の記録の一部としてだけ残る．
    /// 打った内容を記録してはいけない欄では持たない(recordsInput)
    private var typedText = ""
    /// 今の入力の前にある文字のうち，この入力欄で打って確定した末尾．続きでなければ空
    private var compositionTypedBefore = ""
    /// 戻した補正を覚えるところ．無ければ覚えない
    private let rejections: (any CorrectionRejectionRecording)?
    private let predictionHiding: (any PredictionHiding)?
    /// 連想変換の語を引く(R-18)
    private let associationFinder: AssociationFinder
    /// 候補ウィンドウの案内と注記に出すキーの名前の書き方
    private let keyNames: KeyNameStyle
    /// 分岐図で，選んでいる候補の先の枝(語の意味・連想・変換マクロ)を別々の丸として出し，矢印キーでたどれるようにするか．
    /// 候補のウィンドウがその形を描けるアプリ(macOS)だけ true にする．false なら，連想変換のキーで連想と変換マクロを 1 つの一覧に出す
    private let branchStations: Bool
    /// 分岐図で，長い文をまとまりに区切って 1 つずつ出し，文節へ移るキーを出しているまとまり(区切らないときは選んでいる文節のまわり)に付けるか．
    /// 候補のウィンドウがまとまりを描けるアプリ(macOS と Windows)だけ true にする．先の枝の丸(branchStations)とは別に決める
    private let groupsBranchSegments: Bool
    /// 絵文字と記号のパレットに使うもの(R-26)．パレットを描けないアプリでは nil で，パレットのキーは何もしない
    private let paletteServices: PaletteServices?
    /// 開いているパレット．開いているあいだのキーはパレットが受ける
    private var palette: PaletteSession?
    /// パレットを開いているあいだ，入力先に組み立て中の文字として出している文字(PaletteServices.showsSelectionInClient)．出していなければ nil
    private var paletteClientText: String?

    /// - Parameters:
    ///   - typoService: 打ち間違いの訂正を別のところで求めるもの．nil なら変換器で求める(テストと Zenzai の無いとき)
    ///   - associations: 取り込んだ連想の辞書を引くもの(R-18)．nil なら連想変換のキーはふつうの変換と同じに動く
    ///   - keyNames: 候補ウィンドウの案内と注記に出すキーの名前の書き方(入力メソッドを動かす OS に合わせる)
    ///   - usageDictionary: 同音異義語の使い分けの辞書(R-08)．nil ならこのリポジトリで書いた組だけを使う
    ///   - palette: 絵文字と記号のパレットに使うもの(R-26)．パレットを描けるアプリだけが渡す
    ///   - calendar: 変換マクロの日時(`{date}` など．R-22)．nil なら日時の名前は置き換えない
    ///   - scorer: 候補の 2 番目から後ろを文脈で並べ替えるもの(検証木．ADR 0016)．nil か設定の candidateReranking がオフなら並べ替えない
    ///   - fusing: 別のモデルでも変換して合わせるもの(合議．ADR 0016 の案 2)．nil か設定の jinenModel が「使わない」なら合わせない
    ///   - corrections: 直した変換の記録(文脈学習．R-33)．nil か calendar が nil なら記録しない
    public init(converter: any KanaKanjiConverting, lexicon: any EnglishLexicon, settings: any SettingsReading, usage: (any UsageRecording)? = nil,
                typoService: (any TypoCorrecting)? = nil, associations: (any AssociationLookup)? = nil, keyNames: KeyNameStyle = .mac,
                branchStations: Bool = false, groupsBranchSegments: Bool = false,
                rejections: (any CorrectionRejectionRecording)? = nil, predictionHiding: (any PredictionHiding)? = nil,
                usageDictionary: (any UsageDictionaryProviding)? = nil, palette: PaletteServices? = nil, calendar: (any CalendarReading)? = nil,
                scorer: (any CandidateScoring)? = nil, fusing: (any CandidateFusing)? = nil, corrections: (any CorrectionLedgerStoring)? = nil,
                surfaceReadings: (any SurfaceReadingLookup)? = nil,
                exactWords: ExactWordPlacement? = .standard, takesToolKeysInDirectMode: Bool = DefaultSettings.takesToolKeysInDirectMode, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
        self.exactWords = exactWords
        self.takesToolKeysInDirectMode = takesToolKeysInDirectMode
        self.correctionRecorder = if let corrections, let calendar { CorrectionRecorder(store: corrections, calendar: calendar) } else { nil }
        self.surfaceReadings = surfaceReadings
        self.scorer = scorer
        self.fusing = fusing
        self.paletteServices = palette
        self.predictionHiding = predictionHiding
        self.usageDictionary = usageDictionary
        self.keyNames = keyNames
        self.branchStations = branchStations
        self.groupsBranchSegments = groupsBranchSegments
        self.rejections = rejections
        self.converter = converter
        let lexicon = CachingLexicon(lexicon)
        self.lexicon = lexicon
        self.settings = settings
        self.usage = usage
        self.associationFinder = AssociationFinder(lookup: associations, settings: settings, calendar: calendar)
        let classifier = WordLanguageClassifier(lexicon: lexicon, converter: converter, settings: settings)
        self.corrector = EnglishWordCorrector(lexicon: lexicon, settings: settings, converter: converter, classifier: classifier)
        self.readingCorrector = ReadingCorrector(converter: converter, settings: settings, usesProvidedCorrections: typoService != nil,
                                                reviewsPendingRomaji: typoService?.scoresPendingRomaji ?? false)
        self.styleHandlers = [
            .english: EnglishInput(converter: converter, classifier: classifier, settings: settings, behavior: .manual),
            .englishAuto: EnglishInput(converter: converter, classifier: classifier, settings: settings, behavior: .automatic),
            .kana: KanaInput(),
            .thumbShift: ThumbShiftInput(),
        ]
    }

    /// 組み立て中の文字があるか．置いてある閉じ括弧だけが残っているときも，入力先に見えているので組み立て中とする
    public var isComposing: Bool { hasComposition || !pendingClosers.isEmpty }

    /// 読みか EN 入力の英字を組み立てているか
    private var hasComposition: Bool { !composition.isEmpty || !composingStyles.isEmpty }

    /// 読みが無く，置いてある閉じ括弧だけが残っているか(括弧の中で句読点まで確定したあとなど)
    private var holdsOnlyClosers: Bool { !hasComposition && !pendingClosers.isEmpty }

    /// 打っているあいだの変換を裏で求め，届いたときに handler を呼ぶようにする．handler は conversionDidArrive を呼んで表示を出し直す．
    /// nil なら今までどおり，キーの処理の中で変換を待つ
    public func setConversionArrivalHandler(_ handler: (@MainActor () -> Void)?) {
        defersLiveConversion = handler != nil
        conversionArrivalHandler = handler
        converter.setArrivalObserver(handler)
    }

    /// 裏で求めていた変換が届いた．打っている途中なら，届いた変換で表示を出し直す(変わらなければ何も返さない)．
    /// 呼んだあとは followUps も呼び直す(変換を待っていて求められなかった予測を求める)
    public func conversionDidArrive(context: InputContext) -> [ClientAction] {
        withReading {
            if let shown = shownScoring, case .lattice(var current) = phase {
                shownScoring = nil
                return replaceFocused(in: &current, with: latticeBuilder.scored(shown.segment, reading: shown.reading, context: shown.context), context: context)
            }
            if awaitsFusionForList, activeFusing?.hasFusion(for: composition.conversionReading) == true {
                // 一覧を出したあとで合議を求め終えた．見せた候補は動かさず，合議の候補を足す
                listAwaitsFusion = false
                if case .selecting(let shown) = phase { phase = .selecting(extending(shown, with: makeSelection(focus: .candidate(0)))) }
                return rerender(context: context)
            }
            guard defersLiveConversion, phase == .composing, !composition.isEmpty, readingCaret == nil else { return [] }
            if correctionPending { updateCorrection(waits: false) }
            return rerender(context: context)
        }
    }

    /// 注目している文節の候補を並べ替えて出し直す．直後の番号キーが前の並びを指せるよう，前の並びを覚える(selectInLattice)
    private func replaceFocused(in lattice: inout SegmentLattice, with final: SegmentLattice.Segment, context: InputContext) -> [ClientAction] {
        guard final != lattice.focused else { return [] }
        let before = lattice.focused.candidates.map(\.text)
        if before != final.candidates.map(\.text) {
            reordered = (lattice.focused.readingStart, lattice.focused.readingLength, before, now())
        }
        lattice.segments[lattice.focusedIndex] = final
        phase = .lattice(lattice)
        return rerender(context: context)
    }

    /// 変換が届いたあとに，followUps を呼び直すものがあるか(変換を待っていて求められなかった予測)
    public var needsFollowUpsAfterArrival: Bool {
        // 候補を足した一覧が，点数や文節を替えた文を待っている
        if case .selecting = phase { return listUntouched && listSubstitutionPending == composition.conversionReading }
        guard defersLiveConversion, phase == .composing, !composition.isEmpty, !isSettled, predictionsShown else { return false }
        converter.setDeferring(true)
        defer {
            converter.setDeferring(false)
            _ = converter.consumeDeferredMiss()
        }
        return suggestionPredictions?.reading != predictionTarget().reading
    }

    /// 前のキーで待たずに裏へ回した調べもの(英単語の補正)を，待って済ませる．
    /// 次のキーは前のキーまでの結果を前提に進めるので，キーを処理する前に必ず呼ぶ(結果は待って求めたときと同じになる)．
    /// 調べものは軽い変換で，ふつうは次のキーの前に届いている．届いていないときだけ，ここで待つ
    private func settleDeferredLookups() {
        if correctionPending { updateCorrection(waits: true) }
    }

    /// 今の表示が，裏で求めている変換を待っているか(届いたら conversionDidArrive で出し直す)
    public var awaitsConversion: Bool { phase == .composing && renderAwaitsConversion }

    /// 待たずに裏へ回した変換があったか．確かめた結果は，今の表示を作り終えるまで覚えておく
    private func missedConversion() -> Bool {
        if converter.consumeDeferredMiss() { renderAwaitsConversion = true }
        return renderAwaitsConversion
    }

    /// 変換を待つあいだに見せる文．前に見せた文に，あとから打ったかなを足す
    private func pendingLiveText(for reading: String) -> String {
        if let last = lastLive, reading.hasPrefix(last.reading) {
            return last.shown + reading.dropFirst(last.reading.count)
        }
        if let settled = settledLive, reading.hasPrefix(settled.reading) {
            return settled.candidate.text + reading.dropFirst(settled.reading.count)
        }
        return reading
    }

    // MARK: - 外からの操作

    /// 決まったモードにするキー(Windows の ImeOn・ImeOff)．キー設定の表によらず target にし，何度押しても同じ．
    /// 組み立て中・パレット・秘密の欄・IME を使わないアプリでは，表で「日本語入力」「英数入力」にしたキーと同じに動く
    public func handleModeKey(to target: InputMode, context: InputContext) -> KeyResult {
        modeKeyCommand = target == .japanese ? .japaneseMode : .directMode
        defer { modeKeyCommand = nil }
        return handle(KeyEvent(target == .japanese ? .kana : .eisu), context: context)
    }

    public func handle(_ event: KeyEvent, context: InputContext) -> KeyResult {
        // 単独で押した修飾キーは，今の状態で割り当てたコマンドがあるときだけ受け取る．無ければ，押さなかったのと同じにする
        if event.key.isSolo, context.isSecure || palette != nil || lookUp(event, context: context) == nil { return .passThrough }
        listUntouched = false
        shownScoring = nil
        let usesThumbShift = settings.current.inputStyle == .thumbShift
        // 同時打鍵を判定しない入力方式とパスワード欄では，ここでは何もしない
        guard !context.isSecure, usesThumbShift || !isThumbShiftIdle else { return handleDecided(event, context: context) }
        if usesThumbShift, modeKeyCommand == nil, let result = judgeThumbShift(event, context: context) { return result }
        // 判定しないキー(Enter・矢印・修飾キーの組み合わせなど)は，決まっていない打鍵を決めてから処理する
        let decided = resolveThumbShift()
        let result = handleDecided(event, context: context)
        return KeyResult(handled: result.handled, actions: decided + result.actions)
    }

    // MARK: - 親指シフト入力(R-05)

    /// 決まっていない打鍵を決めるまで，最後のキーから待つ時間(ミリ秒)．無ければ nil．
    /// 待つあいだに次のキーが来なければ，resolveThumbShift を呼ぶ
    public var thumbShiftWait: Int? {
        let window = settings.current.thumbShiftWindow
        return chordJudge.wait(window: window) ?? thumbShift.wait(window: window)
    }

    /// 決まっていない打鍵も，押している・待っているシフトのキーも無いか
    private var isThumbShiftIdle: Bool { thumbShift.isIdle && chordJudge.isIdle }

    /// 取り込んだ同時打鍵の配列．使わないとき(NICOLA)は nil
    private var chordLayout: ChordLayout? {
        let current = settings.current
        guard current.usesChordLayout else { return nil }
        let rules = current.chordRules ?? []
        if let cache = chordLayoutCache, cache.rules == rules, cache.keys == current.thumbShiftKeys { return cache.layout }
        let layout = current.chordLayout
        chordLayoutCache = (rules, current.thumbShiftKeys, layout)
        return layout
    }

    /// ほかのキーもすべて渡してもらうか．組み立て中のほかに，パレットを開いているあいだと，決まっていない打鍵を持っているあいだ
    public var wantsAllKeys: Bool { isComposing || isPaletteOpen || !isThumbShiftIdle }

    /// キーを離したことを知りたいか(release)．決まっていない打鍵があるあいだだけ
    public var wantsKeyReleases: Bool { !isThumbShiftIdle }

    /// キーを離した．親指シフト入力で，決まっていない打鍵を判定時間を待たずに決める．
    /// 離したことを知らせない OS では呼ばなくてよい(判定時間が過ぎたときに resolveThumbShift で決まる)
    public func release(_ event: KeyEvent) -> [ClientAction] {
        guard !isThumbShiftIdle else { return [] }
        if !chordJudge.isIdle {
            guard let layout = chordLayout else {
                chordJudge = ChordJudge()
                return []
            }
            return perform(chordJudge.release(event, at: event.pressedAt ?? 0, layout: layout))
        }
        if let thumb = settings.current.thumbShiftKeys.thumb(for: event.key) { return perform(thumbShift.release(thumb: thumb)) }
        guard let label = event.keyLabel, let time = event.pressedAt else { return [] }
        return perform(thumbShift.release(character: label, at: time))
    }

    /// 親指シフトの判定で使う表．同時打鍵の配列(chordLayout)を選んでいるときは NICOLA
    private var thumbShiftLayout: ThumbShiftLayout { settings.current.thumbShiftLayout.thumbShiftLayout ?? .nicola }

    /// 判定時間が過ぎた．決まっていない打鍵を，今の組で決めて処理する
    public func resolveThumbShift() -> [ClientAction] {
        guard !isThumbShiftIdle else { return [] }
        if !chordJudge.isIdle {
            // 配列を使わなくなっていたら，待っていた打鍵は捨てる
            guard let layout = chordLayout else {
                chordJudge = ChordJudge()
                return []
            }
            return perform(chordJudge.flush(layout: layout))
        }
        return perform(thumbShift.flush())
    }

    /// 親指シフト入力の文字のキーか親指キーなら，同時打鍵を判定し，決まった打鍵を処理する．判定しないキーなら nil
    private func judgeThumbShift(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        // 英数のモード・IME を使わないアプリ・英字を打っている文節の打ち直しでは判定しない
        guard mode == .japanese, context.profile != .direct, inlineEdit?.direct != true, !event.isKeypad else { return nil }
        let current = settings.current
        let chords = chordLayout, layout = thumbShiftLayout
        // Shift の面に行のあるキー．待たずに決める
        if let output = chords.map({ $0.shiftedOutput(for: event) }) ?? layout.shiftedOutput(for: event) {
            let decided = resolveThumbShift()
            thumbShiftContext = context
            return KeyResult(handled: true, actions: decided + perform(output: output, for: event))
        }
        guard event.modifiers.isEmpty else { return nil }
        if let chords { return judgeChord(event, layout: chords, context: context) }
        let thumb = current.thumbShiftKeys.thumb(for: event.key)
        if thumb == nil {
            guard let label = ThumbShiftLayout.key(of: event), layout.uses(label) else { return nil }
        }
        // 打ち始めのときだけ届く入力位置の前の文字列を，決まるまで持っておく
        let strokesContext = thumbShift.isIdle ? context : thumbShiftContext
        thumbShiftContext = strokesContext
        let time = event.pressedAt ?? 0
        var strokes = thumb.map { thumbShift.press(thumb: $0, event: event, at: time, window: current.thumbShiftWindow) }
            ?? thumbShift.press(character: event, at: time, window: current.thumbShiftWindow)
        // 時刻が分からないキーは，待っても同時かを決められないので，単独とみなす
        if event.pressedAt == nil || thumbShiftWait == 0 { strokes += thumbShift.flush() }
        return KeyResult(handled: true, actions: perform(strokes))
    }

    /// 取り込んだ同時打鍵の配列で，配列にあるキーなら判定して，決まった打鍵を処理する．配列にないキーなら nil
    private func judgeChord(_ event: KeyEvent, layout: ChordLayout, context: InputContext) -> KeyResult? {
        guard layout.name(of: event) != nil else { return nil }
        let strokesContext = chordJudge.isIdle ? context : thumbShiftContext
        thumbShiftContext = strokesContext
        let window = settings.current.thumbShiftWindow
        var strokes = chordJudge.press(event, at: event.pressedAt ?? 0, window: window, layout: layout)
        // 時刻が分からないキーは，待っても同時かを決められないので，待たずに今の組で決める
        if event.pressedAt == nil || thumbShiftWait == 0 { strokes += chordJudge.settle(layout: layout) }
        return KeyResult(handled: true, actions: perform(strokes))
    }

    /// 決まった打鍵を順に処理する
    private func perform(_ strokes: [ChordJudge.Stroke]) -> [ClientAction] {
        strokes.flatMap { stroke in
            switch stroke {
            case .text(let output, let event): perform(output: output, for: event)
            case .plain(let event): performKey(event)
            }
        }
    }

    /// 決まった打鍵を順に処理する
    private func perform(_ strokes: [ThumbShiftJudge.Stroke]) -> [ClientAction] {
        let layout = thumbShiftLayout
        return strokes.flatMap { stroke in
            switch stroke {
            case .character(let event, let thumb):
                ThumbShiftLayout.key(of: event).flatMap { layout.output(forKey: $0, thumb: thumb) }.map { perform(output: $0, for: event) } ?? performKey(event)
            case .thumb(let event):
                performKey(event)
            }
        }
    }

    /// 配列の行の出力(ChordOutput)を順に処理する．文字は，打ったキー(event)で入ったものとして読みに足す
    private func perform(output: String, for event: KeyEvent) -> [ClientAction] {
        guard let output = ChordOutput(output) else { return [] }
        let actions = output.steps.flatMap { perform($0, for: event) }
        // 送ったキーは，あとの確定より遅れてアプリに届く．あとに確定が続く改行は，順が入れ替わらないよう文字として入れる
        let lastCommit = actions.lastIndex { if case .commit = $0 { true } else { false } } ?? 0
        return actions.enumerated().map { index, action in
            index < lastCommit && action == .sendKey(KeyEvent(.enter)) ? .commit("\n") : action
        }
    }

    /// 配列の行の出力の操作を 1 つ処理する
    private func perform(_ step: ChordOutput.Step, for event: KeyEvent) -> [ClientAction] {
        /// 打ったキーの時刻のまま，ほかのキーを打ったことにする
        func performOther(_ key: KeyEvent.Key, _ modifiers: KeyEvent.Modifiers = []) -> [ClientAction] {
            performKey(KeyEvent(key, modifiers: modifiers, pressedAt: event.pressedAt))
        }
        switch step {
        case .text(let text):
            return performKey(chordEvent(event, text: text))
        case .pair(let open, let close):
            placedCloser = close.first
            defer { placedCloser = nil }
            return performKey(chordEvent(event, text: open))
        case .key(.character(let sent), []):
            return thumbShiftContext.canSendKeys ? [.sendKey(KeyEvent(.character(sent)))] : [.commit(String(sent))]
        case .key(let key, let modifiers):
            return performOther(key, modifiers)
        case .ownKey:
            return performKey(event)
        case .type(let typed):
            return performOther(.character(typed))
        case .commit:
            return isComposing ? performOther(.enter) : []
        case .cancel:
            var actions: [ClientAction] = []
            // 候補から読みへ，読みから取り消しへと戻るので，組み立てが終わるまでくり返す
            for _ in 0..<DefaultSettings.maximumCancelSteps where isComposing { actions += performOther(.escape) }
            return actions
        case .mode(let mode):
            modeKeyCommand = mode == .japanese ? .japaneseMode : .directMode
            defer { modeKeyCommand = nil }
            return handleDecided(KeyEvent(mode == .japanese ? .kana : .eisu), context: thumbShiftContext).actions
        }
    }

    /// 打ったキー(event)で，配列の行の文字 text が入ったことにしたキー
    private func chordEvent(_ event: KeyEvent, text: String) -> KeyEvent {
        var typed = event
        typed.modifiers = []
        if case .character = event.key {} else { typed = KeyEvent(.character(text.first ?? " "), pressedAt: event.pressedAt) }
        typed.chordText = chordText(text)
        return typed
    }

    /// 句読点と「・」は，ローマ字入力・かな入力と同じく設定の文字にする
    private func chordText(_ text: String) -> String {
        let current = settings.current
        return switch text {
        case "、": current.punctuation.comma
        case "。": current.punctuation.period
        case "・": current.slash.text
        default: text
        }
    }

    /// 決まった打鍵の 1 つを処理する．打ったキーはもうアプリに渡せないので，アプリに渡すはずの文字と空白は確定して入れ，
    /// 配列の行が出した操作(Backspace・矢印など)は，アプリにそのキーを送る
    private func performKey(_ event: KeyEvent) -> [ClientAction] {
        let result = handleDecided(event, context: thumbShiftContext)
        guard !result.handled else { return result.actions }
        return result.actions + [passed(event)].compactMap { $0 }
    }

    private func passed(_ event: KeyEvent) -> ClientAction? {
        switch event.key {
        case .character(let character) where event.modifiers.isEmpty: .commit(String(character))
        case .space where event.modifiers.isEmpty: .commit(" ")
        case .character, .backspace, .delete, .enter, .escape, .left, .right, .up, .down, .home, .end, .pageUp, .pageDown:
            !thumbShiftContext.canSendKeys ? nil : .sendKey(KeyEvent(event.key, modifiers: event.modifiers))
        default: nil
        }
    }

    /// 1 つのキーを処理する．親指シフト入力では，同時打鍵を判定したあとのキーを受ける
    private func handleDecided(_ event: KeyEvent, context: InputContext) -> KeyResult {
        converter.setUrgent(true)
        defer { converter.setUrgent(false) }
        // 確定は，すぐ次のキーでだけ取り消せる
        undoingCommit = undoableCommit
        undoableCommit = nil
        undoingCompletion = completedPrediction
        completedPrediction = nil
        defer {
            undoingCommit = nil
            undoingCompletion = nil
        }
        // 打鍵が止まってから予測を出す設定では，キーを受けるたびに待ち直す
        predictionPauseElapsed = false
        if context.isSecure {
            // パスワード欄では何もせず，キーをそのままアプリに渡す(docs/dev/SECURITY-MODEL.md)
            return KeyResult(handled: false, actions: leaveForSecureField())
        }
        return inField(context) { handleInField(event, context: context) }
    }

    /// 秘密の欄でない入力欄のキー
    private func handleInField(_ event: KeyEvent, context: InputContext) -> KeyResult {
        if let palette {
            // パレットを開いているあいだのキーはパレットが受ける
            profile = context.profile
            var result = handlePalette(event, palette: palette, context: context)
            if context.profile == .terminal { terminal.didHandle(event, result: result) }
            result.actions = withReading { result.actions }
            return result
        }
        showsCorrectionNote = false
        profile = context.profile
        if latticeUntouched, case .lattice(let lattice) = phase { shownLattice = lattice }
        if !isComposing {
            settleLastPhrase(before: event, context: context)
            textBeforeCommit = context.precedingText ?? ""
        }
        latticeUntouched = false
        // 変換したあとに次のキーが来たら，あとから届く訂正では変換を直さない(選んだ候補などを変えない)
        lateCorrection = nil
        let hidesNote = showsTransientNote
        showsTransientNote = false
        settleDeferredLookups()
        let baseline = editBaseline(command: phase == .composing ? nil : lookUp(event, context: context))
        var result = route(event, context: context)
        if holdsOnlyClosers, !result.handled || mode != .japanese {
            // 閉じ括弧だけを置いたまま，キーをアプリに渡すか英数にする．閉じ括弧を確定してから渡す(入力先に置いたままにしない)
            result.actions = commitAll() + result.actions
        }
        trackConversionEdit(from: baseline)
        // 読みを変えたら，読みのまま見せるのをやめる(打ち足した読みはライブ変換で見せる)
        if heldReading != composition { heldReading = nil }
        // 予測で補った読みを変えたら，予測の語句で見せるのをやめる
        if acceptedPrediction?.composition != composition { acceptedPrediction = nil }
        typedBeforeEnglishWord = nil
        // 入力文字なしで出した案内(学習の取り消し)は，次のキーで消す
        if hidesNote { result.actions.insert(.hideCandidates, at: 0) }
        // 空白を足す所(spaced)を通らずに確定した文字も，次に確定する文字の前にあるものとして覚える
        let lastCommitted = result.actions.compactMap { if case .commit(let text) = $0 { text } else { nil } }.last
        if let lastCommitted, !textBeforeCommit.hasSuffix(lastCommitted) { didInsert(lastCommitted) }
        if let lastCommitted { lastCommittedLength = lastCommitted.count }
        // 確定したキーで次の入力が始まったら，消さずに打ち続けたとみる
        if lastCommitted != nil, isComposing { converter.settleLastPhrase(erased: false) }
        // 確定して次の入力を待つあいだに，次の入力で渡される見込みの左の文脈を AI モデルに読ませておく(最初の変換の待ちを減らす)
        if lastCommitted != nil, !isComposing, mode == .japanese { converter.warmUp(leftContext: textBeforeCommit) }
        // ターミナルの行には，どの経路で確定した文字もアプリに渡ったキーも，ここで 1 か所で数える
        if context.profile == .terminal { terminal.didHandle(event, result: result) }
        result.actions = withReading { result.actions }
        return result
    }

    /// 前に確定した語句を学ぶかを，次の入力の始まりで決める(組み立て中でないときに，キーを処理する前に呼ぶ)．
    /// 確定した直後の Backspace か，入力位置の前の文字列から確定した文字の終わりが消えていれば，打ち直すために消したとみて学ばない．
    /// 文字のキーでなければ，まだ決めない(矢印で戻ってから消すことがある)
    private func settleLastPhrase(before event: KeyEvent, context: InputContext) {
        let erasesNow = undoingCommit != nil && event.key == .backspace
        if erasesNow || lostEnding(of: textBeforeCommit, in: context.precedingText) {
            converter.settleLastPhrase(erased: true)
        } else if case .character = event.key {
            converter.settleLastPhrase(erased: false)
        }
    }

    /// 入力位置の前の文字列(current)が，前に見たとき(previous)から，最後に確定した文字の終わりだけを消したものか．
    /// すべて消えていれば，送信して欄が空になったのと見分けられないので false
    private func lostEnding(of previous: String, in current: String?) -> Bool {
        guard let current, !current.isEmpty, current != previous else { return false }
        // アプリから読む文字列には長さの上限があり，終わりを消すと，その分だけ前の文字が増える
        let isTruncated = previous.count >= DefaultSettings.maximumLeftContextLength
        for removed in stride(from: 1, through: min(lastCommittedLength, previous.count - 1), by: 1) {
            let rest = previous.dropLast(removed)
            if current == rest || (isTruncated && current.hasSuffix(rest)) { return true }
        }
        return false
    }

    /// パスワードなどの秘密の入力欄に移った．パレットと候補を閉じ，組み立て中の文字があれば，見えているとおりに入れて組み立てを終える．
    /// 組み立て中の文字は，前の入力欄で打ったものか，秘密の欄だと分かる前に打ったもの．どちらか分からないので，
    /// 学習・使い方の記録・直した変換の記録のどれにも残さず，確定の取り消しでも戻せないようにする．
    /// 何も出していなければ何もしない
    public func leaveForSecureField() -> [ClientAction] {
        withReading {
            undoableCommit = nil
            completedPrediction = nil
            lateCorrection = nil
            // 決まっていない打鍵は，秘密の欄に入れずに捨てる
            thumbShift = ThumbShiftJudge()
            chordJudge = ChordJudge()
            let closing = closePalette()
            guard isComposing else { return closing }
            let shown = displayedText
            // 入力方式の側で組み立てている英字は，学習を止めてから終える(学習は reset で元に戻る)．見えているのが読みのほうなら，
            // 打った順に英字から入れる．英字が見えているときは，見えている文字だけを入れる
            converter.suspendLearningUntilEnd()
            let typedLetters = composingStyles.flatMap { $0.commit() }
            let text = shown + pendingClosers
            let actions = (composition.isEmpty ? [] : typedLetters) + (text.isEmpty ? [] : [.commit(text)]) + reset()
            terminal.didLeave(committing: actions)
            return closing + actions
        }
    }

    /// 入力欄の操作を行う．打った内容を覚えてほしくない欄(InputContext.isPrivate)では，学習を止めてから行う(「学習を使わずに変換」と同じ)．
    /// 学習は入力を終えると元に戻るので，操作のたびに止め直す．何も組み立てていなければ，ほかの欄に持ち越さないよう，ここで元に戻す
    private func inField<Result>(_ context: InputContext, _ body: () -> Result) -> Result {
        terminal.enter(context.windowID)
        isPrivateField = context.isPrivate
        palette?.isPrivate = context.isPrivate
        guard context.isPrivate else { return body() }
        if !learningSuspended {
            converter.suspendLearningUntilEnd()
            learningSuspended = true
        }
        defer {
            palette?.isPrivate = true
            if !hasComposition, learningSuspended {
                converter.endComposition()
                learningSuspended = false
            }
        }
        return body()
    }

    /// キーを振り分ける．キー設定の表(R-17)を先に引き，表に無いキーはふつうの処理に回す
    private func route(_ event: KeyEvent, context: InputContext) -> KeyResult {
        if inlineEdit != nil, let result = handleInlineEdit(event, context: context) {
            return result
        }
        if holdsOnlyClosers, let result = handleLoneClosers(event, context: context) {
            return result
        }
        if readingCaret != nil, let result = handleReadingCaret(event, context: context) {
            return result
        }
        let command = lookUp(event, context: context)
        if let command, command.isTool {
            // 設定を開く・ライブ変換・手書き．入力メニューの操作を取り次がないアプリでも効くよう，キーで受ける
            return perform(command, event: event, context: context)
        }
        // キー設定の表に無いキーは，変換マクロのショートカット(R-22)として使う．表の行を先に使う
        if command == nil, let result = performMacroShortcut(event, context: context) { return result }
        if command == nil, event.modifiers.contains(.command) {
            // 表に無い ⌘ の組み合わせはアプリのショートカット．組み立て中の文字は先に確定する
            return KeyResult(handled: false, actions: commitAll())
        }
        if context.profile == .direct {
            // IME を使わないアプリ(除外設定)では，日本語のモードでも英数のまま入れる
            return KeyResult(handled: false, actions: commitAll())
        }
        if let command, command.changesMode {
            return perform(command, event: event, context: context)
        }
        if command == nil, event.modifiers.contains(.option), case .character = event.key {
            // Option との組み合わせで入る特殊な文字(å など)は，アプリの配列に任せる
            return KeyResult(handled: false, actions: commitAll())
        }
        // Ctrl を押したテンキーのキー(Ctrl+「+」の拡大など)は，ほかの Ctrl の組み合わせと同じに扱う
        let isPlainKeypad = event.isKeypad && !event.modifiers.contains(.control)
        if command == nil, mode == .japanese, isPlainKeypad, settings.current.keypadCalculation, phase == .composing || !hasComposition,
            case .character(let character) = event.key {
            // テンキーで式を打てるよう，数字と記号を半角のまま読みに入れる(テンキーの Enter で計算する設定)
            return insertKeypadCharacter(character, context: context)
        }
        if mode == .japanese, event.isKeypad, event.key == .enter, event.modifiers.isEmpty, settings.current.keypadCalculation,
            settings.current.calculation, phase == .composing, Calculator.evaluate(reading: composition.conversionReading + "=") != nil {
            // テンキーの Enter で式を計算する(設定)．「=」を足して変換し，計算の結果を第 1 候補にする．式でなければふつうの Enter
            corrector.commitAsTyped(into: &composition)
            readingCorrector.didInsertLiteral()
            composition.insertLiteral("=", rawKey: nil)
            return convert(withoutLearning: false, context: context)
        }
        if command == nil, mode == .japanese, isPlainKeypad, settings.current.keypadDirect, phase == .composing || !hasComposition,
            case .character(let character) = event.key {
            // テンキーの数字と記号は，組み立て中の文字を確定してから半角のまま確定する(設定)．
            // 変換中(候補・文節・連想を選んでいるとき)は，ほかの数字と同じく候補を選ぶのに使う
            return KeyResult(handled: true, actions: commitAll() + [.commit(String(character))])
        }
        switch mode {
        case .direct: return handleDirect(event, context: context)
        case .japanese: return handleJapanese(event, command: command, context: context)
        }
    }

    /// 読みが無く，置いてある閉じ括弧だけが残っているときのキー．確定のキーと → は閉じ括弧を確定し(入力位置が括弧の外に出る)，
    /// Backspace と取り消しのキーは閉じ括弧を消す．ほかのキーは nil で，ふつうの処理に回す(文字は括弧の中に続けて打てる)
    private func handleLoneClosers(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        guard mode == .japanese, context.profile != .direct else { return nil }
        if event.key == .right, event.modifiers.isEmpty { return KeyResult(handled: true, actions: commitAll()) }
        switch settings.current.keymap.command(for: event, in: .composing) {
        case .commit: return KeyResult(handled: true, actions: commitAll())
        case .deleteBackward, .cancel: return KeyResult(handled: true, actions: reset())
        default: return nil
        }
    }

    /// OS の入力メニューなどでモードが変わった
    public func setMode(_ newMode: InputMode) -> [ClientAction] {
        withReading {
            guard newMode != mode else { return [] }
            let actions = resolveThumbShift() + commitAll()
            undoableCommit = nil
            mode = newMode
            // 英数にしたあとは行の頭の判断と関係なくなるので行を終える(キーで英数にしたときは TerminalLine.didHandle が終える)
            if newMode == .direct { terminal.endLine() }
            return actions
        }
    }

    /// 入力欄からフォーカスが外れた．組み立て中の文字は確定する
    /// OS が commitComposition と deactivateServer の両方で呼ぶことがあるので，何度呼んでも同じ結果になるようにする
    public func deactivate() -> [ClientAction] {
        withReading {
            // 確定のキーを押していないので，選んでいた候補は，見ていただけかもしれない．選び直したものとして覚えない
            commitsByLeaving = true
            defer { commitsByLeaving = false }
            let actions = resolveThumbShift() + closePalette() + commitAll()
            // 押したままのキーを離したことは，もう届かない
            chordJudge = ChordJudge()
            // 入力欄を離れて確定したものは取り消さない(戻ったときに入力位置の前が同じとは限らない)
            undoableCommit = nil
            terminal.didLeave(committing: actions)
            return actions
        }
    }

    /// 入力欄の側(IBus・Fcitx 5・Windows のアプリ)が，組み立て中の文字を見えていたとおりにもう確定して，組み立てを終えた．返す確定は使われない．
    /// ここで確定する文字が，実際に入った文字(shown．nil なら最後に出した組み立て中の文字)と違えば，入っていない文字なので学習しない
    /// (ライブ変換の結果を出す前に，読みのまま確定されたときなど)
    public func abandon(shown: String?) -> [ClientAction] {
        if !composition.isEmpty, !commits(shown ?? displayedText) {
            converter.suspendLearningUntilEnd()
            learningSuspended = true
        }
        return deactivate()
    }

    /// キーの外で選んだ文字(手書きのウィンドウの候補)を入れる．組み立て中の文字があれば先に確定し，選んだ文字で置き換えない
    public func insert(_ text: String) -> [ClientAction] {
        withReading {
            let actions = commitAll()
            undoableCommit = nil
            return actions + [.commit(text)]
        }
    }

    /// 読みを組み立てていて，打鍵が止まるのを待っているか．待っていれば，止まったときに settle を呼ぶ．
    /// EN 入力の英字は変換して見せないので待たない
    public var awaitsSettle: Bool {
        // ライブ変換がオフでも，打鍵が止まったことは覚える．覚えないと打ち間違いの見直し(awaitsReview)が始まらず，
        // 直すことも「もしかして」と示すこともなくなる．ライブ変換がオフのときの表示は読みのまま変わらない
        (!composition.isEmpty && phase == .composing && !isSettled && readingCaret == nil) || settlingEnglishInput != nil
    }

    /// 英字入力(自動)で，打鍵が止まったら英語と日本語に分けた結果を見せ直す並びを組み立てている入力方式(EnglishInput.awaitsSettle)
    private var settlingEnglishInput: EnglishInput? {
        guard composition.isEmpty, let english = styleHandlers[settings.current.inputStyle] as? EnglishInput, english.awaitsSettle else { return nil }
        return english
    }

    private func switchToDirectPassingEscape(actions: [ClientAction]) -> KeyResult {
        mode = .direct
        return KeyResult(handled: false, actions: actions + [.selectMode(.direct)] + modeIndicator(.direct))
    }

    /// 日本語入力と英数入力を切り替える(表の 日本語入力・英数入力・切り替え のコマンド)
    private func switchMode(to target: InputMode) -> KeyResult {
        guard target != mode else {
            // すでにそのモードなら，モードを出すだけ
            return KeyResult(handled: true, actions: modeIndicator(target))
        }
        let actions = target == .direct ? commitAll() : []
        mode = target
        if target == .direct { terminal.endLine() }
        return KeyResult(handled: true, actions: actions + [.selectMode(target)] + modeIndicator(target))
    }

    /// 入力位置の近くにモードを出す操作．設定で切っていれば出さない
    private func modeIndicator(_ mode: InputMode) -> [ClientAction] {
        settings.current.showsModeIndicator ? [.showModeIndicator(mode)] : []
    }

    /// キーを処理して画面を出したあとに，1 つずつ求めて足すもの．分岐図の文節の候補(選んでいない文節)，文節の長さの先読み，
    /// 入力中の候補のウィンドウの予測．入力メソッドは次のキーに譲りながら 1 つずつ動かし，返した表示を出す．次のキーが来たら残りはやめる．
    /// 求めるあいだに状態が変わっていたら(次のキーで変換を変えたなど)何もせず空を返す
    public func followUps(context: InputContext) -> [@MainActor () -> [ClientAction]] {
        followUpSteps(context: context).map { step in
            { [self] in
                // 候補を出したあとの続きは，候補を見ている利用者の次のキーを待たせないよう，キーの処理と同じに扱う
                let isUrgent = phase != .composing
                if isUrgent { converter.setUrgent(true) }
                defer { if isUrgent { converter.setUrgent(false) } }
                return withReading { step() }
            }
        }
    }

    private func followUpSteps(context: InputContext) -> [@MainActor () -> [ClientAction]] {
        guard readingCaret == nil else { return [] }
        if phase == .composing, defersLiveConversion, !isSettled, predictionsShown {
            // 予測する読み(最後の文節)は変換から決める．変換がまだ届いていなければ待たず，届いたあとに呼び直してもらう
            converter.setDeferring(true)
            _ = converter.consumeDeferredMiss()
            _ = predictionTarget()
            let awaiting = converter.consumeDeferredMiss()
            converter.setDeferring(false)
            if awaiting { return [] }
        }
        switch phase {
        case .lattice(let lattice) where inlineEdit == nil && !splitMode:
            let reading = composition.conversionReading
            // 注目している文節に近いものから求める(見ているあたりから揃う)
            let pending = lattice.segments.indices.filter { lattice.segments[$0].isPending }
                .sorted { abs($0 - lattice.focusedIndex) < abs($1 - lattice.focusedIndex) }
                .map { (start: lattice.segments[$0].readingStart, length: lattice.segments[$0].readingLength) }
            let fills: [@MainActor () -> [ClientAction]] = pending.map { target in
                { [self] in
                    guard case .lattice(var current) = phase, composition.conversionReading == reading,
                          let index = current.segments.firstIndex(where: {
                              $0.isPending && $0.readingStart == target.start && $0.readingLength == target.length
                          }) else { return [] }
                    current.segments[index] = latticeBuilder.filled(current.segments[index], reading: reading)
                    // 自動で選ぶ文節は，候補が揃ったときに選び直す(利用者が動かす前だけ)
                    if latticeUntouched, settings.current.initialFocus == .automatic, !current.segments.contains(where: \.isPending) {
                        current.focusedIndex = current.initialFocus(.automatic)
                    }
                    phase = .lattice(current)
                    return rerender(context: context)
                }
            }
            // 文節の長さを変えたときは，残りの文節を読み全体で分け直す(すぐには後ろの文節だけを分け直して出している)．
            // 長さを変えた文節から利用者が動いていたら分け直さない(選んでいる文節の外が急に変わらないように)
            let rest: [@MainActor () -> [ClientAction]] = pendingRestResegmentation.map { pending in
                [{ [self] in
                    defer { if pendingRestResegmentation == pending { pendingRestResegmentation = nil } }
                    guard case .lattice(let current) = phase, composition.conversionReading == reading, pending.matches(current, reading: reading)
                    else { return [] }
                    phase = .lattice(latticeBuilder.resegmentingRest(current, after: pending.index, reading: reading))
                    return rerender(context: context)
                }]
            } ?? []
            // 注目している文節を前後の文脈で並べ替え，点数(検証木)で並べ替える．キー(Space・→)では待たずに出し，ここで求めて出し直す
            // (見ている候補なので先に)．1 歩を短くするため，前後の文脈での並べ替え(前後の語を含めた変換)と採点を分け，両方を終えてから出し直す
            let focusedIndex = lattice.focusedIndex
            var ranked: SegmentLattice.Segment?
            let sameFocus = { [self] (current: SegmentLattice) in
                composition.conversionReading == reading && current.focusedIndex == focusedIndex
                    && current.focused.readingStart == lattice.focused.readingStart && current.focused.readingLength == lattice.focused.readingLength
            }
            let ranking: [@MainActor () -> [ClientAction]] = !lattice.focused.isContextRanked || lattice.focused.awaitsScoring ? [
                { [self] in
                    guard case .lattice(let current) = phase, sameFocus(current) else { return [] }
                    ranked = latticeBuilder.rankedByContext(current.focused, reading: reading, context: LatticeBuilder.context(in: current, at: focusedIndex),
                                                            scoring: .later)
                    return []
                },
                { [self] in
                    guard case .lattice(var current) = phase, sameFocus(current), let segment = ranked else { return [] }
                    let place = LatticeBuilder.context(in: current, at: focusedIndex)
                    if segment.awaitsScoring, rerankingScorer?.prefersPrecomputedScores == true {
                        // 点数を前もって求めていなかった．待たずに裏で求め，すぐに求まったときだけ並べ替える(continueFusion)
                        shownScoring = (segment, place, reading, focusedIndex, now())
                    }
                    return replaceFocused(in: &current, with: latticeBuilder.scored(segment, reading: reading, context: place), context: context)
                },
            ] : []
            let preview: @MainActor () -> [ClientAction] = { [self] in
                guard case .lattice(let current) = phase, composition.conversionReading == reading, inlineEdit == nil else { return [] }
                let key = resizePreviewKey(current)
                guard resizePreviews[key] == nil else { return [] }
                resizePreviews[key] = latticeBuilder.resizePreview(current, reading: reading)
                return rerender(context: context)
            }
            return ranking + rest + fills + [preview]
        case .selecting where listSubstitutionPending == composition.conversionReading:
            // 一覧を出したときにまだ求めていなかった文節の候補を 1 文節ずつ求め，迷う文節から順に前後の語を含めた変換を 1 文節ずつ求める．
            // 最後に，文節を入れ替えた文を足して出し直す．見せた候補の番号は変えない(extending)
            let reading = composition.conversionReading
            let unchanged = { [self] in listSubstitutionPending == reading && composition.conversionReading == reading }
            let fills: [@MainActor () -> [ClientAction]] = listLatticeBuilder.segmentWarmingSteps(reading: reading)
                .filter { !listWarmedSegments.contains($0.slice) }
                .map { item in
                    { [self] in
                        guard unchanged() else { return [] }
                        item.make()
                        listWarmedSegments.insert(item.slice)
                        return []
                    }
                }
            // 迷う文節の順は，文節の候補を求め終えてから決まるので，求める 1 歩の中で決める(makeSelection と同じ順)
            let contexts: [@MainActor () -> [ClientAction]] = (0..<DefaultSettings.listContextRankedSegments).map { rank in
                { [self] in
                    guard unchanged() else { return [] }
                    var builder = listLatticeBuilder
                    guard builder.contextRanker != nil else { return [] }
                    builder.contextRanker?.usesNeighborConversion = true
                    let lattice = builder.filled(builder.quickBuild(reading: reading), reading: reading) { listWarmedSegments.contains($0) }
                    let order = lattice.segments.indices.filter { !lattice.segments[$0].isPending }
                        .sorted { (lattice.segments[$0].confidenceGap, $0) < (lattice.segments[$1].confidenceGap, $1) }
                    guard order.indices.contains(rank) else { return [] }
                    let segment = lattice.segments[order[rank]]
                    _ = builder.contextRanker?.contextualTexts(start: segment.readingStart, length: segment.readingLength, reading: reading)
                    return []
                }
            }
            let refresh: @MainActor () -> [ClientAction] = { [self] in
                guard unchanged(), case .selecting(let current) = phase else { return [] }
                // 字種を選んでいるときは一覧の並びを出していないので，足さずに終える
                guard case .candidate = current.focus else {
                    listSubstitutionPending = nil
                    return []
                }
                listContextReading = reading
                let next = extending(current, with: makeSelection(focus: .candidate(0)))
                listSubstitutionPending = nil
                phase = .selecting(next)
                return rerender(context: context)
            }
            return fills + contexts + [refresh]
        case .composing where predictionsShown && suggestionPredictions?.reading != predictionTarget().reading:
            let reading = composition.conversionReading
            let target = predictionTarget().reading
            return [{ [self] in
                guard phase == .composing, composition.conversionReading == reading else { return [] }
                suggestionPredictions = (target, converter.predictions(for: target))
                return rerender(context: context)
            }]
        default:
            return []
        }
    }

    /// あとから求めた候補を足して出し直す．前に出した案内はそのまま出す．
    /// 組み立て中の文字が前に出したものと同じなら送り直さない(アプリによっては送るたびに文字がちらつく)
    private func rerender(context: InputContext) -> [ClientAction] {
        pendingNote = renderedNote
        let previous = renderedMarkedText
        return render(context: context).filter { action in
            if case .setMarkedText(let marked) = action { return marked != previous }
            return true
        }
    }

    /// 長さを変えた文節(位置と読みの範囲)．打鍵の合間に残りを分け直すとき，利用者がまだその文節にいるかを確かめるのに使う
    private struct RestResegmentation: Equatable {
        var index: Int
        var start: Int
        var length: Int
        var reading: String

        init(lattice: SegmentLattice, reading: String) {
            index = lattice.focusedIndex
            start = lattice.focused.readingStart
            length = lattice.focused.readingLength
            self.reading = reading
        }

        func matches(_ lattice: SegmentLattice, reading: String) -> Bool {
            reading == self.reading && lattice.focusedIndex == index && lattice.segments.indices.contains(index)
                && lattice.focused.readingStart == start && lattice.focused.readingLength == length
        }
    }

    private func resizePreviewKey(_ lattice: SegmentLattice) -> ResizePreviewKey {
        ResizePreviewKey(reading: composition.conversionReading, start: lattice.focused.readingStart, length: lattice.focused.readingLength)
    }

    /// 候補をまだ求めていない文節の候補を，今すぐ求める(only が無ければすべて)
    private func fillPendingSegments(only index: Int? = nil) {
        guard case .lattice(var lattice) = phase else { return }
        let reading = composition.conversionReading
        for i in lattice.segments.indices where lattice.segments[i].isPending && (index == nil || index == i) {
            lattice.segments[i] = latticeBuilder.filled(lattice.segments[i], reading: reading)
        }
        phase = .lattice(lattice)
    }

    /// 打鍵の合間に追いかけて求める変換があるか(Zenzai が遅い環境で，入力中の表示を Zenzai なしで求めたとき)
    /// 英字入力(自動)で，空白を挟まずに打った英語と日本語を分け終えていないときも，打鍵の合間に 1 歩ずつ分ける(EnglishInput)
    public var awaitsDeferredConversion: Bool {
        (phase == .composing && !composition.isEmpty && converter.hasDeferredConversion) || splittingEnglishInput != nil
    }

    /// 打鍵の合間に，入力中の表示で済ませなかった Zenzai の変換を求めておく．表示は変えない(止まったときに出す)
    public func performDeferredConversion() {
        if let english = splittingEnglishInput {
            english.performDeferredSplit()
            return
        }
        converter.performDeferredConversion()
    }

    /// 英字入力(自動)で，英語と日本語を分け終えていない並びを組み立てている入力方式
    private var splittingEnglishInput: EnglishInput? {
        guard composition.isEmpty, let english = styleHandlers[settings.current.inputStyle] as? EnglishInput, english.awaitsMixedSplit else { return nil }
        return english
    }

    /// 打鍵が止まったときの表示(settle)に使う変換を，待たずに裏で求めておく．求め終えていれば(求めるものが無いときも) true．
    /// false のあいだは裏で求めているので，少し待って呼び直し，true になってから settle を呼ぶ(メインスレッドを変換で塞がない．
    /// 待つあいだに次のキーが来たら，settle は呼ばない)．true になる前に settle を呼んでも結果は同じで，その中で待つ
    public func prepareSettle() -> Bool {
        // 前のキーで裏へ回した調べものがまだ届いていないときは，settle がそれを待って済ませてから進める(settleDeferredLookups)．
        // その結果で読みが変わるので，ここでは先を求めない
        guard defersLiveConversion, awaitsSettle, settlingEnglishInput == nil, !correctionPending else { return true }
        converter.setDeferring(true)
        _ = converter.consumeDeferredMiss()
        defer {
            converter.setDeferring(false)
            _ = converter.consumeDeferredMiss()
        }
        let settled = composition
        if !readingCorrector.isApplied {
            // 読み全体が英語にも日本語にも読める語かを見分ける(freezeEnglishWord)ための，読みのもっともらしさと変換．
            // 見分ける読みは変換する読み(末尾の「n」を「ん」にしたもの)なので，表示の読みと違うときはこちらだけを求める
            // (2 つの読みを交互に求めると，取り込んだ辞書の語が読みごとに入れ替わり，求めた変換を捨て合うことがある)
            if let reading = corrector.readingToClassify(in: settled) {
                _ = converter.plausibility(of: reading)
                let awaitsPlausibility = converter.consumeDeferredMiss()
                let converted = OffensiveWords.isOffensive(reading: reading) || converter.prefetchCandidates(for: reading)
                return converted && !awaitsPlausibility
            }
        }
        // 読みや選んだ語句のまま見せるとき(composingMarkedText)は，変換を使わない
        guard heldReading != composition, declinedReading != composition, acceptedPrediction?.composition != composition, corrector.active == nil,
              settings.current.liveConverts(readingLength: Self.liveReading(of: settled).count), !(codeRestraintApplies && readingEndsWithAlphanumeric),
              forcedBoundaries.isEmpty || readingCorrector.isApplied else { return true }
        return converter.prefetchCandidates(for: Self.liveReading(of: settled))
    }

    /// 先読み(latticeWarmingSteps)に使う読み全体の変換を，待たずに裏で求めておく．求め終えていれば(先読みするものが無いときも) true．
    /// 使い方は prepareSettle と同じ．true になってから latticeWarmingSteps を取り出す
    public func prepareWarming() -> Bool {
        guard defersLiveConversion, phase == .composing, !composition.isEmpty else { return true }
        return converter.prefetchCandidates(for: composition.conversionReading)
    }

    /// 打鍵が止まった(DefaultSettings.liveConversionSettleDelay)．かなのまま見せていた語も変換して見せる
    public func settle(context: InputContext) -> [ClientAction] {
        withReading {
            if let english = settlingEnglishInput { return english.settle() }
            guard awaitsSettle else { return [] }
            settleDeferredLookups()
            adoptSingleNasalReading()
            isSettled = true
            freezeFinishedRegions()
            let typed = composition
            if freezeWordsReadAsRomaji(tentatively: true) == .wholeReading { typedBeforeEnglishWord = typed }
            refreshRevealedPredictions()
            return render(context: context)
        }
    }

    // MARK: - 読み直し

    /// 読み直しの 1 歩の結果(advanceRereading)
    public enum RereadingProgress {
        /// 裏で求めている変換を待っている．少し待って呼び直す
        case waiting
        /// 終えた．示すものがあれば，出し直す操作が入る
        case finished([ClientAction])
    }

    /// 打鍵が止まり，打ち間違いの見直しも済んで，読み直しを待っているか．待っていれば，最後のキーから設定の時間(rereadingDelay)たったときに
    /// advanceRereading を呼ぶ
    public var awaitsRereading: Bool {
        isSettled && canReread && !rereading.isFinished(composition.conversionReading) && !awaitsReview
    }

    /// 見えている文が，読み全体を変換した文そのものか(読みのまま見せている・予測や英単語の補正を見せている・打ち間違いを直したときは比べない)
    private var canReread: Bool {
        let current = settings.current
        return current.rereading && phase == .composing && palette == nil && !composition.isEmpty && composition.isSettled
            && composition.conversionReading.count <= DefaultSettings.rereadingMaximumReadingLength
            && current.liveConverts(readingLength: liveReadingLength) && !holdsLiveConversionForCode
            && heldReading != composition && declinedReading != composition && acceptedPrediction?.composition != composition && reconverting == nil
            && corrector.active == nil && !correctionPending && forcedBoundaries.isEmpty
            && !readingCorrector.isApplied && readingCorrector.suggestion == nil
            && !(profile == .terminal && terminal.state.region == .lineStart)
    }

    /// 読み直しを 1 歩進める: ほかの変換器の結果を裏で求める → 文節ごとに比べて示す．AI モデルの推論は増やさない(合議の結果を使い回す)．
    /// 次のキーが来たら呼ばない(途中の結果は捨てる)
    public func advanceRereading(context: InputContext) -> RereadingProgress {
        guard awaitsRereading else { return .finished([]) }
        let reading = composition.conversionReading
        guard converter.prepareSegmentationWords(for: reading) else { return .waiting }
        let judge = RereadingJudge(converter: converter, scorer: nil, fuser: activeFusing)
        let votes = [judge.fusionVote(for: reading), judge.classicVote(for: reading)].compactMap { $0 }
        guard let clauses = judge.clauses(of: reading) else {
            rereading.finishWithoutTags(reading)
            return .finished([])
        }
        let marks = judge.withSentenceGaps(ClauseDisagreement.marks(clauses: clauses, votes: votes, reading: reading).marks, clauses: clauses)
        // 利用者が前に選んだ表記(文脈学習)には，別の候補を示さない
        let pieces = clauses.map { AlignedConversion.Piece(text: $0.text, readingCount: $0.count) }
        let shown = ClauseDisagreement.gated(marks, clauseCount: clauses.count, thresholds: .standard)
            .filter { !isRecalled($0.clause.start..<($0.clause.start + $0.clause.count), in: pieces) }
        rereading.finish(reading, clauses: clauses, marks: shown)
        guard !rereading.tags.isEmpty else { return .finished([]) }
        return .finished(withReading { rerender(context: context) })
    }

    /// 読み直しが時間内に終わらなかった．今の読みでは示さない
    public func skipRereading() {
        rereading.finishWithoutTags(composition.conversionReading)
    }

    /// 読み直しのチップを閉じる(出してから rereadingChipLifetime たったとき)．割れの下線は残す
    public func closeRereadingChip(context: InputContext) -> [ClientAction] {
        guard showsRereadingChip, phase == .composing else { return [] }
        return withReading {
            rereading.hideChip()
            return rerender(context: context)
        }
    }

    /// 割れの表記を替えたか片付けたあとの表示．文はすべて変換して見せている形のままにする
    private func renderRereading(context: InputContext) -> [ClientAction] {
        isSettled = true
        return render(context: context)
    }

    private func applyingReplacements(to candidate: Candidate, reading: String) -> Candidate {
        guard !rereading.replacements.isEmpty, !readingCorrector.isApplied else { return candidate }
        let applied = rereading.applied(to: candidate, reading: reading)
        guard applied.text != candidate.text else { return candidate }
        // 字を替えた文は，エンジンが出した候補ではない(そのまま学習に渡すと，見えている文と違う語を学ぶ)
        var result = applied
        result.origin = .combined
        result.learnedParts = []
        return result
    }

    /// 割れのチップの中身と，注目している割れを強調した組み立て中の文字．出すものが無ければ nil
    private func rereadingChip() -> (marked: MarkedText, panel: CandidatePanel)? {
        guard isSettled, !rereading.hidesChip, let tag = rereading.focused, let live = liveCandidate(),
              let parts = rereading.segments(reading: composition.conversionReading,
                                             shown: applyingReplacements(to: live, reading: composition.conversionReading).text, focuses: true,
                                             dimsAgreed: settings.current.dimsAgreedText) else { return nil }
        let panel = PanelBuilder.rereadingPanel(tag, anchor: parts.anchor, index: rereading.focus, total: rereading.tags.count,
                                                acceptKey: settings.current.showsKeyHints ? keyLabel(.acceptSuggestion, in: .composing) : nil,
                                                nextKey: settings.current.showsKeyHints ? keyLabel(.nextUncertainSegment, in: .composing) : nil)
        return (MarkedText(parts.segments), panel)
    }

    /// Space で出す分岐図に，読み直しの結果を入れる．割れた文節の 2 番目に別の表記を入れて迷う文節にし，入れ替えた表記は選んだ形にする
    private func addingRereading(to lattice: SegmentLattice, builder: LatticeBuilder, focus: InitialFocus) -> SegmentLattice {
        let reading = composition.conversionReading
        guard !readingCorrector.isApplied, !rereading.tags.isEmpty || !rereading.replacements.isEmpty else { return lattice }
        var result = lattice
        if rereading.finishedReading == reading {
            for tag in rereading.tags {
                result = builder.addingAlternatives(result, start: tag.clause.start, length: tag.clause.count, texts: Array(tag.texts.dropFirst()),
                                                    chosen: tag.choice == 0 ? nil : tag.text, reading: reading)
            }
        }
        for replacement in rereading.replacements where reading.dropFirst(replacement.start).prefix(replacement.reading.count) == replacement.reading {
            // 打ち足して文節の切り方が変わっていれば，入れ替えた所を含む文節の，その所だけを替えた表記を選ぶ
            guard let segment = result.segments.first(where: {
                $0.readingStart <= replacement.start && replacement.range.upperBound <= $0.readingStart + $0.readingLength
            }) else { continue }
            let isWhole = segment.readingStart == replacement.start && segment.readingLength == replacement.reading.count
            let trunk = segment.candidates.first?.text ?? ""
            let text = isWhole ? replacement.text : trunk.replacingOccurrences(of: replacement.original, with: replacement.text)
            guard text != trunk else { continue }
            result = builder.addingAlternatives(result, start: segment.readingStart, length: segment.readingLength, texts: [text], chosen: text, reading: reading)
        }
        let focused = showsRereadingChip ? rereading.focused.flatMap { tag in result.segments.firstIndex { $0.readingStart == tag.clause.start } } : nil
        result.focusedIndex = focused ?? result.initialFocus(focus)
        return result
    }

    /// 入れ替えた表記を選んだ形の分岐図(確定のとき)．入れ替えが無いか，見えている文と同じにならなければ nil
    private func replacedLattice() -> SegmentLattice? {
        guard phase == .composing, !rereading.replacements.isEmpty, let live = liveCandidate() else { return nil }
        let shown = currentCandidate()
        guard shown.origin == .combined, shown.text != live.text else { return nil }
        let builder = latticeBuilder
        let lattice = addingRereading(to: builder.quickBuild(reading: composition.conversionReading), builder: builder, focus: .automatic)
        return lattice.text == shown.text ? lattice : nil
    }

    /// 打鍵が止まってから予測を出す設定(predictionDisplay が afterPause)で，読みを打っていて，予測をまだ出していないか．
    /// 待っていれば，最後のキーから設定の時間(predictionDelay)たったときに revealPrediction を呼ぶ．
    /// 待つのは入力メソッドのタイマーで，キーの処理(handle)の中では待たない
    public var awaitsPrediction: Bool {
        settings.current.predictionDisplay == .afterPause && !predictionPauseElapsed && palette == nil
            && phase == .composing && !composition.isEmpty && readingIsLongEnough
    }

    /// 打鍵が設定の時間(predictionDelay)止まった．続く語句の予測を求めて予測のウィンドウに出す．
    /// 待っていなければ(次のキーが来た・確定した・変換を始めた)何もしない
    public func revealPrediction(context: InputContext) -> [ClientAction] {
        withReading {
            guard awaitsPrediction else { return [] }
            predictionPauseElapsed = true
            refreshRevealedPredictions()
            return rerender(context: context)
        }
    }

    /// 打鍵が止まってから予測を出す設定で，もう出しているときに，今の読みの予測を求めておく(打鍵が止まって表示が変わると，予測する読みも変わることがある)．
    /// ほかの設定では，キーのあとの処理(followUps)が求める
    private func refreshRevealedPredictions() {
        guard settings.current.predictionDisplay == .afterPause, predictionPauseElapsed, phase == .composing, predictionsShown else { return }
        let target = predictionTarget().reading
        if suggestionPredictions?.reading != target { suggestionPredictions = (target, converter.predictions(for: target)) }
    }

    /// 変換中の文節ごとの読みの長さ．文節の区切りを読みの位置で比べる評価に使う(hajime-playground --evaluate-segments)．
    /// 文節に分けて変換していなければ空
    public var segmentReadingLengths: [Int] {
        guard case .lattice(let lattice) = phase else { return [] }
        return lattice.segments.map(\.readingLength)
    }

    /// 打鍵が止まったあいだに，Space で分岐図を出すときに求める候補を前もって求める手順(LatticeBuilder.warmingSteps)．
    /// 一覧では，文節を入れ替えた文に使う文節の候補を求める手順．入力中でなければ空
    public var latticeWarmingSteps: [@MainActor () -> Void] {
        guard phase == .composing, !composition.isEmpty else { return [] }
        return fusionWarmingSteps + latticePreviewSteps
    }

    /// latticeWarmingSteps を取り出すのに要る変換が，すべて手元にあるか．無ければ裏で求め始めて false を返すので，少し待って呼び直す．
    /// 取り出すのも，1 歩ずつ行うのも，要る変換がそろってからにする(メインスレッドを変換で塞ぐと，そのあいだに来たキーを待たせる)
    public func preparesWarmingSteps() -> Bool {
        guard phase == .composing, !composition.isEmpty else { return true }
        return prepares { _ = latticePreviewSteps }
    }

    /// latticeWarmingSteps の 1 歩に要る変換が，すべて手元にあるか．無ければ裏で求め始めて false を返す
    public func preparesWarming(_ step: @MainActor () -> Void) -> Bool { prepares(step) }

    /// 手順を下調べとして行い，要る変換が手元にそろっているかを返す(KanaKanjiConverting.prepares)．
    /// 状態を変える手順は，isPreparing のあいだは何もしない
    private func prepares(_ body: () -> Void) -> Bool {
        isPreparing = true
        defer { isPreparing = false }
        return converter.prepares(body)
    }

    /// 下調べの中か
    private var isPreparing = false

    /// 候補を出したあとで続けて求めるものがあるか(一覧の合議の候補か，分岐図の注目している文節の点数)．
    /// あれば，followUps のあとで continueFusion を finished になるまで呼ぶ
    public var awaitsWorkAfterShowing: Bool { awaitsFusionForList || shownScoring != nil }

    /// 出した分岐図の，注目している文節の点数を待っているか．待つ時間は限られる(DefaultSettings.shownReorderWindow)ので，
    /// あれば followUps の残りより先に，continueFusion を finished になるまで呼ぶ．残りを先にすると，その分だけ並べ替えが間に合わなくなる
    public var awaitsShownScoring: Bool { shownScoring != nil }

    /// 合議を求め終える前に出した一覧を，まだ動かしていないか(求め終えたら合議の候補を足す)
    private var awaitsFusionForList: Bool {
        guard case .selecting = phase else { return false }
        return listUntouched && listAwaitsFusion
    }

    /// 別のモデルとの合議を待っているか．打ち間違いの訂正を前もって求めるのは，合議を終えてから始める
    /// (コアの少ない PC で推論どうしが取り合い，見えている文が決まるのが遅れるため)
    public var awaitsFusion: Bool {
        if shownScoring != nil { return true }
        guard let fusing = activeFusing, fusing.canFuse, phase == .composing || awaitsFusionForList, !composition.isEmpty else { return false }
        return !fusing.hasFusion(for: composition.conversionReading)
    }

    /// 別のモデルとの合議を，推論を待たずに 1 歩進める．打鍵が止まったあいだに，finished になるまで呼ぶ
    /// (先に prepareWarming で読み全体の変換を求めておく)．求め終えたあとに latticeWarmingSteps を取り出す．
    /// 次のキーが来たら呼ばない
    public func continueFusion() -> FusionProgress {
        if let shown = shownScoring { return continueShownScoring(shown) }
        guard awaitsFusion, let fusing = activeFusing else { return .finished }
        let reading = composition.conversionReading
        let wasDecided = fusing.hasDecidedFirst(for: reading)
        let progress = fusing.continueFusion(for: reading)
        if progress == .finished {
            fusionDidFinish(fusing)
        } else if !wasDecided, fusing.hasDecidedFirst(for: reading), isSettled {
            // 並びを求め終える前でも，第 1 候補が決まったらすぐに見せる
            conversionArrivalHandler?()
        }
        return progress
    }

    /// 出した分岐図の，注目している文節の点数を裏で求める．時間のうちに求め終えたら，並べ替えて出し直してもらう
    private func continueShownScoring(_ shown: ShownScoring) -> FusionProgress {
        let segment = shown.segment
        guard case .lattice(let lattice) = phase, composition.conversionReading == shown.reading, lattice.focusedIndex == shown.index,
              lattice.focused.readingStart == segment.readingStart, lattice.focused.readingLength == segment.readingLength,
              now() - shown.since < .seconds(DefaultSettings.shownReorderWindow) else {
            shownScoring = nil
            return .finished
        }
        guard latticeBuilder.prepareScoring(segment, reading: shown.reading, context: shown.context) else { return .waiting }
        // 並べ替えは conversionDidArrive が行い，shownScoring もそこで外す．エンジンのプロセス(Windows・Linux)は，届いたことを覚えるだけで
        // あとから conversionDidArrive を呼ぶので，ここで外すと並べ替えられない
        guard let conversionArrivalHandler else {
            shownScoring = nil
            return .finished
        }
        conversionArrivalHandler()
        return .finished
    }

    /// 前もって採点している分岐図(continueScoring)．next 番目の文節から先をまだ採点していない
    private var scoringLattice: (lattice: SegmentLattice, reading: String, ranked: SegmentLattice.Segment?, order: [Int], next: Int)?

    /// Space で出す候補(分岐図の文節ごとの候補か，文全体の一覧)の並べ替えに使う点数を，推論を待たずに 1 歩ずつ求めておく．
    /// 採点が遅い環境では，候補を出したあとは並べ替えない(LatticeBuilder.scored)ので，ここで求めておかないと並べ替えた順にならない．
    /// 合議のあとに focusedOnly で呼んで，Space で初めに注目する文節だけを先に求め，先読み(latticeWarmingSteps)のあとに残りを求める．
    /// どちらも finished になるまで呼ぶ．次のキーが来たら呼ばない
    public func continueScoring(focusedOnly: Bool = false) -> FusionProgress {
        guard phase == .composing, !composition.isEmpty, let scorer = rerankingScorer else { return .finished }
        let reading = composition.conversionReading
        guard settings.current.candidatePresentation.segmentsReading else {
            let texts = listScoring(for: reading).texts
            return texts.isEmpty || scorer.prepareScores(of: texts, reading: reading, before: "", after: "") ? .finished : .waiting
        }
        let builder = latticeBuilder
        guard var work = scoringLattice, work.reading == reading else {
            // Space で初めに注目する文節から採点する．Space と同じく，文節の候補はまだ求めず，1 文節ずつ求める
            // (一度に求めると，メインスレッドを塞いで次のキーや Space を待たせる)
            guard prepares({ _ = builder.quickBuild(reading: reading, focus: settings.current.initialFocus) }) else { return .waiting }
            let lattice = initialLattice(builder, quick: true)
            let order = lattice.segments.indices.sorted { abs($0 - lattice.focusedIndex) < abs($1 - lattice.focusedIndex) }
            scoringLattice = (lattice, reading, nil, order, 0)
            return .advanced
        }
        guard work.order.indices.contains(work.next), !focusedOnly || work.next == 0 else { return .finished }
        let index = work.order[work.next]
        let context = LatticeBuilder.context(in: work.lattice, at: index)
        if work.ranked == nil {
            let segment = work.lattice.segments[index]
            guard prepares({ _ = builder.rankedByContext(builder.filled(segment, reading: reading), reading: reading, context: context, scoring: .later) })
            else { return .waiting }
        }
        let ranked = work.ranked ?? builder.rankedByContext(builder.filled(work.lattice.segments[index], reading: reading), reading: reading,
                                                            context: context, scoring: .later)
        let isPrepared = builder.prepareScoring(ranked, reading: reading, context: context)
        work.ranked = isPrepared ? nil : ranked
        if isPrepared { work.next += 1 }
        scoringLattice = work
        return isPrepared ? .advanced : .waiting
    }

    /// 求め終えると第 1 候補が替わることがある．打鍵が止まったときの表示を出しているなら，替わった文で出し直してもらう
    /// (見えている文と，Space の第 1 候補・Enter で確定する文を同じにする)
    private func fusionDidFinish(_ fusing: any CandidateFusing) {
        scoringLattice = nil
        if fusing.hasFusion(for: composition.conversionReading), isSettled || awaitsFusionForList { conversionArrivalHandler?() }
    }

    /// 別のモデルとの合議を，打鍵の合間に 1 歩(推論 1 回など)ずつ進める手順．Space で第 1 候補を決めるのに使うので，分岐図の先読みより先に行う
    private var fusionWarmingSteps: [@MainActor () -> Void] {
        guard let fusing = activeFusing else { return [] }
        let reading = composition.conversionReading
        let unchanged = { [self] in phase == .composing && composition.conversionReading == reading }
        let count = reading.count * 2 + DefaultSettings.fusionExtraSteps
        return Array(repeating: { [self] in
            guard !isPreparing, unchanged(), !fusing.hasFusion(for: reading) else { return }
            if fusing.advanceFusion(for: reading) { fusionDidFinish(fusing) }
        }, count: count)
    }

    private var latticePreviewSteps: [@MainActor () -> Void] {
        guard settings.current.candidatePresentation.segmentsReading else {
            // 一覧では，文節を入れ替えた文(makeSelection)を作るのに使う文節の候補を，1 文節ずつ前もって求める
            let reading = composition.conversionReading
            guard settings.current.listSegmentAlternatives else { return [] }
            return listLatticeBuilder.segmentWarmingSteps(reading: reading).map { item in
                { [self] in
                    item.make()
                    if !isPreparing { listWarmedSegments.insert(item.slice) }
                }
            }
        }
        let builder = latticeBuilder
        let reading = composition.conversionReading
        // 最後に，Space と同じ分岐図(文節が 1 つの文の分け方や訂正を含む)と，足元に出す文節の長さの先読み(短く・長く)も，
        // 1 つずつ求める(1 歩を短くし，そのあいだに来たキーを待たせない)
        var lattice: SegmentLattice?
        let unchanged = { [self] in phase == .composing && composition.conversionReading == reading }
        return builder.warmingSteps(reading: reading) + [
            { [self] in
                guard unchanged() else { return }
                // 下調べでは，変換を使う組み立てだけを行う(打ち間違いや英単語の見分けは状態を持つので，本番でだけ行う)
                if isPreparing { _ = builder.build(reading: reading, focus: settings.current.initialFocus) } else { lattice = initialLattice(builder) }
            },
            { if unchanged(), let lattice { _ = builder.resizedText(lattice, reading: reading, longer: false) } },
            { if unchanged(), let lattice { _ = builder.resizedText(lattice, reading: reading, longer: true) } },
        ]
    }

    /// 打鍵がさらに止まるのを待って，打ち間違いを見直すか．待っていれば，止まったときに review を呼ぶ
    public var awaitsReview: Bool {
        isSettled && isReviewable
    }

    /// 打鍵が止まれば見直す読みか(止まったかは見ない)
    private var isReviewable: Bool {
        phase == .composing && readingCaret == nil && (corrector.active == nil || corrector.yieldsToJapanese(in: composition))
            && !readingCorrector.isReviewed(composition)
            // 記号を含む読みは見直さない(ReadingCorrector.reviewableRegion)
            && !composition.containsSymbols
            && (settings.current.typoCorrection == .standard || settings.current.misreadings)
            && (composition.rawKeys?.count ?? 0) >= minimumKeysForReview
    }

    /// 打鍵が止まったときに見直す最短のキーの数．「nn」のあとに母音が続く読み(minna)は，な行への読み替えを示すので短くても見直す
    private var minimumKeysForReview: Int {
        composition.rawKeys.map(NasalRereading.isPossible(in:)) == true
            ? DefaultSettings.minimumKeysForNasalRereading : DefaultSettings.minimumKeysForLiveCorrection
    }

    /// 見直すために，別のところで求める訂正のキーの並びと左の文脈．求めるものが無ければ nil
    public var correctionRequest: (keys: [String], leftContext: String?)? {
        guard awaitsReview else { return nil }
        return reviewRequest
    }

    /// 打っているあいだに前もって求めておく訂正のキーの並びと左の文脈．打鍵が止まったときの correctionRequest と同じ．
    /// 打ち間違いの補正がオフなら求めない(よくある読み違いは訂正を求めずに示す)
    public var prefetchRequest: (keys: [String], leftContext: String?)? {
        guard isReviewable, settings.current.typoCorrection == .standard else { return nil }
        return reviewRequest
    }

    private var reviewRequest: (keys: [String], leftContext: String?)? {
        guard let keys = readingCorrector.pendingKeys(for: composition) else { return nil }
        // 英単語より後ろだけを見直すときは，英単語までの部分も左の文脈にする
        guard let prefix = readingCorrector.unreviewedPrefix(of: composition) else { return (keys, compositionLeftContext) }
        return (keys, String(((compositionLeftContext ?? "") + prefix).suffix(DefaultSettings.maximumLeftContextLength)))
    }

    /// 別のところで求めた訂正を受け取る．そのあと review を呼ぶと見直す
    public func provideCorrections(_ corrections: [String: [ReadingCorrection]]) {
        readingCorrector.provide(corrections)
    }

    /// 訂正が時間内に求まらなかった．今の入力は見直したことにして，求め直さない(次に打てばまた見直す)
    public func skipReview() {
        readingCorrector.markReviewed(composition)
    }

    /// 打鍵が長く止まった(DefaultSettings.liveCorrectionDelay)．打ち間違いを見直し，直すか「もしかして」と示す．
    /// ターミナルの行の頭ではコマンドの名前を打っているかもしれないので見直さない(直すとコマンドとして流せなくなる．R-07)
    public func review(context: InputContext) -> [ClientAction] {
        withReading {
            guard awaitsReview, !(context.profile == .terminal && terminal.state.region == .lineStart) else { return [] }
            reviewReading()
            showsCorrectionNote = true
            refreshRevealedPredictions()
            return render(context: context)
        }
    }

    // MARK: - 英数モード

    /// 英数モードのキー．切り替えのキーは表(route)が先に受けるので，ここに来るのは表に無いキー
    private func handleDirect(_ event: KeyEvent, context: InputContext) -> KeyResult {
        guard event.key == .yen else {
            // 表に無い英数・かな・半角/全角・変換・無変換などは，アプリに渡す
            return .passThrough
        }
        let text = settings.current.yenKey.character(profile: context.profile, optionPressed: event.modifiers.contains(.option))
        return KeyResult(handled: true, actions: [.commit(text)])
    }

    // MARK: - 日本語モード

    /// 日本語モードのキー．入力方式が前のキーから変わっていたら，組み立て中の文字を確定してから処理する
    private func handleJapanese(_ event: KeyEvent, command: KeymapCommand?, context: InputContext) -> KeyResult {
        isSettled = false
        let styleChange = adoptInputStyle()
        if !styleChange.isEmpty, !Self.continuesAfterStyleChange(event) {
            // メニューなどで入力方式が変わっていたら，前の方式の文字を確定する．Backspace・Escape・Enter・Space・矢印などは
            // 確定した文字に効いて意味が変わるので，確定だけにして飲み込む．文字・¥・英数・かなは新しい方式で続けて処理する
            return KeyResult(handled: true, actions: styleChange)
        }
        // 確定して状態が変わったので，表を引き直す
        let command = styleChange.isEmpty ? command : lookUp(event, context: context)
        let routed = routeJapanese(event, command: command, context: context)
        return KeyResult(handled: routed.handled, actions: styleChange + routed.actions)
    }

    /// 入力方式が変わった直後でも，そのまま新しい方式で処理するキー．
    /// 文字・¥・英数・かなは，確定した文字に効かないので続けて処理する．
    /// Space は前の方式の文字を変換するつもりで押したことが多く，新しい方式で空白を入れると意図と違うので，確定だけにする
    private static func continuesAfterStyleChange(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .character: !event.modifiers.contains(.control) && !event.modifiers.contains(.option)
        case .yen, .eisu, .kana, .hankakuZenkaku, .henkan, .muhenkan: true
        default: false
        }
    }

    /// 日本語モードのキー．次の順に回し，前の段で扱ったキーは後ろに回さない．
    /// 1. ターミナルの行(コマンドの行で英字をそのまま流す判断は，ほかの処理より先に要る．
    ///    行の長さと行の終わりは，処理の結果を見て TerminalLine.didHandle で数える)
    /// 2. 分岐図で文節を数字で区切っているところ
    /// 3. キー設定の表のコマンド(R-17)
    /// 4. 表に無い Control の組み合わせ
    /// 5. 分岐図の番号キー
    /// 6. 入力方式ごとの処理(EN 入力・かな入力)
    /// 7. ローマ字入力と共通の処理．文字は読みに足し，表に無いほかのキーは，組み立て中なら何もせず，組み立てていなければアプリに渡す
    private func routeJapanese(_ event: KeyEvent, command: KeymapCommand?, context: InputContext) -> KeyResult {
        // 文字のキー以外(⌫ など)を押したら，打ったキーと読みが対応しなくなるので，ショートコードを追うのをやめる
        let typesCharacter = if case .character = event.key { command == nil } else { false }
        if !typesCharacter {
            typedShortcode = nil
            typedAddress = nil
        }
        if context.profile == .terminal, settings.current.terminalCommands, let result = applyTerminal(event) {
            return result
        }
        if splitMode, case .lattice(var lattice) = phase, let result = handleSplit(event, lattice: &lattice, context: context) {
            return result
        }
        if let command {
            return perform(command, event: event, context: context)
        }
        if event.modifiers.contains(.control) {
            return handleControl(event)
        }
        if case .lattice(var lattice) = phase, case .character(let character) = event.key,
            let result = selectInLattice(character, lattice: &lattice, context: context) {
            return result
        }
        if event.key == .escape, settings.current.escapeSwitchesToDirect, composition.isEmpty, !composingStyles.isEmpty {
            // EN 入力の英字を確定し，英数にして Escape をアプリに渡す(Vim のノーマルモードに 1 回で戻る)
            return switchToDirectPassingEscape(actions: commitAll())
        }
        if let result = applyInputStyle(event, context: context) {
            return result
        }
        switch event.key {
        case .yen:
            let text = settings.current.yenKey.character(profile: context.profile, optionPressed: event.modifiers.contains(.option))
            return insertLiteral(text, rawKey: text.count == 1 ? text.first : nil, context: context)
        case .character(let character):
            return insertCharacter(character, context: context)
        case .escape where !hasComposition && settings.current.escapeSwitchesToDirect:
            // Vim のノーマルモードに戻る Escape で英数にする(設定)．Escape そのものはアプリに渡す
            return switchToDirectPassingEscape(actions: [])
        case .function:
            // 表に無いファンクションキーはアプリに渡す
            return .passThrough
        default:
            if let result = beginReadingCaret(event, context: context) { return result }
            // 表に無いほかのキーは，組み立て中なら何もしない(読みが入力先に混ざらないように)．組み立てていなければアプリに渡す
            return hasComposition ? KeyResult(handled: true) : .passThrough
        }
    }

    // MARK: - キー設定の表(R-17)

    /// 今の状態でこのキーに割り当てたコマンド
    private func lookUp(_ event: KeyEvent, context: InputContext) -> KeymapCommand? {
        if let modeKeyCommand { return modeKeyCommand }
        guard let command = settings.current.keymap.command(for: event, in: keymapState) else { return nil }
        // Windows と Linux では，英数のときと IME を使わないアプリで，IME の機能のキーをアプリに譲る(状態を書いた行のキーは受け取る)
        if !takesToolKeysInDirectMode, command.yieldsKeyInDirectMode, mode == .direct || context.profile == .direct, !hasComposition,
           let stroke = KeyStroke(event), !settings.current.keymap.hasOwnRow(for: stroke, in: keymapState) { return nil }
        // 英字入力で読みを組み立てていないとき(英字を打っているとき・何も打っていないとき)は英語の入力と同じに動かすため，
        // 表は入力モードの切り替えと IME の機能にだけ使う
        if settings.current.inputStyle.typesLetters, composition.isEmpty, !command.changesMode, !command.isTool { return nil }
        return offers(command) ? command : nil
    }

    /// 今の設定で使えるコマンドか．使えないコマンドのキーはアプリに渡す(DLL に渡す，受け取るキーの表にも入れない)
    public func offers(_ command: KeymapCommand) -> Bool {
        // 手書き入力は設定でオンにしたときだけ
        if command == .handwriting { return settings.current.handwriting }
        // パレットは設定でオンにしていて，アプリがパレットを描けるときだけ(描けないのに開くと，キーを受けたまま何も見せなくなる)
        if command.paletteKind != nil { return settings.current.palette && paletteServices != nil }
        return true
    }

    /// 表を引くときの今の状態
    private var keymapState: KeymapState {
        guard mode == .japanese else { return .direct }
        guard hasComposition else { return .idle }
        switch phase {
        case .composing: return .composing
        case .selecting, .lattice, .association: return .converting
        }
    }

    /// 表のコマンドを行う．表は状態ごとに効くコマンドだけを返すので，ここではその状態でできることをする
    /// 入力メニューから手書き入力を開く．キーの「手書き入力」と同じく，組み立て中の文字を確定してからウィンドウを開く．
    /// 手書き入力を使わない設定なら何もしない
    public func openHandwriting() -> [ClientAction] {
        withReading {
            guard settings.current.handwriting else { return [] }
            return commitAll() + [.showHandwriting]
        }
    }

    // MARK: - 絵文字と記号のパレット(R-26)

    /// パレットを開いているか
    public var isPaletteOpen: Bool { palette != nil }

    /// パレットを開く(入力メニューから開くときは kind を nil にし，前に見ていた種類で開く)．組み立て中の文字は確定する．
    /// パレットを使わない設定か，アプリがパレットを描けないなら何もしない
    public func openPalette(_ kind: PaletteItem.Kind? = nil) -> [ClientAction] {
        withReading {
            guard settings.current.palette, let paletteServices else { return [] }
            let actions = commitAll()
            let session = PaletteSession(kind: kind ?? paletteServices.usage.usage.lastKind ?? .emoji, inputMode: mode, services: paletteServices,
                                         settings: settings, keyNames: keyNames, makeComposition: { [unowned self] in newComposition() })
            palette = session
            return actions + [.hideCandidates] + showPalette(session)
        }
    }

    /// パレットのウィンドウをマウスで操作した
    public func palette(_ target: PaletteTarget, context: InputContext) -> [ClientAction] {
        guard !context.isSecure else { return leaveForSecureField() }
        return inField(context) {
            withReading {
                undoableCommit = nil
                guard let palette else { return [] }
                return paletteActions(palette.perform(target), palette: palette)
            }
        }
    }

    private func handlePalette(_ event: KeyEvent, palette: PaletteSession, context: InputContext) -> KeyResult {
        if let command = lookUp(event, context: context) {
            switch command {
            case .emojiPalette, .symbolPalette, .kaomojiPalette, .kanjiPalette:
                // 開いている種類のキーで閉じ，ほかの種類のキーで切り替える
                guard let kind = command.paletteKind, palette.kind != kind else { return KeyResult(handled: true, actions: closePalette()) }
                return KeyResult(handled: true, actions: paletteActions(palette.perform(.mode(kind)), palette: palette))
            case _ where command.changesMode:
                // 日本語入力と英数入力の切り替えは効かせ，探す欄の見せ方を合わせる
                let result = perform(command, event: event, context: context)
                palette.inputMode = mode
                // モードの切り替えが組み立て中の文字を消していても，出し直す
                paletteClientText = nil
                return KeyResult(handled: true, actions: result.actions + showPalette(palette))
            case _ where command.isTool:
                // 設定を開く・手書きなどは，パレットを閉じてから行う
                let closing = closePalette()
                return KeyResult(handled: true, actions: closing + perform(command, event: event, context: context).actions)
            default:
                break
            }
        }
        let outcome = palette.handle(event)
        if outcome == .closeAndPassThrough { return KeyResult(handled: false, actions: closePalette()) }
        return KeyResult(handled: true, actions: paletteActions(outcome, palette: palette))
    }

    private func paletteActions(_ outcome: PaletteSession.Outcome, palette: PaletteSession) -> [ClientAction] {
        switch outcome {
        case .render:
            return showPalette(palette)
        case .insert(let text, let keepsOpen):
            // 確定は入力先の組み立て中の文字(選んでいた文字)を置き換える
            paletteClientText = nil
            return [.commit(text)] + (keepsOpen ? showPalette(palette) : closePalette())
        case .close, .closeAndPassThrough:
            return closePalette()
        case .none:
            return []
        }
    }

    /// パレットを出す(出し直す)．入力先に組み立て中の文字を持たせる作りなら，選んでいる文字を組み立て中の文字として出す．
    /// 組み立て中の文字があるあいだ，入力先のアプリは ⌫ や矢印を自分では処理しない．
    /// ウィンドウを置く場所は組み立て中の文字を出す前の入力位置で決めるので，ウィンドウを先に出す
    private func showPalette(_ palette: PaletteSession) -> [ClientAction] {
        var actions: [ClientAction] = [.showPalette(palette.panel())]
        guard paletteServices?.showsSelectionInClient == true else { return actions }
        // 出す文字が無い(表を読み込んでいるあいだ)ときは nil にして，出していた文字を消す
        let text = palette.clientText.isEmpty ? nil : palette.clientText
        if text != paletteClientText {
            paletteClientText = text
            actions.append(.setMarkedText(text.map { MarkedText([.init($0, style: .converted)]) } ?? .empty))
        }
        return actions
    }

    private func closePalette() -> [ClientAction] {
        guard palette != nil else { return [] }
        palette = nil
        // 入力先に出していた文字は入れずに消す
        let clearing: [ClientAction] = paletteClientText == nil ? [] : [.setMarkedText(.empty)]
        paletteClientText = nil
        return clearing + [.hidePalette]
    }

    private func perform(_ command: KeymapCommand, event: KeyEvent, context: InputContext) -> KeyResult {
        // 子音を打ちかけているあいだの入力中の候補を選んでいるときは，打ちかけを含めた読み全体を作り直す操作は効かない
        // (文節や分岐図に移ると，選んでいる候補と打ちかけの対応が崩れる．Esc で読みに戻れば効く)
        if case .selecting(let selection) = phase, selection.keepsPending, Self.rebuildsWholeReading(command) { return KeyResult(handled: true) }
        // 矢印キーは，表示の向きに合わせて木をたどる
        if let arrow = treeArrow(command, event: event), let result = navigateTree(arrow, event: event, context: context) { return result }
        if case .association(let list, let origin) = phase, let result = performInAssociation(command, list: list, origin: origin, context: context) {
            return result
        }
        if let result = performOnBranchStation(command, context: context) { return result }
        performOnTrunk(command)
        switch command {
        // IME の機能．入力メニューの操作を取り次がないアプリでも効くよう，キーで受ける
        case .openSettings: return KeyResult(handled: true, actions: commitAll() + [.openSettings])
        case .toggleLiveConversion: return KeyResult(handled: true, actions: commitAll() + [.toggleLiveConversion])
        case .handwriting: return KeyResult(handled: true, actions: commitAll() + [.showHandwriting])
        case .emojiPalette: return KeyResult(handled: true, actions: openPalette(.emoji))
        case .symbolPalette: return KeyResult(handled: true, actions: openPalette(.symbol))
        case .kaomojiPalette: return KeyResult(handled: true, actions: openPalette(.kaomoji))
        case .kanjiPalette: return KeyResult(handled: true, actions: openPalette(.kanji))
        case .registerWord:
            // 入力中なら見えている語と読みを登録の欄に移す(組み立て中の文字は入れずに消す)．入力していなければ入力先で選んでいる文字を使う
            guard !composition.isEmpty else {
                // 選んでいる文字を読めないアプリ(Windows の古い DLL)では，空の欄で開く
                return KeyResult(handled: true, actions: [.openWordRegistration(word: context.canReadSelectionForRegistration ? nil : "", reading: nil)])
            }
            let word = shownText
            let reading = composition.conversionReading
            return KeyResult(handled: true, actions: reset() + [.openWordRegistration(word: word, reading: reading)])
        case .openUserDictionary: return KeyResult(handled: true, actions: commitAll() + [.openUserDictionary])
        case .openMenu:
            // 入力メニューを出せないアプリ(Windows の古い DLL)では，キーをアプリに渡す
            guard context.canOpenMenu else { return KeyResult(handled: false, actions: []) }
            let actions = commitAll()
            // 確定した直後に開いたメニューの「再変換」でも，再変換のキーと同じく確定する前の変換に戻せるようにする
            if undoableCommit == nil { undoableCommit = undoingCommit }
            return KeyResult(handled: true, actions: actions + [.openMenu])
        // 入力モード
        case .japaneseMode: return switchMode(to: .japanese)
        case .directMode: return switchMode(to: .direct)
        case .toggleMode: return switchMode(to: mode == .japanese ? .direct : .japanese)
        case .nextInputStyle:
            // 入力方式を順に切り替える(ローマ字 → かな → 英字)．英数のときは日本語に戻してから切り替える
            guard mode == .japanese else {
                mode = .japanese
                return KeyResult(handled: true, actions: [.selectMode(.japanese), .selectInputStyle(nextInputStyle())])
            }
            return KeyResult(handled: true, actions: commitAll() + [.selectInputStyle(nextInputStyle())])
        case .romajiStyle, .kanaStyle, .englishStyle, .englishAutoStyle, .thumbShiftStyle:
            let style = command.inputStyle ?? .romaji
            guard mode == .japanese else {
                mode = .japanese
                return KeyResult(handled: true, actions: [.selectMode(.japanese), .selectInputStyle(style)])
            }
            return KeyResult(handled: true, actions: commitAll() + [.selectInputStyle(style)])
        case .cancelAndDirectMode:
            let actions = hasComposition ? reset() : []
            mode = .direct
            terminal.endLine()
            return KeyResult(handled: true, actions: actions + [.selectMode(.direct)] + modeIndicator(.direct))
        // 文字の入力
        case .insertSpace, .insertAlternateSpace, .insertHalfwidthSpace, .insertFullwidthSpace:
            return insertSpace(command, event: event, context: context)
        // 入力中
        case .convert: return convert(withoutLearning: false, context: context)
        case .reconvert:
            // 組み立て中は効かない(表は入力文字なしの状態に置く)．入力先の選んでいる文字はアプリ側が読む
            guard !hasComposition else { return .passThrough }
            // 確定した直後は文字を選んでいないので，確定を取り消して確定する前の変換に戻す(文節の区切りと選んだ候補も戻る)
            let undone = undoCommit(.conversion, context: context)
            return undone.handled ? undone : KeyResult(handled: true, actions: [.requestReconversion])
        case .convertWithoutLearning: return convert(withoutLearning: true, context: context)
        case .deleteBackward: return handleBackspace(context: context)
        case .insertBoundary:
            // 打っている途中に，今の位置を文節の区切りにする(分岐図でここを必ず区切る)
            let position = composition.kana.count
            if position > 0, !forcedBoundaries.contains(position) { forcedBoundaries.append(position) }
            return KeyResult(handled: true, actions: render(context: context))
        case .acceptSuggestion:
            guard phase == .composing else { return KeyResult(handled: true) }
            // 「もしかして」と示していた読みに直す．示していなければ予測のウィンドウの予測を確定し，
            // 予測も出していなければ，出している入力中の候補のウィンドウから選び始める(↓ と同じ)
            guard readingCorrector.acceptSuggestion(&composition) else {
                if showsRereadingChip {
                    rereading.cycle()
                    return KeyResult(handled: true, actions: renderRereading(context: context))
                }
                if let shown = actionablePrediction {
                    return KeyResult(handled: true, actions: acceptPrediction(shown, context: context))
                }
                guard shownSuggestionPanel != nil, suggestionsShown else { return KeyResult(handled: true) }
                return moveCandidate(.next, context: context)
            }
            usage?.record(.readingCorrected)
            showsCorrectionNote = true
            return KeyResult(handled: true, actions: render(context: context))
        // 字種
        case .toHiragana: return selectVariant(.hiragana, context: context)
        case .toKatakana: return selectVariant(.katakana, context: context)
        case .toHalfwidthKatakana: return selectVariant(.halfwidthKatakana, context: context)
        case .toFullwidthAlphanumeric: return selectVariant(.fullwidthRoman, context: context)
        case .toHalfwidthAlphanumeric: return selectVariant(.halfwidthRoman, context: context)
        case .switchKanaType: return selectVariant(nextKanaType(), context: context)
        case .segmentToHiragana: return selectSegmentVariant(.hiragana, context: context)
        case .segmentToKatakana: return selectSegmentVariant(.katakana, context: context)
        case .segmentToHalfwidthKatakana: return selectSegmentVariant(.halfwidthKatakana, context: context)
        // 候補
        case .nextCandidate: return moveCandidate(.next, context: context)
        case .previousCandidate: return moveCandidate(.previous, context: context)
        case .nextCandidatePage: return moveCandidate(.nextPage, context: context)
        case .previousCandidatePage: return moveCandidate(.previousPage, context: context)
        case .firstCandidate: return moveCandidate(.first, context: context)
        case .lastCandidate: return moveCandidate(.last, context: context)
        case .associate:
            // 連想の一覧は表に広げない(元の出し方の候補の数で出す)
            expandedCandidates = false
            return associate(context: context)
        case .expandCandidates: return toggleGrid(context: context)
        case .enterBranch: return enterBranch(context: context) ?? moveSegment(.next, event: event, context: context)
        // 文節
        case .nextSegment: return moveSegment(.next, event: event, context: context)
        case .previousSegment: return moveSegment(.previous, event: event, context: context)
        case .firstSegment: return moveSegment(.first, context: context)
        case .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8:
            return moveSegment(.index(command.segmentJumpIndex ?? 0), context: context)
        case .lastSegment: return moveSegment(.last, context: context)
        case .nextUncertainSegment, .previousUncertainSegment:
            let forward = command == .nextUncertainSegment
            guard phase == .composing else { return moveSegment(forward ? .nextUncertain : .previousUncertain, context: context) }
            // 入力中は，読み直しで変換が分かれた所へ移る．無ければ，矢印キーは読みの中の入力位置を動かす
            guard rereading.move(forward: forward, isShowing: showsRereadingChip, reading: composition.conversionReading) else {
                return (showsRereadingChip ? nil : beginReadingCaret(event, context: context)) ?? KeyResult(handled: true)
            }
            return KeyResult(handled: true, actions: renderRereading(context: context))
        case .revertSuggestion:
            guard showsRereadingChip, rereading.focused?.choice != 0 else { return KeyResult(handled: true) }
            rereading.choose(0)
            return KeyResult(handled: true, actions: renderRereading(context: context))
        case .extendSegment: return moveSegment(.extend, context: context)
        case .shrinkSegment: return moveSegment(.shrink, context: context)
        case .extendSegmentToWord: return moveSegment(.extendToWord, context: context)
        case .shrinkSegmentToWord: return moveSegment(.shrinkToWord, context: context)
        case .splitSegment: return moveSegment(.split, context: context)
        case .editSegment: return beginInlineEdit(context: context)
        // 確定と取り消し
        case .commit: return KeyResult(handled: true, actions: carryingPending { commitAll() })
        case .commitFirstSegment: return commitFirstSegment(context: context)
        case .cancel:
            if let collapsed = collapseGrid(context: context) { return collapsed }
            return handleEscape(context: context)
        case .backToReading:
            // 全文を読みに戻す．読みを変えるまでは読みのまま見せる(ライブ変換で文に戻さない)
            phase = .composing
            heldReading = composition
            return KeyResult(handled: true, actions: render(context: context))
        case .resumeEditing:
            // 読みに戻し，読みの末尾から打ち続ける．打っている途中と同じに見せる(ライブ変換がオンなら変換して見せる)
            phase = .composing
            heldReading = heldLiteral
            return KeyResult(handled: true, actions: render(context: context))
        case .undoConversionEdit:
            if let collapsed = collapseGrid(context: context) { return collapsed }
            return undoConversionEdit(context: context)
        case .undoPrediction: return undoCommit(.prediction, context: context)
        case .undoCommit: return undoCommit(.any, context: context)
        // 学習
        case .forgetCandidate:
            switch phase {
            case .lattice(let lattice):
                if forget(lattice) { pendingNote = PanelBuilder.candidateForgottenNote }
            case .selecting:
                let candidate = currentCandidate()
                if candidate.isFromEngine {
                    converter.forget(candidate)
                    pendingNote = PanelBuilder.candidateForgottenNote
                }
            case .composing, .association:
                break
            }
            return KeyResult(handled: true, actions: render(context: context))
        case .hidePrediction:
            // 予測のウィンドウに出している語句を「予測に表示しない語句」に入れ，次の予測に替える
            guard phase == .composing, let shown = actionablePrediction,
                  predictionHiding?.hide(shown.prediction.text) == true else { return KeyResult(handled: true) }
            // 打鍵が止まってから予測を出す設定でも，次の予測は待たずに出す(予測を見て押したキーなので)
            if settings.current.predictionDisplay == .afterPause {
                predictionPauseElapsed = true
                refreshRevealedPredictions()
            }
            return KeyResult(handled: true, actions: render(context: context) + [.showNote(PanelBuilder.predictionHiddenNote(shown.prediction.text))])
        case .forgetLastCommit:
            // 最後の確定で記録した直した変換も戻す
            let undone = correctionRecorder?.undoLastCommit() ?? false
            guard converter.forgetLastCommit() || undone else { return KeyResult(handled: true) }
            showsTransientNote = true
            return KeyResult(handled: true, actions: [.showNote(PanelBuilder.lastCommitForgottenNote)])
        }
    }

    /// 分岐図で選んでいる文節の候補を学習から消す．消せたら true．
    ///
    /// 文節の 1 段目は，見えている文(Zenzai が書いた文全体の候補)を切り出したもので，エンジンの文節の候補に無いことがある
    /// (学習で「教派言い天気です」が先に出るようになったときの「教派言い」)．そのときは同じ字のエンジンの候補を探し，
    /// 無ければ文全体の候補のうち，その文節の読みに当たる語だけを消す(ほかの文節の語の学習は残す)
    private func forget(_ lattice: SegmentLattice) -> Bool {
        let segment = lattice.focused, selected = segment.selected
        // 直した変換の記録からも，この読みでこの表記を選んだ行を消す
        let segmentReading = String(composition.conversionReading.dropFirst(segment.readingStart).prefix(segment.readingLength))
        let forgotten = correctionRecorder?.forget(AlignedConversion.Piece(text: selected.text, readingCount: segment.readingLength), reading: segmentReading) ?? false
        if let candidate = selected.isFromEngine ? selected : segment.candidates.first(where: { $0.isFromEngine && $0.text == selected.text }) {
            converter.forget(candidate)
            return true
        }
        let reading = composition.conversionReading
        let sentence = lattice.segments.map(\.selected.text).joined()
        guard let whole = converter.candidates(for: reading).first(where: { $0.isFromEngine && $0.readingCount == reading.count && $0.text == sentence })
        else { return forgotten }
        converter.forget(whole, readingRange: segment.readingStart..<(segment.readingStart + segment.readingLength))
        return true
    }

    // MARK: - ターミナル(R-07)

    /// ターミナルの行の判断に従う．ふつうの処理に回すときは nil
    private func applyTerminal(_ event: KeyEvent) -> KeyResult? {
        let composingKeys = phase == .composing && !composition.isEmpty ? composition.rawKeys : nil
        switch terminal.decide(event, isComposing: hasComposition, composingKeys: composingKeys, holdsLetters: settings.current.inputStyle.typesLetters) {
        case .continue:
            return nil
        case .passThrough:
            return .passThrough
        case .commitCommand(let keys):
            // 打ったとおりの英字で確定する．確定した名前と空白は TerminalLine.didHandle で行の長さに数える
            return KeyResult(handled: true, actions: [.commit(keys + " ")] + reset())
        case .commitAndPass:
            return KeyResult(handled: false, actions: commitAll())
        }
    }

    // MARK: - 入力方式(R-05)

    /// 入力方式がメニューや設定の画面で変わっていたら，前の方式で組み立てていた文字を確定する
    private func adoptInputStyle() -> [ClientAction] {
        let current = settings.current.inputStyle
        defer { lastInputStyle = current }
        guard let last = lastInputStyle, last != current else { return [] }
        return commitAll()
    }

    /// 番号キーで選べる候補の数(分岐図なら注目している文節のページ，一覧ならそのページ)
    private var selectableCount: Int {
        switch phase {
        case .composing:
            return 0
        case .lattice(let lattice):
            return min(lattice.focused.candidates.count, latticeNumberPerPage)
        case .selecting(let selection):
            guard case .candidate(let index) = selection.focus else { return 0 }
            let perPage = listNumberPerPage
            return min(selection.candidates.count - index / perPage * perPage, perPage)
        case .association(let list, _):
            return list.page(perPage: associationPerPage).words.count
        }
    }

    private func nextInputStyle() -> InputStyle {
        let styles = InputStyle.cycled
        // 順に切り替える方式に無い方式(親指シフト入力)からは，先頭の方式に移る
        guard let current = styles.firstIndex(of: settings.current.inputStyle) else { return styles[0] }
        return styles[(current + 1) % styles.count]
    }

    /// 入力方式ごとの解釈に従う．ふつうの処理に回すときは nil
    private func applyInputStyle(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        let style = settings.current.inputStyle
        guard let handler = styleHandlers[style] else { return nil }
        // 英字入力の Tab で開いた分岐図などで英字を打ったら，選んでいる変換で確定してから英字を続ける
        if style.typesLetters, !composition.isEmpty, case .character(let character) = event.key, character.isASCII, character.isLetter {
            let committed = commitAll()
            if case .handled(let result)? = handler.interpret(event, state: InputStyleState(settings: settings.current, selectableCount: 0,
                                                                                         precedingText: context.precedingText)) {
                return KeyResult(handled: result.handled, actions: committed + result.actions)
            }
            return KeyResult(handled: true, actions: committed)
        }
        // 英字入力で日本語の読みを組み立てているあいだ(Tab で開いた分岐図)は，ほかのキーをふつうの処理に回す(Enter で確定など)
        if style.typesLetters, !composition.isEmpty { return nil }
        let state = InputStyleState(settings: settings.current, selectableCount: selectableCount, precedingText: context.precedingText)
        switch handler.interpret(event, state: state) {
        case nil:
            return nil
        case .handled(let result):
            return result
        case .convertRomaji(let keys):
            // 英字入力の語を日本語の読みにし，分岐図で変換を選べるようにする．Esc で英字に戻す
            var actions: [ClientAction] = commitAll()
            if !hasComposition {
                setLeftContext(context.precedingText)
                converter.setApplication(context.applicationID)
            }
            composition = newCompositionForEnglishInput()
            for key in keys { composition.insertRomaji(key) }
            convertedFromEnglish = keys
            enterConversion()
            actions += [.hideCandidates] + render(context: context)
            return KeyResult(handled: true, actions: actions)
        case .insertKana(let kana):
            var actions: [ClientAction] = []
            if phase != .composing { actions += commitKeepingClosers() }
            if !hasComposition {
                setLeftContext(context.precedingText)
                converter.setApplication(context.applicationID)
            }
            let reading = composition.kana
            composition.insertKana(kana)
            pairBracket(after: reading, profile: context.profile)
            if SymbolTable.commitsComposition(after: kana, settings: settings.current) {
                return KeyResult(handled: true, actions: actions + commitKeepingClosers())
            }
            return KeyResult(handled: true, actions: actions + render(context: context))
        }
    }

    /// 表に無い Control の組み合わせ
    private func handleControl(_ event: KeyEvent) -> KeyResult {
        // EN 入力の英字は，確定してからキーをアプリに渡す(Ctrl+A などで英字が残らないように)
        if !composingStyles.isEmpty { return KeyResult(handled: false, actions: commitAll()) }
        // 読みを組み立てている途中の Control+文字は，読みが入力先に混ざらないよう，アプリに渡さずに捨てる
        guard !composition.isEmpty, case .character = event.key else { return .passThrough }
        return KeyResult(handled: true)
    }

    /// 読み全体を字種に変えて選ぶ(既定では F6〜F10 と Ctrl+J/K/;/L/:．R-03)．
    /// 英数を選んでいるときに同じキーをまた押すと，英字の大文字と小文字を順に変える(設定)
    private func selectVariant(_ variant: ScriptVariant, context: InputContext) -> KeyResult {
        guard let text = variant.apply(to: composition) else { return KeyResult(handled: true) }
        var letterCase = LetterCase.asTyped
        if settings.current.cyclesLetterCase, variant.isAlphanumeric, case .selecting(let current) = phase, current.focus == .variant(variant) {
            letterCase = current.letterCase.next(for: text)
        }
        var selection = makeSelection(focus: .variant(variant))
        selection.letterCase = letterCase
        phase = .selecting(selection)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 分岐図(文節ごとの一覧)で，注目している文節だけを字種に変える(上の枝の字種を選ぶ)．ほかの文節の選んだ候補は変えない．
    /// 文全体の一覧では文節が 1 つなので，読み全体を字種に変える
    private func selectSegmentVariant(_ variant: ScriptVariant, context: InputContext) -> KeyResult {
        guard case .lattice(var lattice) = phase else { return selectVariant(variant, context: context) }
        guard let index = segmentVariantIndex(variant, in: lattice.focused), lattice.selectVariant(at: index) else { return KeyResult(handled: true) }
        phase = .lattice(lattice)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 文字を読みに足す．「:bow:」のように読みの先頭の「:」から打ったショートコードを「:」で閉じたら，読みに替えて絵文字を確定する(R-26)
    private func insertCharacter(_ character: Character, context: InputContext) -> KeyResult {
        let tracked = phase == .composing ? typedShortcode : nil
        typedShortcode = nil
        if character == ":", let tracked, let emoji = shortcodeEmoji(String(tracked.dropFirst())) {
            keepsClosers = true
            defer { keepsClosers = false }
            return KeyResult(handled: true, actions: reset() + [.commit(emoji)])
        }
        let startsShortcode = character == ":" && !hasComposition && shortcodeInputAvailable
        let address = phase == .composing && addressInputAvailable && TypedAddress.isAddressCharacter(character)
            ? (hasComposition ? typedAddress : "").map { $0 + String(character) } : nil
        let typedBefore = typedAddress
        typedAddress = nil
        let leavesColor = resumeTypedColor(typedBefore, before: character)
        let result = insertComposedCharacter(character, context: context)
        guard hasComposition, phase == .composing else { return result }
        // 色の値の形でなくなったら，このあとは見分けない
        if leavesColor { return result }
        typedAddress = address
        if let address, TypedAddress.isAddress(address) || isTypedCode(address) {
            // メールアドレスや URL の形か，16 進数・色の値・数字の混ざる名前の形(0xff・#ff8800・utf8)になった．かなにせず，打ったとおりの文字を読みにする
            typedCodeReading = address.hasPrefix("#") ? composition : nil
            composition = newComposition()
            composition.insertLiteral(address, rawKey: nil)
            // 変換しない(英語の語の辞書の書き方「HTTPS」などにしない)．見えているとおりに確定する
            heldReading = composition
            typedLiteral = composition
            corrector.reset()
            readingCorrector.forgetReview()
            alphabetRun = false
            return KeyResult(handled: true, actions: render(context: context))
        }
        if startsShortcode {
            typedShortcode = ":"
        } else if let tracked, PaletteSearch.Query.isShortcodeCharacter(character) {
            typedShortcode = tracked + String(character)
        }
        return result
    }

    /// 打ったキーの並びが，16 進数・色の値・数字の混ざる名前か．今の組み立て中の文字と比べて，かなにならない英字が残るものだけを名前とみなす
    private func isTypedCode(_ typed: String) -> Bool {
        // 数字や英字を全角で入れる設定のときは，設定の幅のまま入れる
        guard settings.current.numberWidth != .fullwidth, settings.current.alphabetWidth != .fullwidth else { return false }
        let readsAsKana = composition.pending.isEmpty && !composition.kana.contains { $0.isASCII && $0.isLetter }
        guard CodeValue.isTypedCode(typed, readsAsKana: readsAsKana) else { return false }
        // もう打ったとおりになっている名前(「mp3」)は，今までどおり変換できるままにする
        return typed.hasPrefix("#") || typed.lowercased().hasPrefix("0x") || composition.displayReading != typed
    }

    /// 打ったとおりに入れた色の値(typed)に，次の文字を足す前の用意．色の値の形でなくなるなら true
    /// - 足しても色の値の形なら，ふつうに読んだ組み立て中の文字に戻す(足したあとにもう一度見分ける)
    /// - 英字を足すと形に合わず，日本語や英単語のタグの途中だったと分かったら(「#10d」+「o」，「#feedb」+「l」)，ふつうの読みに戻す
    /// - そのほかは，色の値を打ったとおりに残す(「#ff8800」+「w」)
    private func resumeTypedColor(_ typed: String?, before character: Character) -> Bool {
        defer { typedCodeReading = nil }
        guard let typed, let reading = typedCodeReading, heldLiteral != nil else { return false }
        guard character.isASCII, character.isLetter || character.isNumber else { return true }
        composition = reading
        typedLiteral = nil
        heldReading = nil
        if character.isHexDigit, typed.count < CodeValue.maximumColorLength { return false }
        var continued = reading
        if character.isLetter { continued.insertRomaji(character) }
        guard continued.kana.contains(where: { $0.isASCII && $0.isLetter }), let length = CodeValue.colorLength(in: typed) else { return true }
        composition = newComposition()
        composition.insertLiteral(String(typed.prefix(length)), rawKey: nil)
        for key in typed.dropFirst(length) {
            if key.isLetter { composition.insertRomaji(key) } else { composition.insertLiteral(String(key), rawKey: nil) }
        }
        return true
    }

    /// 打っているキーをメールアドレスや URL として見分けるか．ローマ字入力のときだけ(かな入力のキーはかな，EN 入力は英字をそのまま入れる)
    private var addressInputAvailable: Bool {
        settings.current.inputStyle == .romaji && mode == .japanese
    }

    /// 打っているショートコードを絵文字にできるか．パレットを使う設定で，ローマ字入力のときだけ
    /// (かな入力の「:」のキーは「け」，EN 入力は英字をそのまま入れる)
    private var shortcodeInputAvailable: Bool {
        settings.current.palette && settings.current.inputStyle == .romaji && paletteServices?.catalog.index != nil
    }

    /// ショートコード(「bow」)の絵文字を，既定の肌の色にして返す．使った記録も残す．無ければ nil
    private func shortcodeEmoji(_ name: String) -> String? {
        guard shortcodeInputAvailable, !name.isEmpty, let paletteServices, let index = paletteServices.catalog.index,
              let item = index.catalog.item(forShortcode: name) else { return nil }
        let usage = paletteServices.usage
        if settings.current.paletteRecordsHistory, !settings.current.learningPaused {
            let now = paletteServices.now()
            usage.update { $0.record(item.text, at: now) }
        }
        return item.text(skinTone: usage.usage.effectiveSkinTone(for: item.text))
    }

    /// 数字と記号(英大文字を除く ASCII の図形文字)を，表だけで決めるローマ字の表の行として読むか．
    /// 打ちかけにそのキーを続けた並びか，そのキーだけの並びが，表の行の入力かその途中になるときに読む(Composition.readsAsRomajiByTable)．
    /// 表の行は句読点・記号・数字の幅の設定より先に使うが，前の文字で意味が決まるもの(英数字のあとのハイフン，数字のあとの小数点と桁区切り，
    /// 数字のあとの「/」「:」)は設定のままにする(「3.14」の「.」を表の「。」に，「12:30」の「:」を AZIK の「ー」にしない)．これまでの標準の表では常に false
    private func readsAsRomajiByTable(_ character: Character, hyphen: String?, after previous: Character?) -> Bool {
        guard let value = character.asciiValue, (0x21...0x7E).contains(value), !character.isLetter, hyphen == nil,
              composition.readsAsRomajiByTable(character) else { return false }
        return SymbolTable.numberSeparator(for: character, after: previous, settings: settings.current) == nil
            && !SymbolTable.mayJoinDigits(character, after: previous, settings: settings.current)
    }

    private func insertComposedCharacter(_ character: Character, context: InputContext) -> KeyResult {
        var actions: [ClientAction] = []
        if case .selecting = phase, let number = numberKey(character) {
            // 候補を選んでいるときの番号キーは，その候補を確定する．その番号の候補が無ければ何もしない(打ち損じで確定しない)
            guard selectByNumber(number, perPage: listNumberPerPage) else { return KeyResult(handled: true) }
            return KeyResult(handled: true, actions: carryingPending { commitAll() })
        }
        if case .association(var list, let origin) = phase, let number = numberKey(character) {
            // 連想の一覧の番号キーも，その語句を確定する．その番号の語句が無ければ何もしない
            guard list.select(number: number, perPage: associationPerPage) else { return KeyResult(handled: true) }
            phase = .association(list, origin: origin)
            // 先の枝の丸の中身では，その語を文節に採るだけにする(全文は確定しない)
            if isInStationItems { return adoptStationItem(context: context) }
            return KeyResult(handled: true, actions: commitAll())
        }
        if phase != .composing {
            // 候補を選んでいる途中で打ち始めたら，選んでいる候補を確定して続ける(置いてある閉じ括弧は，続きの後ろに置いたままにする)．
            // 子音を打ちかけているあいだの候補なら，打ちかけは残るので，打った文字はその続きになる
            actions += carryingPending { commitKeepingClosers() }
        }
        if !hasComposition {
            composition = newComposition()
            // 打ち始めに，入力位置の前の文字列を変換の手がかりとして渡す(「AAA」+「まで」)
            setLeftContext(context.precedingText)
            converter.setApplication(context.applicationID)
        }
        let startsAlphabet = settings.current.shiftStartsAlphabet && character.isASCII && character.isLetter && character.isUppercase
        if startsAlphabet { alphabetRun = true }
        // 英字の中の「-」(Wi-Fi)は英字の続き
        if alphabetRun, !(character.isASCII && (character.isLetter || character == "-")) { alphabetRun = false }
        // 直前の文字．ローマ字を打ちかけていれば(「z」+「.」→「…」など)，記号はローマ字の続きにする
        let previous = composition.pending.isEmpty ? composition.kana.last : nil
        // 英数字のあとの「-」は長音でなくハイフン(「A-1」「3-4」．設定)
        let hyphen = character == "-" && !alphabetRun ? SymbolTable.hyphen(after: previous, settings: settings.current) : nil
        let isRomaji = !alphabetRun && (
            (character.isASCII && character.isLetter && character.isLowercase)
                || (character == "-" && hyphen == nil)
                || (character == "'" && composition.pending == "n")
                // 「z.」→「…」，「z[」→「『」など，z と組み合わせる記号
                || (composition.pending == "z" && Self.zSymbolKeys.contains(character))
                || readsAsRomajiByTable(character, hyphen: hyphen, after: previous))
        if isRomaji {
            if let typed = typedBeforeEnglishWord {
                // 打鍵が止まったときに英単語にした読みは，語がまだ続いていたので打ったままに戻す
                composition = typed
                readingCorrector.forgetReview()
            }
            let kanaCount = composition.kana.count
            let reading = composition.kana
            composition.insertRomaji(character)
            // 表の行で入れた括弧(「z[」→「『」)も組にする
            pairBracket(after: reading, profile: context.profile)
            readingCorrector.didType(character)
            if corrector.active != nil, corrector.handleFollowingRomaji(in: &composition) == .waiting {
                return KeyResult(handled: true, actions: actions + render(context: context))
            }
            // カスタムの表の行で句読点が入ったときも，句読点まで確定する設定に従う(標準の表では，句読点はローマ字として打たない)
            if composition.usesCustomRomajiTable, composition.pending.isEmpty, composition.kana.count > kanaCount,
               let last = composition.kana.last, SymbolTable.commitsComposition(after: String(last), settings: settings.current) {
                return KeyResult(handled: true, actions: actions + commitKeepingClosers())
            }
        } else if character.isASCII && (character.isLetter || character.isNumber || (alphabetRun && character == "-")) || hyphen != nil {
            // 英単語に続けて打った大文字と数字は識別子の続き(「userName」「v2」)なので，綴りを直さず打ったとおりにする(R-06)
            corrector.commitAsTyped(into: &composition)
            readingCorrector.didInsertLiteral()
            let width = character.isNumber ? settings.current.numberWidth : settings.current.alphabetWidth
            let text = hyphen ?? (width == .fullwidth ? KanaWidth.fullwidthASCII(from: String(character)) : String(character))
            // 読みの先頭の「-」に数字を続けたら，長音を符号にする(「-3」)
            if let digit = text.first, let sign = SymbolTable.sign(before: digit, settings: settings.current) {
                composition.replaceLeadingLongVowel(with: sign)
            }
            // 数字のあいだの「/」「:」は，日付・時刻・分数の区切りにする(「2026/09/30」「12:30」)
            if character.isNumber, let separator = SymbolTable.separatorBetweenDigits(tail: Array(composition.kana.suffix(2)), settings: settings.current) {
                composition.replaceLastCharacter(with: separator)
            }
            composition.insertLiteral(text, rawKey: character)
            corrector.joinSlashes(in: &composition)
        } else if let separator = SymbolTable.numberSeparator(for: character, after: previous, settings: settings.current) {
            // 数字のあとの「.」「,」は小数点と桁区切り(「3.14」「1,000」．設定)．句読点ではないので，句読点で確定しない
            corrector.commitAsTyped(into: &composition)
            readingCorrector.didInsertLiteral()
            composition.insertLiteral(separator, rawKey: character)
        } else {
            let text = SymbolTable.text(for: character, profile: context.profile, settings: settings.current)
            if !hasComposition && text == String(character) {
                // 半角のままの記号は，組み立てを始めない(プログラミング中に Enter を要求しない)．利用者が半角にした記号のキーと
                // 「\」(US 配列など．「¥」のキーと同じ)はここで入れ，ほかはアプリに渡す(Windows では，受け取ると答えた文字のキーをあとから渡すと，届かないアプリがある)
                guard text == YenKeyPolicy.backslash || SymbolTable.isHalfwidthByRule(character, profile: context.profile, settings: settings.current) else {
                    return KeyResult(handled: false, actions: actions)
                }
                return KeyResult(handled: true, actions: actions + [.commit(text)])
            }
            if character == "_" || (character == "." && context.profile.prefersHalfwidthSymbols) {
                // 「user_name」「a.b」の識別子は直さない(R-06)
                corrector.commitAsTyped(into: &composition)
            } else {
                finishEnglishWord()
            }
            readingCorrector.didInsertLiteral()
            let reading = composition.kana
            composition.insertLiteral(text, rawKey: character)
            pairBracket(after: reading, profile: context.profile)
            if SymbolTable.commitsComposition(after: text, settings: settings.current) {
                // 句読点(と ？ ！)を打ったら，その記号まで確定する(設定)．置いてある閉じ括弧は，続きの後ろに置いたままにする
                return KeyResult(handled: true, actions: actions + commitKeepingClosers())
            }
        }
        updateCorrection(waits: false)
        return KeyResult(handled: true, actions: actions + render(context: context))
    }

    /// 読みの末尾に文字を足したあとに呼ぶ．足した文字が，置いてある閉じ括弧と同じなら，その閉じ括弧を消す(自分で打った閉じ括弧と二重にしない)．
    /// 開き括弧なら，対応する閉じ括弧を置く(設定)．エディタとターミナルでは，アプリが閉じ括弧を補うので置かない
    /// - Parameter reading: 足す前の読み(かなになった部分)
    private func pairBracket(after reading: String, profile: AppProfile) {
        let kana = composition.kana
        guard kana.count > reading.count, kana.hasPrefix(reading), let last = kana.last else { return }
        if let placed = pendingClosers.firstIndex(of: last) {
            // 内側の括弧を閉じる前に打った外側の閉じ括弧も，置いてあるものの代わりにする(自分で閉じ括弧を打つ打ち方で，確定する文字を変えない)
            pendingClosers.remove(at: placed)
        } else if let closer = placedCloser {
            // 配列の行が括弧の組を出したときは，設定によらず置く
            pendingClosers.insert(closer, at: pendingClosers.startIndex)
        } else if settings.current.autoClosingBrackets, !profile.prefersHalfwidthSymbols, let closer = SymbolTable.closingBracket(for: last) {
            pendingClosers.insert(closer, at: pendingClosers.startIndex)
        }
    }

    /// テンキーの数字と記号を，半角のまま読みに入れる(テンキーの Enter で計算する設定のとき)
    private func insertKeypadCharacter(_ character: Character, context: InputContext) -> KeyResult {
        if !hasComposition {
            composition = newComposition()
            setLeftContext(context.precedingText)
            converter.setApplication(context.applicationID)
        }
        corrector.commitAsTyped(into: &composition)
        readingCorrector.didInsertLiteral()
        composition.insertLiteral(String(character), rawKey: character)
        updateCorrection(waits: false)
        return KeyResult(handled: true, actions: render(context: context))
    }

    private func insertLiteral(_ text: String, rawKey: Character?, context: InputContext) -> KeyResult {
        if !hasComposition {
            return KeyResult(handled: true, actions: [.commit(text)])
        }
        if phase != .composing {
            return KeyResult(handled: true, actions: commitKeepingClosers() + [.commit(text)])
        }
        finishEnglishWord()
        readingCorrector.didInsertLiteral()
        composition.insertLiteral(text, rawKey: rawKey)
        updateCorrection(waits: false)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 空白を入れる．組み立て中の文字は確定してから入れる．
    /// 幅はコマンドと設定で決まる(KeymapCommand.insertsFullwidthSpace)．設定に従う空白は，プログラミング用のアプリでは常に半角にする
    private func insertSpace(_ command: KeymapCommand, event: KeyEvent, context: InputContext) -> KeyResult {
        // Space で英字のまま入れるところを終える
        alphabetRun = false
        let fullwidth = command.insertsFullwidthSpace(setting: settings.current.spaceWidth, profile: context.profile) ?? false
        let actions = commitAll()
        if let stroke = KeyStroke(event), command.passesSpaceKey(stroke, spaceWidth: settings.current.spaceWidth, profile: context.profile) {
            // 半角の空白は，Space そのものをアプリに渡す(アプリの補完などを妨げない)．
            // 入力していないときは，Windows の DLL がこのキーをエンジンに送らずにアプリへ渡す(WireSessionState)
            return KeyResult(handled: false, actions: actions)
        }
        return KeyResult(handled: true, actions: actions + [.commit(fullwidth ? Self.fullwidthSpace : " ")])
    }

    /// 変換する．英単語にした語は英単語のまま，まわりの日本語を今までどおり変換する(R-02，Q-01)．
    /// 打ったままの読みは候補から選べる
    private func convert(withoutLearning: Bool, context: InputContext) -> KeyResult {
        // Space で英字のまま入れるところを終える
        alphabetRun = false
        if withoutLearning {
            converter.suspendLearningUntilEnd()
            learningSuspended = true
        }
        // 打ち間違いの訂正を別のところで求めていて，まだ求め終わっていなければ，変換はすぐに出し，訂正は裏で求め続けてもらう．
        // 訂正を待ってから変換すると候補が出るのが遅れ，待ちきれずにやめると直すことも「もしかして」と示すこともできない
        let pending = conversionCorrectionRequest
        enterConversion()
        lateCorrection = pending
        return KeyResult(handled: true, actions: render(context: context) + (pending == nil ? [] : [.awaitCorrections]))
    }

    /// 変換の前に求めておく訂正のキーの並びと左の文脈．求めるものが無いか，訂正をこの中で求めるときは nil
    public var conversionCorrectionRequest: (keys: [String], leftContext: String?)? {
        guard phase == .composing, settings.current.typoCorrection == .standard,
            (composition.rawKeys?.count ?? 0) >= DefaultSettings.minimumKeysForLiveCorrection,
            let keys = readingCorrector.pendingKeys(for: composition, final: true) else { return nil }
        return (keys, compositionLeftContext)
    }

    /// Space で変換したあとに裏で求めてもらう訂正のキーの並びと左の文脈(.awaitCorrections を返したとき)．無ければ nil
    public var lateCorrectionRequest: (keys: [String], leftContext: String?)? { lateCorrection }

    /// Space で変換したあとに届いた訂正で，変換を直す(直した候補を選ぶか「もしかして」と示す)．
    /// 変換したあとにキーを押していたら(候補を選び直したなど)何もしない．訂正で何も変わらなければ何もしない
    public func applyLateCorrections(_ corrections: [String: [ReadingCorrection]], context: InputContext) -> [ClientAction] {
        withReading {
            guard lateCorrection != nil else { return [] }
            lateCorrection = nil
            switch phase {
            case .lattice, .selecting: break
            default: return []
            }
            let saved = phase
            readingCorrector.provide(corrections)
            phase = .composing
            enterConversion(recordsUsage: false)
            guard readingCorrector.isApplied || readingCorrector.suggestion != nil else {
                phase = saved
                return []
            }
            return render(context: context)
        }
    }

    /// ひらがな → 全角カタカナ → 半角カタカナ → ひらがな の順の次の字種．かなの字種を選んでいなければ全角カタカナ
    private func nextKanaType() -> ScriptVariant {
        guard case .selecting(let selection) = phase, case .variant(let current) = selection.focus else { return .katakana }
        switch current {
        case .hiragana: return .katakana
        case .katakana: return .halfwidthKatakana
        case .halfwidthKatakana: return .hiragana
        case .fullwidthRoman, .halfwidthRoman: return .katakana
        }
    }

    /// 変換を始める．設定が一覧でなければ分岐図にする．
    /// 英単語を補正しているときは，直した英単語を読みの中に確定させてから分岐図にする(打ったままに戻すのは補正の直後の Space)
    private func enterConversion(recordsUsage: Bool = true) {
        branchDetailShown = false
        branchStation = nil
        trunkLevel = false
        if recordsUsage { usage?.record(.conversionOpened) }
        conversionHistory.clear()
        if phase == .composing, let shown = literalShownBeforeConversion() ?? sentenceShownBeforeConversion() { sentenceKeptInConversion = shown }
        heldReading = heldLiteral
        freezeWordsReadAsRomaji()
        adoptSingleNasalReading(forConversion: true)
        reviewReading(final: true)
        guard settings.current.candidatePresentation.segmentsReading else {
            prepareFusionForConversion()
            phase = .selecting(makeSelection(focus: .candidate(0)))
            listUntouched = true
            listAwaitsFusion = activeFusing.map { $0.canFuse && !$0.hasFusion(for: composition.conversionReading) } ?? false
            rereading.hideChip()
            showsRereadingChip = false
            return
        }
        corrector.commit(into: &composition)
        prepareFusionForConversion()
        // 区切りと幹だけの分岐図をすぐ出し，注目している文節の候補だけをここで求める．ほかの文節は followUps で足す
        phase = .lattice(initialLattice(latticeBuilder, quick: true))
        // 分岐図を出した直後は，幹の上(文節)から始める(設定)．← → でそのまま文節を移れる．Space と番号キーは今までどおり候補を選ぶ
        trunkLevel = treeNavigation && settings.current.branchStartsOnTrunk && !isSegmentList
        latticeUntouched = true
        if case .lattice(let lattice) = phase { fillPendingSegments(only: lattice.focusedIndex) }
        // 変換してから読みに戻ったときに，チップをもう一度出さない
        rereading.hideChip()
        showsRereadingChip = false
    }

    /// 打ったとおりに入れた文字のままの読み(typedLiteral)．続けて打つか消して読みが変わっていれば nil．変換から読みに戻ったときも，変換せずに見せる
    private var heldLiteral: Composition? { typedLiteral == composition ? typedLiteral : nil }

    /// 打ったとおりに入れた文字を見せているとき，その文字と読み
    private func literalShownBeforeConversion() -> (candidate: Candidate, reading: String)? {
        guard heldLiteral != nil else { return nil }
        let reading = composition.conversionReading
        return (Candidate(text: composition.displayReading, readingCount: reading.count, origin: .variant(.hiragana)), reading)
    }

    /// 今見えている，読み全体を変換した文と，その読み．読みのまま・英単語の補正・予測などを見せているとき，あとから打ったかながまだ変換されていないとき，
    /// 読み直しで文節を入れ替えたとき，学習を使わずに変換するとき(学習した語を外すための操作なので，見えている文から変わってよい)は nil．
    /// 末尾の短い語をかなで見せていれば，その語を変換した文(見せた文のもとの候補)
    private func sentenceShownBeforeConversion() -> (candidate: Candidate, reading: String)? {
        guard let shown = lastLive, let candidate = shown.candidate, shown.reading == composition.conversionReading, !shown.converted.isEmpty,
              rereading.replacements.isEmpty, !learningSuspended, renderedMarkedText?.text == shown.shown else { return nil }
        return (candidate, shown.reading)
    }

    /// Space で出す分岐図．打っている途中に入れた区切りと，打ち間違いの訂正を入れる(状態は変えない)．
    /// quick なら文節ごとの候補をまだ求めない(LatticeBuilder.quickBuild)
    private func initialLattice(_ builder: LatticeBuilder, quick: Bool = false) -> SegmentLattice {
        let focus = settings.current.initialFocus
        var lattice = quick ? builder.quickBuild(reading: composition.conversionReading, focus: focus)
            : builder.build(reading: composition.conversionReading, focus: focus)
        if !forcedBoundaries.isEmpty, !readingCorrector.isApplied {
            // 打っている途中に入れた区切りで，必ず文節を分ける．打ち間違いを直したときは読みの位置が変わるので使わない(入力中の表示と同じ)
            lattice = builder.splitting(lattice, at: forcedBoundaries, reading: composition.conversionReading)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        if let typed = readingCorrector.typedComposition(from: composition) {
            // 打ち間違いを直した文節は，自動のときいちばん先に選ぶ(confidenceGap を最小にしてある)
            lattice = builder.addingTyped(lattice, typedReading: typed.conversionReading, reading: composition.conversionReading)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        if corrector.active == nil, !readingCorrector.isApplied, let english = corrector.englishAlternative(in: composition) {
            // 読みの頭が英単語でもあるとき(「time」+「で」)は，その文節に英単語にした候補を入れる(日本語か英語かを決めつけない)
            lattice = builder.addingEnglishWord(lattice, englishReading: english.reading, reading: composition.conversionReading, offset: english.offset)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        if let romaji = composition.conversionReadingWithFrozenWordsAsKana {
            // 英単語にした語(「demo」)の文節に，ローマ字として読んだかな(でも)の候補を入れる
            lattice = builder.addingRomajiReading(lattice, romajiReading: romaji, reading: composition.conversionReading)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        if let suggested = readingCorrector.suggestion ?? readingCorrector.nasalAlternative(for: composition, makeComposition: newComposition),
            readingCorrector.typedComposition(from: composition) == nil {
            // 「もしかして」と示しているときは，その文節だけ直せるよう，直した候補を該当の文節に入れる．
            // 英単語の候補を入れたあとに入れる(先に入れると，英単語の候補のために文節をまとめ直したときに消える)．
            // 「nn」のあとの母音を な行に読み替えた読み(konnichiha → こんにちは)は，示していなくても入れる
            lattice = builder.addingCorrection(lattice, correctedReading: suggested.conversionReading, reading: composition.conversionReading)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        if !otherReadings.isEmpty {
            lattice = builder.addingOtherReadings(lattice, otherReadings: otherReadings, reading: composition.conversionReading)
            lattice.focusedIndex = lattice.initialFocus(focus)
        }
        return addingRereading(to: lattice, builder: builder, focus: focus)
    }

    /// 記号を打つ前に，打ち終えた語を英単語にする(「window」+「,」→「window、」)．打ち間違いを直して見せているときは，直した読みのままにする
    private func finishEnglishWord() {
        guard !readingCorrector.isApplied else {
            corrector.skipRegions(upTo: composition.rawKeys?.count ?? 0)
            return
        }
        corrector.finishWord(in: &composition)
    }

    /// 記号で終わった部分の英単語を見分ける(「gitwotukau,」→「gitを使う、」)
    private func freezeFinishedRegions() {
        guard phase == .composing, !readingCorrector.isApplied else { return }
        let context = WordLanguageContext.of(precedingText: compositionLeftContext)
        if corrector.freezeFinishedRegions(in: &composition, leftContext: context) { didFreezeEnglishWord() }
    }

    /// ローマ字として読めてしまう英単語を英単語にする(「gitwotukau」→「gitを使う」)．打ち間違いを直して見せているときはしない．
    /// tentatively は打鍵が止まったとき．止まったところが語の終わりとは限らないので，読みの中の英単語は続きを打ったあとに見分け直す
    @discardableResult
    private func freezeWordsReadAsRomaji(tentatively: Bool = false) -> EnglishWordCorrector.FrozenEnglish? {
        guard phase == .composing, !readingCorrector.isApplied else { return nil }
        freezeFinishedRegions()
        // 英語にも日本語にも読める語(「make」)は，前が英語のときや利用者が決めた語なら英語にする
        let context = WordLanguageContext.of(precedingText: compositionLeftContext)
        var restored = false
        var frozen = corrector.freezeWords(in: &composition, leftContext: context, tentatively: tentatively, restored: &restored)
        if corrector.joinFileNames(in: &composition) { frozen = .wordInReading }
        corrector.joinSlashes(in: &composition, atRest: true, isFinal: !tentatively)
        if frozen != nil {
            didFreezeEnglishWord()
        } else if restored {
            // 英単語にした語を日本語に戻した．読みが変わったので見直し直す
            readingCorrector.forgetReview()
        }
        return frozen
    }

    /// 読みの中の語を英単語にした．読みが変わったので，打ち間違いを見直し直す
    private func didFreezeEnglishWord() {
        readingCorrector.forgetReview()
        usage?.record(.englishCorrected)
    }

    /// 1 つだけの n を「ん」に読み替えた読み(konya → こんや)のほうがはっきりもっともらしければ，その読みにする．
    /// ライブ変換で打鍵が止まったとき・Enter・Space のどれでも同じ読みで変換する．Esc で打ったままの読みに戻せる
    private func adoptSingleNasalReading(forConversion: Bool = false) {
        guard phase == .composing, readingCaret == nil, corrector.active == nil, !composition.containsSymbols else { return }
        let prepare: ((String) -> Void)? = forConversion ? { [unowned self] in self.prepareFusionForReading($0) } : nil
        let adopted = readingCorrector.adoptSingleNasal(&composition, final: true, prepareForConversion: prepare, makeComposition: newComposition)
        if adopted { usage?.record(.readingCorrected) }
    }

    /// 日本語の打ち間違いを見直す(「ようですね」→「よいですね」)．英単語を直しているときは見直さない
    /// final は打ち終えたとき(変換する)．末尾の打ちかけのローマ字も見直す
    private func reviewReading(final: Bool = false) {
        // 綴りを直した英単語のあとに日本語が続くときは，日本語の打ち間違いとしても見直し，直せる・示せるなら日本語に譲る
        // (tkitou → 英単語の bit ではなく 適当)．英単語の補正は取り消し，同じ位置では直し直さない
        let yields = corrector.yieldsToJapanese(in: composition)
        guard corrector.active == nil || yields else { return }
        let wasApplied = readingCorrector.isApplied
        readingCorrector.review(&composition, makeComposition: newComposition, final: final)
        if yields {
            // 日本語として確かに直せる(「もしかして」でなく直す)ときだけ譲る．示すだけの弱い訂正で英単語(jvascript → javascript)を消さない
            guard readingCorrector.isApplied else {
                readingCorrector.withdrawSuggestion()
                return
            }
            _ = corrector.dismiss()
        }
        if !wasApplied, readingCorrector.isApplied { usage?.record(.readingCorrected) }
    }

    /// 一覧の種類の行で字種を左右に移る．種類の行にいなければ何もしない
    private func handleHorizontal(forward: Bool, context: InputContext) -> KeyResult {
        guard case .selecting(var selection) = phase, case .variant(let current) = selection.focus else { return KeyResult(handled: true) }
        let available = ScriptVariant.allCases.filter { $0.apply(to: composition) != nil }
        guard let index = available.firstIndex(of: current) else { return KeyResult(handled: true) }
        let next = available[(index + (forward ? 1 : available.count - 1)) % available.count]
        selection.focus = .variant(next)
        selection.letterCase = .asTyped
        phase = .selecting(selection)
        return KeyResult(handled: true, actions: render(context: context))
    }

    private func handleBackspace(context: InputContext) -> KeyResult {
        guard hasComposition else { return .passThrough }
        if phase != .composing {
            // 候補を選んでいる途中の Backspace は，読みの組み立てに戻るだけ
            phase = .composing
            return KeyResult(handled: true, actions: render(context: context))
        }
        if let undo = undoingCompletion, undo.completed == composition {
            // 予測で読みを補った直後は，補う前の読みに戻す(予測を確定した直後の取り消しと同じ)．戻した予測は，同じ読みのあいだは出し直さない
            composition = undo.typed
            acceptedPrediction = nil
            declinedPrediction = (undo.typed.conversionReading, undo.text)
            readingCorrector.didEdit(composition)
            updateCorrection()
            return KeyResult(handled: true, actions: render(context: context))
        }
        // 開き括弧を消すときは，組の閉じ括弧も消す
        let closer = composition.pending.isEmpty ? composition.kana.last.flatMap(SymbolTable.closingBracket(for:)) : nil
        composition.deleteBackward()
        if let closer, closer == pendingClosers.first { pendingClosers.removeFirst() }
        if composition.isEmpty {
            // 外側の括弧の閉じ括弧は，読みが無くなっても置いたままにする
            keepsClosers = true
            defer { keepsClosers = false }
            return KeyResult(handled: true, actions: reset())
        }
        // Shift で始めた英字を消し切ったら，英字の続きを終える(続けて打つキーはローマ字にする)
        if alphabetRun, !(composition.conversionReading.last.map { $0.isASCII && $0.isLetter } ?? false) { alphabetRun = false }
        forcedBoundaries.removeAll { $0 >= composition.kana.count }
        readingCorrector.didEdit(composition)
        updateCorrection(waits: false, afterDeletion: true)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// holdsReading なら，読みに戻したあと読みを変えるまで読みのまま見せる(全文を読みに戻す)
    private func handleEscape(context: InputContext, holdsReading: Bool = false) -> KeyResult {
        guard hasComposition else {
            // Vim のノーマルモードに戻る Escape で英数にする(設定)．Escape そのものはアプリに渡す
            guard settings.current.escapeSwitchesToDirect else { return .passThrough }
            return switchToDirectPassingEscape(actions: [])
        }
        if let original = reconverting {
            // 再変換をやめたら，選んでいた元の文字に戻す
            return KeyResult(handled: true, actions: reset() + [.commit(original)])
        }
        if phase == .composing, rereading.dismiss(reading: composition.conversionReading) {
            // 読み直しで示した別の候補を片付け，入れ替えた表記を元に戻す．読みは消さない(もう一度 Esc で今までどおりに動く)
            return KeyResult(handled: true, actions: renderRereading(context: context))
        }
        let wasConverting = phase != .composing
        if wasConverting, let english = convertedFromEnglish, let handler = styleHandlers[settings.current.inputStyle] as? EnglishInput {
            // 英字入力の Tab で開いた分岐図は，Esc で英字に戻す
            _ = reset()
            handler.restore(english)
            return KeyResult(handled: true, actions: handler.render())
        }
        phase = .composing
        let reverted = readingCorrector.revert(&composition)
        if holdsReading { heldReading = composition }
        if reverted {
            // 打ち間違いを直していたら，打ったままの読みに戻す．わざとそう打った語句かは，そのまま確定したときに決める(rejectedPhraseToRemember)
            usage?.record(.readingCorrectionUndone)
            return KeyResult(handled: true, actions: render(context: context))
        }
        if !wasConverting, let typed = typedWithoutEnglishWords() {
            // 英単語にした語があれば，読みを消さずに，打ったキーをローマ字として読んだ読みに戻す(R-02，Q-01)．
            // 補正中の語も，読みの中に確定させた語も同じに戻す．この読みのあいだは英単語にし直さない．もう一度 Esc で読みを消す
            declinedSpellings = shownEnglishSpellings()
            let shownWords = shownEnglishWords()
            composition = typed
            corrector.suspend()
            typedBeforeEnglishWord = nil
            readingCorrector.forgetReview()
            usage?.record(.englishCorrectionUndone)
            // 戻した読みは，打鍵が止まったときの表示で見せる．すぐ Enter を押しても，見えているとおりに確定する
            isSettled = true
            // 戻した読み(「pyてょn」)を変換すると，また同じ英単語になることがある．そのときは読みのまま見せる
            let converted = currentCandidate().text.lowercased()
            if shownWords.contains(where: converted.contains) { declinedReading = composition }
            return KeyResult(handled: true, actions: render(context: context))
        }
        if !wasConverting, corrector.dismiss() {
            // 打ったキーと読みが対応しない読み(Backspace のあと)は打ち直せないので，補正中の語だけを打ったままに戻す
            usage?.record(.englishCorrectionUndone)
            isSettled = true
            return KeyResult(handled: true, actions: render(context: context))
        }
        if wasConverting || readingCorrector.dismissSuggestion(for: composition) {
            return KeyResult(handled: true, actions: render(context: context))
        }
        return KeyResult(handled: true, actions: reset())
    }

    /// 英単語にした語を，打ったキーをローマ字として読んだ読みに戻したもの．英単語にした語が無いか，打ったキーと読みが対応していなければ nil．
    /// 大文字・数字・記号は，打ったときに入れた文字のまま残す(「iPhone」→ いPほね，「今日は、pythonを」→「今日は、pyてょnを」)
    private func typedWithoutEnglishWords() -> Composition? {
        guard !corrector.isSuspended, corrector.active != nil || composition.frozenReadingEnd > 0 else { return nil }
        return composition.replayedWithoutEnglishWords()
    }

    /// 番号キーで候補を選ぶ．候補を選んでいるときだけ使う
    /// 一覧の候補を番号で選ぶ．番号は perPage 件ずつに分けた，選んでいる候補のまとまり(ページか，表なら列)の中の順番
    private func selectByNumber(_ number: Int, perPage: Int) -> Bool {
        guard case .selecting(var selection) = phase, case .candidate(let index) = selection.focus else { return false }
        let target = index / perPage * perPage + number - 1
        guard target < selection.candidates.count else { return false }
        selection.focus = .candidate(target)
        phase = .selecting(selection)
        return true
    }

    // MARK: - 確定

    /// 今確定したら text になるか．打っているあいだは，まだ出していないライブ変換の結果で確定するので，見えている文字と違うことがある
    private func commits(_ text: String) -> Bool {
        guard displayedText == text else { return false }
        guard case .composing = phase else { return true }
        return currentCandidate().text == text
    }

    /// 組み立て中の文字を，今の表示のとおりに確定する
    private func commitAll() -> [ClientAction] {
        // その場で打ち直していれば，打ち直した読みに替えて変換してから確定する
        if inlineEdit != nil, !finishInlineEdit() { return reset() }
        // EN 入力の英字と読みが両方あれば(入力方式を途中で変えたとき)，打った順に英字から確定する
        let styleActions = composingStyles.flatMap { $0.commit() }.map { action -> ClientAction in
            if case .commit(let text) = action { .commit(spaced([.init(text)])) } else { action }
        }
        guard !composition.isEmpty else { return styleActions + commitLoneClosers() }
        // 打鍵が止まる前に Enter を押しても，止まったときと同じ読みで確定する
        if phase == .composing { adoptSingleNasalReading() }
        return styleActions + commitComposition()
    }

    /// 確定しても，置いてある閉じ括弧は置いたままにする(括弧の中で打ち続けるとき)．閉じ括弧を置いたままの確定は，直後に取り消せない
    /// (組み立て中の文字を入力先に置いたまま，前の文字を置き換えることになるため)
    private func commitKeepingClosers() -> [ClientAction] {
        keepsClosers = true
        defer { keepsClosers = false }
        let actions = commitAll()
        if !pendingClosers.isEmpty { undoableCommit = nil }
        return actions
    }

    /// 読みが無く，置いてある閉じ括弧だけが残っていれば，それを確定する
    private func commitLoneClosers() -> [ClientAction] {
        guard !pendingClosers.isEmpty, !keepsClosers else { return [] }
        let closers = pendingClosers
        pendingClosers = ""
        return [.commit(closers), .setMarkedText(.empty)]
    }

    /// 組み立て中の読みを，今の表示のとおりに確定する
    private func commitComposition() -> [ClientAction] {
        let rejected = rejectedPhraseToRemember()
        let spellings = spellingsToRemember()
        // すぐ次のキーで取り消せるよう，確定する前の状態を覚える(コマンドを動かしたときは取り消せない)
        var snapshot = commitSnapshot()
        undoableCommit = nil
        var actions = commitCompositionText(learned: &snapshot.learned)
        // 置いてある閉じ括弧は，確定した文字の後ろに付ける(入力位置は閉じ括弧の後ろになる)
        if !keepsClosers, !snapshot.closers.isEmpty, let last = actions.lastIndex(where: { if case .commit = $0 { true } else { false } }),
           case .commit(let text) = actions[last] {
            actions[last] = .commit(text + snapshot.closers)
        }
        let committed = actions.compactMap { action -> String? in
            if case .commit(let text) = action { text } else { nil }
        }.joined()
        for spelling in spellings where !committed.isEmpty {
            // 書き方の中の記号(Wi-Fi)は除いて比べる
            let isEnglish = committed.lowercased().filter(\.isLetter).contains(spelling.keys.lowercased())
            if isEnglish != spelling.isShownInEnglish { rejections?.recordSpelling(of: spelling.keys, as: isEnglish ? .english : .japanese) }
        }
        if !committed.isEmpty { undoableCommit = UndoableCommit(committed: committed, restore: .composition(snapshot)) }
        if !committed.isEmpty, let rejected, rejections?.recordRejected(phrase: rejected) == true {
            showsTransientNote = true
            actions.append(.showNote(PanelBuilder.correctionRememberedNote(rejected)))
        }
        return actions
    }

    /// 補正を Esc で戻し，そのまま確定しようとしている語句．設定(自動修正のキャンセルを学習)がオンなら，わざとそう打った語句として覚え，次から直さない．
    /// 戻したあとに消すか打ち直して，その語句が読みに残っていなければ，打ち間違いだったので覚えない
    private func rejectedPhraseToRemember() -> String? {
        guard settings.current.remembersRejectedCorrections, !isPrivateField, !learningSuspended, !settings.current.learningPaused,
              let phrase = readingCorrector.rejectedPhrase, composition.conversionReading.contains(phrase) else { return nil }
        return phrase
    }

    /// 英語にも日本語にも読める綴りを，どちらで見せていたか．確定した文字がもう一方なら，利用者が選び直したものとして覚える
    private struct ShownSpelling {
        /// 打った英字
        var keys: String
        var isShownInEnglish: Bool
    }

    /// 選び直した綴りを覚えるか
    private var remembersSpellings: Bool {
        rejections != nil && settings.current.remembersRejectedCorrections && !isPrivateField && !learningSuspended && !settings.current.learningPaused
    }

    /// 確定する前に，英単語として見せていた語と，英単語の候補を並べていた語を調べる．
    /// 選び直せるのは候補を開いたときと，Esc で打ったままに戻したときなので，そのまま Enter を押したときは調べない
    private func spellingsToRemember() -> [ShownSpelling] {
        guard remembersSpellings else { return [] }
        guard phase != .composing else { return declinedSpellings }
        let shown = shownEnglishSpellings()
        if !shown.isEmpty { return shown }
        if !declinedSpellings.isEmpty { return declinedSpellings }
        guard corrector.active == nil, !readingCorrector.isApplied, let english = corrector.englishAlternative(in: composition) else { return [] }
        return [ShownSpelling(keys: english.keys, isShownInEnglish: false)]
    }

    /// 読みの中で英単語にしている語のうち，日本語としても読めるもの
    private func shownEnglishSpellings() -> [ShownSpelling] {
        guard let raw = composition.rawKeys.map(Array.init) else { return [] }
        return composition.frozenWordKeyRanges.filter { $0.upperBound <= raw.count }.map { String(raw[$0]) }
            .filter { WordLanguageClassifier.reading(of: $0) != nil }
            .map { ShownSpelling(keys: $0, isShownInEnglish: true) }
    }

    /// 読みの中で英単語にしている語(小文字)．補正中の語と，綴りを直した語も入る
    private func shownEnglishWords() -> [String] {
        let raw = composition.rawKeys.map(Array.init) ?? []
        return (composition.frozenWordKeyRanges.filter { $0.upperBound <= raw.count }.map { String(raw[$0]) }
            + composition.correctedEnglishWords.map(\.word) + [corrector.active?.word].compactMap { $0 }).map { $0.lowercased() }
    }

    /// 文節・分岐図・字種・連想・打ち直しなど，読み全体から作り直す操作か
    private static func rebuildsWholeReading(_ command: KeymapCommand) -> Bool {
        switch command {
        case .nextSegment, .previousSegment, .firstSegment, .lastSegment, .nextUncertainSegment, .previousUncertainSegment,
             .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8,
             .extendSegment, .shrinkSegment, .extendSegmentToWord, .shrinkSegmentToWord, .splitSegment, .editSegment, .enterBranch, .associate,
             .toHiragana, .toKatakana, .toHalfwidthKatakana, .toFullwidthAlphanumeric, .toHalfwidthAlphanumeric, .switchKanaType,
             .segmentToHiragana, .segmentToKatakana, .segmentToHalfwidthKatakana, .commitFirstSegment, .reconvert:
            true
        default:
            false
        }
    }

    /// body の中の確定で，子音を打ちかけているあいだの候補(CandidateSelection.keepsPending)を選んでいれば，打ちかけを残す
    /// (Enter・番号キー・続けて打ったとき．モードを変えるなどで確定するときは，打ちかけも文字にして確定する)
    private func carryingPending<T>(_ body: () -> T) -> T {
        carriesPending = true
        defer { carriesPending = false }
        return body()
    }

    /// 組み立て中の読みを，今の表示のとおりに確定する．確定した語を学んだら learned を true にする
    private func commitCompositionText(learned: inout Bool) -> [ClientAction] {
        settleDeferredLookups()
        // 連想の一覧で選んでいる語は，元の変換の文節に入れてから確定する
        resolveAssociation()
        // 候補を求めていない文節は，学習に使うエンジンの候補にするため求めてから確定する
        fillPendingSegments()
        correctionRecorder?.beginCommit()
        if case .lattice(let lattice) = phase {
            // 読み全体で 1 つの文節にしたコマンドの候補を選んでいれば，文字を入れずにコマンドを動かす
            if lattice.segments.count == 1, let id = lattice.segments[0].selected.commandID {
                return commandActions(id: id)
            }
            // 読み直しのチップで入れ替えたまま確定した文節は，分岐図での選び直しと分けて記録する
            let cards = lattice.segments.filter { segment in
                rereading.replacements.contains { $0.start == segment.readingStart && $0.text == segment.selected.text }
            }.map { $0.readingStart..<($0.readingStart + $0.readingLength) }
            recordCorrections(shown: shownPieces(for: lattice), committed: Self.pieces(of: lattice), cards: cards)
            if teachEngine(lattice) { learned = true }
            // 選び直した文節は，確定したときに第 1 候補でないもので数える(触って元に戻したものは数えない)
            let changed = lattice.segments.filter { $0.choice != .candidate(0) }.count
            usage?.record(.committed(changedSegments: changed, viaConversion: true))
            return [.commit(spaced(lattice.segments.flatMap { Self.pieces(of: $0.selected) }))] + reset()
        }
        // 子音を打ちかけているあいだの候補を選んだときは，選んだ候補で打ちかけより前を確定し，打ちかけは残す
        var keptPending: String?
        // 一覧で第 1 候補でないものを選んだか(学習では，はっきり選んだものとして扱う)
        var choosesCandidate = false
        if case .selecting(let selection) = phase {
            if case .candidate(let index) = selection.focus, selection.candidates.indices.contains(index),
                let id = selection.candidates[index].commandID {
                return commandActions(id: id)
            }
            if selection.keepsPending, carriesPending, !composition.pending.isEmpty { keptPending = composition.pending }
            let changed = selection.focus == .candidate(0) ? 0 : 1
            usage?.record(.committed(changedSegments: changed, viaConversion: true))
            if let first = selection.candidates.first {
                recordCorrections(shown: AlignedConversion.pieces(of: first), committed: AlignedConversion.pieces(of: currentCandidate()))
            }
            choosesCandidate = selection.focus != .candidate(0)
        } else {
            freezeWordsReadAsRomaji()
            if let lattice = replacedLattice() {
                // 読み直しのチップで入れ替えた文節は，分岐図で選び直した文節と同じに学習と記録に渡す
                phase = .lattice(lattice)
                return commitCompositionText(learned: &learned)
            }
            usage?.record(.committed(changedSegments: 0, viaConversion: false))
            let pieces = AlignedConversion.pieces(of: currentCandidate())
            recordCorrections(shown: pieces, committed: pieces)
        }
        var actions: [ClientAction] = []
        var leavesPending = false
        var keptKana = ""
        while !composition.isEmpty {
            let candidate = currentCandidate()
            if candidate.isLearnable {
                if commitsByLeaving, choosesCandidate {
                    converter.didCommitWithoutLearning(candidate)
                } else if usesContextLearning, candidate.isFromEngine {
                    converter.didCommitWithoutLearning(candidate)
                    converter.learnPhrase([candidate], chosen: choosesCandidate)
                } else {
                    converter.didCommit(candidate)
                }
                learned = true
            }
            actions.append(.commit(spaced(Self.pieces(of: candidate))))
            // 打ちかけの子音を残す選び方では，選んだ候補までを確定して終える(読みの残りは打ちかけだけ)
            if keptPending != nil, candidate.readingCount <= composition.kana.count {
                leavesPending = true
                keptKana = String(composition.kana.dropFirst(candidate.readingCount))
                break
            }
            if candidate.readingCount >= composition.conversionReading.count {
                break
            }
            guard candidate.readingCount > 0 else {
                // 読みを減らさない候補では先へ進めない．残りの読みはそのまま確定して終える
                actions.append(.commit(spaced([.init(composition.displayReading)])))
                break
            }
            // 読みの先頭だけの候補を確定したときは，残りを続けて確定する
            composition.dropReadingPrefix(candidate.readingCount)
            phase = .composing
            corrector.reset()
        }
        guard let keptPending, leavesPending else { return actions + reset() }
        return actions + continueTyping(kana: keptKana, pending: keptPending)
    }

    /// 選んだ候補を確定したあと，打ちかけの子音(pending)と，候補の読みのあとに続くかな(促音など．kana)を新しい組み立て中の文字として残す．続けて母音を打てば続きのかなになる．
    /// 入力位置の前の文字列には，確定した文字が入っている(textBeforeCommit)
    private func continueTyping(kana: String, pending: String) -> [ClientAction] {
        var actions = reset()
        composition = newComposition()
        setLeftContext(textBeforeCommit)
        if !kana.isEmpty { composition.insertKana(kana) }
        for key in pending { composition.insertRomaji(key) }
        let marked = MarkedText([.init(composition.displayReading, style: .reading)])
        renderedMarkedText = marked
        actions.append(.setMarkedText(marked))
        return actions
    }

    /// 最初に見せた文と違う表記で確定した所を，直した変換として記録する(文脈学習．R-33)．打った内容を記録してよいときだけ(recordsInput)
    /// - Parameters:
    ///   - cards: 読み直しのチップで入れ替えた文節の，読みの中の範囲
    ///   - range: 確定した読みの範囲(先頭の文節だけを確定したとき)．nil なら全体
    private func recordCorrections(shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece], cards: [Range<Int>] = [],
                                   in range: Range<Int>? = nil) {
        guard recordsInput, !commitsByLeaving, !settings.current.learningPaused, let correctionRecorder else { return }
        let japanese = range == nil ? readingDeclinedEnglishAsKana(shown: shown, committed: committed, cards: cards) : nil
        let reading = japanese?.reading ?? composition.conversionReading
        let shown = japanese?.shown ?? shown, committed = japanese?.committed ?? committed, cards = japanese?.cards ?? cards
        let chosenEnglish = remembersSpellings && range == nil && phase != .composing
            ? spellingsToRemember().first { !$0.isShownInEnglish }?.keys.lowercased() : nil
        // AI が出した文節は語の区切りと固有名詞の種類を持たないので，違う所だけ辞書の語に切り直してから比べる(直した語だけを取り出すため)
        let refined = CorrectionRefinement.refined(shown: shown, committed: committed, reading: reading) { converter.alignedWords(of: $0, reading: $1) }
        // 退けた表記が，AI を使わない探索の答えにもあったか(探索の答え)，AI が作った表記か．AI の補正が戻された数を見るために残す．
        // 探索の答えは，Zenzai を使わない変換の語の並び(読みの文節の区切りを決めるのに求めるもの)で見る
        let search = refined.shown == refined.committed ? nil : AlignedConversion(pieces: converter.segmentationWords(for: reading).map {
            AlignedConversion.Piece(text: $0.text, readingCount: $0.readingCount)
        }, reading: reading)
        correctionRecorder.record(shown: refined.shown, committed: refined.committed, reading: reading, usesRecords: settings.current.contextLearning,
                                   leading: leadingText, typedBefore: compositionTypedBefore, afterUndo: reopenedCommit, cards: cards, in: range,
                                   rejectedBy: { change in
            guard let search else { return nil }
            return search.contains(text: change.rejected, reading: change.reading, within: change.range) ? .search : .ai
        }, unrefined: (shown, committed), skips: { change in
            // 英単語に選び直した語は，次から英単語として読む(spellingsToRemember)ので，日本語の読みの記録(せお: 瀬尾 → SEO)は残さない
            chosenEnglish.map { change.chosen.lowercased().filter(\.isLetter).contains($0) } ?? false
        })
        // 同じ種類の書き方の直しがそろったら，次に分岐図か一覧を出すときに設定の変更を提案する(提案だけで，設定は変えない)
        if correctionRecorder.madeChanges, settings.current.contextLearning {
            pendingStyleProposal = correctionRecorder.styleProposal(okurigana: settings.current.okuriganaStyle, numberWidth: settings.current.numberWidth)
        }
    }

    /// 英単語にしていた語を日本語に選び直して確定したとき(「SEOの話」→「瀬尾の話」)の，直した変換の記録に渡すもの．
    /// 選び直した綴りは次から日本語として読む(spellingsToRemember)ので，記録も，打ったキーをローマ字として読んだ読み(せお)で書く．
    /// 最初に見せた文の代わりに，その読みを変換した文(「セオの話」)と比べる．次に打つと，その文が出るため．
    /// 辞書だけの変換(segmentationWords)がもう選んだ表記を出すときは，見せていた英単語からの直しとして残す(文脈を見る変換では，ほかの表記が出ることがあるため)．
    /// 選び直した英単語が無いとき，綴りを覚えない設定のときは nil
    private func readingDeclinedEnglishAsKana(shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece], cards: [Range<Int>])
        -> (reading: String, shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece], cards: [Range<Int>])? {
        guard remembersSpellings else { return nil }
        var reading = Array(composition.conversionReading)
        var english = shown, pieces = committed, cards = cards
        var declined: [Range<Int>] = []
        /// 読みの range にかかる語を 1 つにまとめた並びと，その位置(英単語は 1 字ずつに分かれていることがある)
        func merging(_ range: Range<Int>, in pieces: [AlignedConversion.Piece]) -> (pieces: [AlignedConversion.Piece], index: Int)? {
            var start = 0
            let covering = pieces.indices.filter { index in
                defer { start += pieces[index].readingCount }
                return start < range.upperBound && range.lowerBound < start + pieces[index].readingCount
            }
            guard let first = covering.first, let last = covering.last else { return nil }
            guard first < last else { return (pieces, first) }
            let merged = AlignedConversion.Piece(text: pieces[first...last].map(\.text).joined(), readingCount: pieces[first...last].reduce(0) { $0 + $1.readingCount },
                                                 isNotation: pieces[first...last].allSatisfy(\.isNotation))
            return (Array(pieces[..<first]) + [merged] + pieces[(last + 1)...], first)
        }
        // 後ろから置き換えれば，前の語の位置は変わらない
        for word in composition.frozenWordsAsKana.reversed() {
            let spelling = String(reading[word.range]).lowercased()
            guard let chosen = merging(word.range, in: pieces), let first = merging(word.range, in: english),
                  !chosen.pieces[chosen.index].text.lowercased().filter(\.isLetter).contains(spelling) else { continue }
            let shift = word.reading.count - word.range.count
            (pieces, english) = (chosen.pieces, first.pieces)
            pieces[chosen.index].readingCount += shift
            english[first.index].readingCount += shift
            func moved(_ range: Range<Int>) -> Range<Int> {
                (range.lowerBound >= word.range.upperBound ? range.lowerBound + shift : range.lowerBound)
                    ..< (range.upperBound >= word.range.upperBound ? range.upperBound + shift : range.upperBound)
            }
            cards = cards.map(moved)
            declined = declined.map(moved) + [word.range.lowerBound..<(word.range.upperBound + shift)]
            reading.replaceSubrange(word.range, with: Array(word.reading))
        }
        guard !declined.isEmpty else { return nil }
        let text = String(reading)
        let words = converter.segmentationWords(for: text)
        let japanese = AlignedConversion.pieces(of: Candidate(text: words.map(\.text).joined(), readingCount: text.count, origin: .romajiReading, words: words))
        let changes = CorrectionDiff.changes(from: japanese, to: pieces, reading: text)
        let differs = declined.allSatisfy { word in changes.contains { $0.range.overlaps(word) } }
        return (text, differs ? japanese : english, pieces, cards)
    }

    /// 注目している文節の第 1 候補を，直した変換の記録から出しているか(文脈学習．R-33)
    private func isRecalled(_ lattice: SegmentLattice) -> Bool {
        let segment = lattice.focused
        guard let first = segment.candidates.first, first.isNotation else { return false }
        let pieces = lattice.segments.enumerated().flatMap { index, other in
            Self.pieces(of: index == lattice.focusedIndex ? first : other.selected, readingCount: other.readingLength)
        }
        return isRecalled(segment.readingStart..<(segment.readingStart + segment.readingLength), in: pieces)
    }

    /// 文の，読みの range に当たる所を，直した変換の記録から出しているか
    private func isRecalled(_ range: Range<Int>, in pieces: [AlignedConversion.Piece]) -> Bool {
        guard settings.current.contextLearning, !learningSuspended, let correctionRecorder else { return false }
        return correctionRecorder.recalls(in: range, of: pieces, reading: composition.conversionReading, leading: leadingText)
    }

    /// 文脈学習が初めて効いたときの案内．記録から出した表記が文にあり，まだ案内を出していないときだけ 1 回返し，出したことを覚える．
    /// 学習がオンであること・止め方・消し方を伝えるだけで，読みや表記は含めない
    private func learningFirstUseNote(for lattice: SegmentLattice) -> Note? {
        guard let correctionRecorder, correctionRecorder.needsLearningNotice, let last = lattice.segments.last,
              isRecalled(0..<(last.readingStart + last.readingLength), in: Self.pieces(of: lattice)) else { return nil }
        correctionRecorder.markLearningNoticeShown()
        return PanelBuilder.learningFirstUseNote(forgetKey: keyLabel(.forgetCandidate, in: .converting))
    }

    /// 設定の変更の提案を 1 回だけ案内する．出したことは種類ごとに覚え，設定をすでに変えていれば出さない
    private func styleProposalNote() -> Note? {
        guard let proposal = pendingStyleProposal, let correctionRecorder else { return nil }
        pendingStyleProposal = nil
        guard proposal.isNeeded(okurigana: settings.current.okuriganaStyle, numberWidth: settings.current.numberWidth) else { return nil }
        correctionRecorder.markProposalShown(proposal)
        return PanelBuilder.styleProposalNote(proposal)
    }

    /// 文脈学習を使っているか(設定がオンで，打った内容を記録してよいとき)
    private var usesContextLearning: Bool { settings.current.contextLearning && recordsInput && correctionRecorder != nil }

    /// 確定した分岐図を変換エンジンに学ばせる．学ばせるものがあれば true．
    ///
    /// 変換エンジンの学習は前後の語を見ず，覚えた語を辞書の語よりずっと選びやすくするので，1 回確定しただけで別の文の同じ読みまで変わる
    /// (「行けません」を覚えると「しなければいけません」が「行けません」になる)．文脈学習を使うあいだは，次のように分ける
    /// - 選び直した文節と，記録から出した文節: 違う場面で直しがそろうまで学ばせない(直した変換の記録が同じ場面を受け持つ)
    /// - 第 1 候補のままの文節: 1 つずつは学ばせない．入力の全体が第 1 候補のままなら，全体を 1 つの語句として学ばせる(予測と，同じ語句を
    ///   打ったときの変換に効く)．文の一部をまとまりで覚えると，長い文の中で 1 語として使われ，前後の語とのつながりで選べなくなる
    private func teachEngine(_ lattice: SegmentLattice) -> Bool {
        guard usesContextLearning else {
            let learnable = lattice.segments.filter { $0.selected.isLearnable && !(commitsByLeaving && $0.choice != .candidate(0)) }
            learnable.forEach { converter.didCommit($0.selected) }
            return !learnable.isEmpty
        }
        var teaches = false
        var isPlain = true
        for segment in lattice.segments {
            guard segment.selected.isFromEngine, !isCorrection(segment, in: lattice) else {
                isPlain = false
                guard segment.selected.isLearnable else { continue }
                teaches = true
                if !commitsByLeaving, !segment.selected.isFromEngine || isSettledCorrection(segment, in: lattice) {
                    converter.didCommit(segment.selected)
                } else {
                    converter.didCommitWithoutLearning(segment.selected)
                }
                continue
            }
            teaches = true
            converter.didCommitWithoutLearning(segment.selected)
        }
        if isPlain { converter.learnPhrase(lattice.segments.map(\.selected), chosen: false) }
        return teaches
    }

    /// 選び直した文節か，直した変換の記録から出した文節か
    private func isCorrection(_ segment: SegmentLattice.Segment, in lattice: SegmentLattice) -> Bool {
        segment.selected.text != segment.candidates.first?.text
            || isRecalled(segment.readingStart..<(segment.readingStart + segment.readingLength), in: Self.pieces(of: lattice))
    }

    /// 選び直した文節の直しが，違う場面でそろっているか．そろっていれば，変換エンジンにも語として学ばせる
    private func isSettledCorrection(_ segment: SegmentLattice.Segment, in lattice: SegmentLattice) -> Bool {
        correctionRecorder?.isSettled(in: segment.readingStart..<(segment.readingStart + segment.readingLength), of: Self.pieces(of: lattice),
                                      reading: composition.conversionReading) ?? false
    }

    /// 入力の前にある文字のうち，場面を比べるのに使う末尾
    private var leadingText: String { String((compositionLeftContext ?? "").suffix(DefaultSettings.correctionLeadingLength)) }

    /// 分岐図で選んでいる候補の並び
    private static func pieces(of lattice: SegmentLattice) -> [AlignedConversion.Piece] {
        lattice.segments.flatMap { pieces(of: $0.selected, readingCount: $0.readingLength) }
    }

    /// 文節の候補の語の並び．候補の読みの長さが文節と違えば，文節全体を 1 つにする
    private static func pieces(of candidate: Candidate, readingCount: Int) -> [AlignedConversion.Piece] {
        guard candidate.readingCount == readingCount else {
            return [AlignedConversion.Piece(text: candidate.text, readingCount: readingCount, isNotation: candidate.isNotation)]
        }
        return AlignedConversion.pieces(of: candidate)
    }

    /// 最初に見せた文節．区切りを変えていない文節は，その文節の第 1 候補を見せたものとみる(長さを変えた文節の後ろは自動で変換し直すことがあり，
    /// その違いは利用者の直しではない)
    private func shownPieces(for lattice: SegmentLattice) -> [AlignedConversion.Piece] {
        func first(_ segment: SegmentLattice.Segment) -> [AlignedConversion.Piece] {
            Self.pieces(of: segment.candidates.first ?? segment.selected, readingCount: segment.readingLength)
        }
        guard let shownLattice, shownLattice.segments.reduce(0, { $0 + $1.readingLength }) == composition.conversionReading.count else {
            return lattice.segments.flatMap(first)
        }
        return shownLattice.segments.flatMap { shown in
            first(lattice.segments.first { $0.readingStart == shown.readingStart && $0.readingLength == shown.readingLength } ?? shown)
        }
    }

    /// 確定する文字に，設定に従って日本語と英数字のあいだの空白を入れる．ターミナルでは入れない(コマンドの引数が分かれないように)．
    /// 打っているあいだと候補には見せず，確定するときだけ入れる(消す・変換し直す操作で，打っていない空白が残らないように)
    private func spaced(_ pieces: [AlphanumericSpacing.Piece]) -> String {
        let spacing = profile == .terminal ? .off : settings.current.alphanumericSpacing
        let text = spacing.spacing(pieces, after: textBeforeCommit)
        didInsert(text)
        return text
    }

    /// 文字を確定した．次に確定する文字の前にあるものとして覚える
    private func didInsert(_ text: String) {
        typedText = recordsInput ? String((typedText + text).suffix(DefaultSettings.correctionLeadingLength)) : ""
        textBeforeCommit = String((textBeforeCommit + text).suffix(DefaultSettings.maximumLeftContextLength))
    }

    /// 空白を入れてよい区切り．エンジンが語の並びを教えた候補は語ごとに分け，登録した語や字種の変換は 1 つの語とする
    private static func pieces(of candidate: Candidate) -> [AlphanumericSpacing.Piece] {
        if !candidate.words.isEmpty, candidate.words.map(\.text).joined() == candidate.text {
            return candidate.words.map { .init($0.text, isWord: true) }
        }
        let isWord = switch candidate.origin {
        case .userDictionary, .association, .symbol, .emoji, .variant, .asTyped, .command: true
        case .engine, .correction, .romajiReading, .otherReading, .sentencePart, .combined: false
        }
        return [.init(candidate.text, isWord: isWord)]
    }

    /// コマンドの候補を選んで確定した(R-22)．文字は入れず，読みを消してコマンドを動かす．
    /// 一覧を出してからコマンドを消したり使わない設定にしたりしていたら，コマンドは動かさず読みのまま確定する
    private func commandActions(id: String) -> [ClientAction] {
        let current = settings.current
        guard current.launcherCommands, let command = current.commands.first(where: { $0.id == id }), command.isEnabled, command.isValid else {
            let reading = composition.displayReading
            return reset() + [.commit(reading)]
        }
        usage?.record(.committed(changedSegments: 1, viaConversion: true))
        return reset() + [.runCommand(command)]
    }

    /// 分岐図を作るもの．上の枝で英字をかなにするときも，利用者が足したローマ字の綴りを使う．
    /// 続く語句の予測は入れない(変換とは別の操作なので，変換の候補に混ぜない)
    private var latticeBuilder: LatticeBuilder {
        _ = newComposition()
        var builder = LatticeBuilder(converter: converter, romajiTable: romajiTable.table)
        builder.exactWords = exactWords
        builder.shownSentence = sentenceKeptInConversion
        if settings.current.contextualSegmentCandidates { builder.contextRanker = SegmentContextRanker(converter: converter) }
        builder.scorer = rerankingScorer
        builder.emojiPlacement = settings.current.emojiPlacement
        // 英単語にした語にかかる文節には，打ったキーをローマ字として読んだ日本語の候補を足す(区切りを変えたあとも)
        let typed = composition
        builder.romajiReading = { typed.romajiReading(ofReading: $0) }
        return builder
    }

    /// 合議に使うもの．別のモデルを使わない設定でも，残りの点数を足して選べるなら使う
    private var activeFusing: (any CandidateFusing)? {
        settings.current.jinenModel == .off && fusing?.selectsWithoutOtherModel != true ? nil : fusing
    }

    /// Space で変換するとき，別のモデルとの合議を求めておく(ADR 0016 の案 2)．
    /// 合議が遅い環境では待たず，打鍵の合間に求め終えた結果だけを使う(求め終えていなければ Zenzai の結果だけで出す)
    private func prepareFusionForReading(_ reading: String) {
        guard let fusing = activeFusing, !reading.isEmpty, !fusing.hasFusion(for: reading), !fusing.prefersPrecomputedFusion else { return }
        fusing.prepareFusion(for: reading, keepingFirst: false)
    }

    private func prepareFusionForConversion() {
        guard let fusing = activeFusing else { return }
        let reading = composition.conversionReading
        guard !reading.isEmpty, !fusing.hasFusion(for: reading), !fusing.prefersPrecomputedFusion else { return }
        // 打鍵が止まったときの表示をこの読みで出したあとは，見えている文を Space で変えない(合議の結果は 2 番目から後ろにだけ使う)
        fusing.prepareFusion(for: reading, keepingFirst: settledLive?.reading == reading)
    }

    /// 候補を文脈で並べ替えるもの．設定でオフなら nil
    private var rerankingScorer: (any CandidateScoring)? {
        settings.current.candidateReranking ? scorer : nil
    }

    /// 一覧に出す，エンジンの文全体の候補．2 番目から後ろを文脈で並べ替え，Zenzai を使わない変換の候補(分岐図の文節の候補と同じ)も混ぜる．
    /// 並べ替えるのはエンジンの候補だけで，記号やユーザー辞書の語などの位置は変えない(CandidateReranking)．
    /// 採点が遅い環境では Space を待たせず，打鍵の合間に前もって求めた(continueScoring)点数があるときだけ並べ替える
    private func listCandidates(for reading: String) -> [Candidate] {
        let question = listScoring(for: reading)
        guard let scorer = rerankingScorer, !question.texts.isEmpty else { return question.candidates }
        guard let values = scorer.prefersPrecomputedScores ? scorer.cachedScores(of: question.texts, reading: reading, before: "", after: "")
            : scorer.scores(of: question.texts, reading: reading, before: "", after: "") else { return question.candidates }
        let table = Dictionary(zip(question.texts, values), uniquingKeysWith: { first, _ in first })
        return CandidateReranking.reranked(question.candidates, adding: question.additions, readingCount: reading.count, keeping: question.ranked) { table[$0] ?? nil }
            .placesRestored(from: question.candidates)
    }

    /// 一覧の候補と，並べ替えるのに採点する表記．並べ替えないときは表記が空
    private func listScoring(for reading: String) -> (candidates: [Candidate], additions: [Candidate], ranked: Set<String>, texts: [String]) {
        let candidates = converter.listCandidates(for: reading)
        guard rerankingScorer != nil, !candidates.isEmpty else { return (candidates, [], [], []) }
        let additions = converter.segmentCandidates(for: reading)
        // 合議が点数を足して並べた候補は，その順のまま先頭に置く(検証木の点数だけで並べ替えない)
        let ranked = Set(activeFusing?.fusionRanking(for: reading).map(\.text) ?? [])
        return (candidates, additions, ranked,
                CandidateReranking.textsToScore(candidates, adding: additions, readingCount: reading.count, keeping: ranked))
    }

    /// 空の読み．設定で選んだローマ字の表(標準か AZIK の表に利用者が足した綴りを重ねたものか，カスタムの表)を使う
    private func newComposition() -> Composition {
        let current = settings.current
        // 使っていない側の一覧は比べない(標準を選んでいるあいだ，カスタムの表の行は読みに関わらない)
        let rows = current.romajiTable == .custom ? current.romajiTableRows : []
        if current.romajiTable != romajiTable.choice || rows != romajiTable.rows || current.customRomaji != romajiTable.rules {
            romajiTable = (current.romajiTable, rows, current.customRomaji,
                           RomajiTable.selected(current.romajiTable, rows: rows, additions: current.customRomaji))
        }
        let symbolRules = current.symbolRules
        if symbolRules != symbolSequences.rules { symbolSequences = (symbolRules, SymbolSequenceSet(rules: symbolRules)) }
        return Composition(table: romajiTable.table, symbolSequences: symbolSequences.set)
    }

    /// 英字入力で打った英字を日本語の読みにするときの，空の読み．英字入力は打った英字を標準の綴りで読んで日本語かを見分ける
    /// (WordLanguageClassifier)ので，カスタムの表を使っているときも，読みにするときは標準の表で読む．見分けた読みと変換する読みをそろえるため
    private func newCompositionForEnglishInput() -> Composition {
        let composition = newComposition()
        guard composition.usesCustomRomajiTable else { return composition }
        return Composition(table: RomajiTable.standard(adding: settings.current.customRomaji), symbolSequences: symbolSequences.set)
    }

    private func reset() -> [ClientAction] {
        conversionHistory.clear()
        scoringLattice = nil
        expandedCandidates = false
        typedShortcode = nil
        typedAddress = nil
        heldReading = nil
        if !keepsClosers { pendingClosers = "" }
        convertedFromEnglish = nil
        typedBeforeEnglishWord = nil
        declinedSpellings = []
        declinedReading = nil
        reconverting = nil
        otherReadings = []
        forcedBoundaries = []
        splitMode = false
        inlineEdit = nil
        reordered = nil
        shownScoring = nil
        readingCaret = nil
        settledLive = nil
        lastLive = nil
        sentenceKeptInConversion = nil
        typedLiteral = nil
        typedCodeReading = nil
        lastPrefix = nil
        lastPieces = nil
        correctionPending = false
        lexicon.forget()
        resizePreviews = [:]
        suggestionPredictions = nil
        shownSuggestionPanel = nil
        suggestionMemo = nil
        declinedPrediction = nil
        acceptedPrediction = nil
        completedPrediction = nil
        let hidePrediction = predictionUpdate(to: nil)
        composition = newComposition()
        readingCorrector.reset()
        alphabetRun = false
        phase = .composing
        corrector.reset()
        converter.endComposition()
        learningSuspended = false
        reopenedCommit = false
        shownLattice = nil
        listWarmedSegments = []
        listSubstitutionPending = nil
        listContextReading = nil
        pendingRestResegmentation = nil
        rereading = RereadingState()
        showsRereadingChip = false
        return [.setMarkedText(.empty), .hideCandidates] + hidePrediction
    }

    /// 今の表示で確定するとしたら何になるか
    private func currentCandidate() -> Candidate { candidate(in: phase) }

    /// phase の表示で確定するとしたら何になるか
    private func candidate(in phase: Phase) -> Candidate {
        let whole = composition.conversionReading.count
        switch phase {
        case .association(let list, let origin):
            return candidate(in: applying(list, to: origin))
        case .selecting(let selection):
            switch selection.focus {
            case .candidate(let index) where selection.candidates.indices.contains(index):
                return selection.candidates[index]
            case .candidate:
                break
            case .variant(let variant):
                if let text = variant.apply(to: composition) {
                    return Candidate(text: selection.letterCase.apply(to: text), readingCount: whole, origin: .variant(variant))
                }
            }
        case .lattice(let lattice):
            return Candidate(text: lattice.text, readingCount: whole, origin: .combined)
        case .composing:
            if let heldReading, heldReading == composition {
                // 全文を読みに戻したあとは，見せている読みのまま確定する
                return Candidate(text: composition.displayReading, readingCount: whole, origin: .variant(.hiragana))
            }
            if let declinedReading, declinedReading == composition {
                return Candidate(text: declinedText, readingCount: whole, origin: .variant(.hiragana))
            }
            // 予測で補った読みは，読みを変えるまで予測の語句で確定する
            if let accepted = acceptedPrediction, accepted.composition == composition { return accepted.candidate }
            if let correction = corrector.active {
                let following = corrector.followingReading(in: composition).conversionReading
                let reading = String(composition.kana.prefix(correction.kanaStart))
                let prefix = lastPrefix.flatMap { $0.reading == reading ? $0.text : nil } ?? livePrefix(upTo: correction.kanaStart)
                return Candidate(text: prefix + correction.word + following, readingCount: whole, origin: .correction)
            }
            if !forcedBoundaries.isEmpty, !readingCorrector.isApplied, let pieces = lastPieces, pieces.reading == composition.conversionReading,
               pieces.boundaries == forcedBoundaries {
                return Candidate(text: pieces.text, readingCount: whole, origin: .combined)
            }
            // 変換して見せた所は，1 字も変えずに確定する．Enter は区切りなので，かなのまま見せていた語だけを変換する．
            // ただしエディタとターミナルで英数字を打っている途中なら，見せているとおり読みのまま確定する(R-06)
            if settings.current.liveConverts(readingLength: liveReadingLength), !(codeRestraintApplies && readingEndsWithAlphanumeric) {
                if composition.isSettled {
                    if let shown = candidateKeepingShown(reading: composition.conversionReading) { return shown }
                } else if !codeRestraintApplies || displayedText != composition.displayReading, let live = bestWholeCandidate(for: composition.kana) {
                    // 打ちかけの子音(「きょうはk」の k)はかなにならないので，かなになった部分だけを変換して見せている文に付ける．
                    // エディタとターミナルで打鍵が止まる前なら，表示と同じく読みのまま確定する(R-06)
                    let shown = lastLive.flatMap { $0.reading == composition.kana ? $0.shown : nil } ?? live.text
                    return Candidate(text: shown + composition.pending, readingCount: whole, origin: .combined)
                }
            }
            // かなのまま見せている読み(ライブ変換しない長さの読み)は，見えているとおりに確定する．
            // 末尾の打ちかけの「n」を「ん」にしない(「ん」は nn で打つ)
            return Candidate(text: composition.displayReading, readingCount: whole, origin: .variant(.hiragana))
        }
        return Candidate(text: composition.conversionReading, readingCount: whole, origin: .variant(.hiragana))
    }

    // MARK: - 候補

    private func liveCandidate() -> Candidate? {
        bestWholeCandidate(for: composition.conversionReading)
    }

    /// 確定する文．ライブ変換で変換して見せた所はそのまま残し，まだかなで見せている所だけを変換する．
    /// 打っているあいだの表示は速い変換で出し，止まったあとの変換(Zenzai)はそのあとで求めるので，止まる前に確定すると
    /// 止まったあとの変換の文は見えている文と違うことがある(生かしたい と 活かしたい)．利用者は見えている文を確定したつもりなので，それを変えない
    private func candidateKeepingShown(reading: String) -> Candidate? {
        let result = keepingShownCandidate(reading: reading)
        if ZenzaiTrace.isEnabled { ZenzaiTrace.note("commit \(reading.count) \(result?.text ?? "-")") }
        return result
    }

    private func keepingShownCandidate(reading: String) -> Candidate? {
        let settled = settledLive.map { ShownSentence(candidate: $0.candidate, shown: $0.candidate.text, reading: $0.reading) }
        guard let shown = [lastLive, settled].compactMap({ $0 }).first(where: { reading.hasPrefix($0.reading) }), !shown.converted.isEmpty else {
            return liveCandidate().map { applyingReplacements(to: $0, reading: reading) }
        }
        // 全部を変換して見せていれば，その文を確定する．止まったあとの変換は待たない
        if shown.reading == reading, shown.convertedCount == reading.count, let candidate = shown.candidate { return candidate }
        let live = liveCandidate().map { applyingReplacements(to: $0, reading: reading) }
        if let live, live.text.hasPrefix(shown.converted) { return live }
        // かなで見せている所を含む，見せた文のもとの候補
        if shown.reading == reading, let candidate = shown.candidate { return candidate }
        // 見せた文のあとに打った分がある．見せた所の終わりが語の途中なら(「船えn」の 船．せんえん は 千円 の 1 語)，残すと意味の無い文になるので，
        // 打ちかけの最後の語だけを変換し直し，その前は見せたまま残す
        let kept = wordsKept(of: shown, in: reading)
        // ローマ字が残っていなければ，語の途中でも見えているとおりに確定する(分からな + い)．残っていれば(船えn)，見えているとおりには確定できない
        if kept.count < shown.convertedCount, composition.pending.isEmpty {
            return Candidate(text: shown.converted + reading.dropFirst(shown.convertedCount), readingCount: reading.count, origin: .combined)
        }
        guard kept.count > 0 else { return live }
        let rest = String(reading.dropFirst(kept.count))
        let tail = live.flatMap { CandidateSpan.text(of: $0, in: kept.count..<reading.count, reading: reading) } ?? bestWholeCandidate(for: rest)?.text ?? rest
        return Candidate(text: kept.text + tail, readingCount: reading.count, origin: .combined)
    }

    /// 変換して見せた所のうち，読み全体の語の切れ目で終わる所までの字と，その読みの長さ．語の切れ目は Zenzai を使わない変換で見る
    private func wordsKept(of shown: ShownSentence, in reading: String) -> (text: String, count: Int) {
        var ends: [Int] = []
        for word in converter.segmentationWords(for: reading) { ends.append((ends.last ?? 0) + word.readingCount) }
        // 語の並びが読みを覆わなければ切れ目が分からないので，見せた所をすべて残す
        guard ends.last == reading.count else { return (shown.converted, shown.convertedCount) }
        guard let end = ends.last(where: { $0 <= shown.convertedCount }) else { return ("", 0) }
        if end == shown.convertedCount { return (shown.converted, end) }
        // 見せた字の終わりがかなのままなら，その分だけ落とす
        let kana = String(Array(reading)[end..<shown.convertedCount])
        if shown.converted.hasSuffix(kana) { return (String(shown.converted.dropLast(kana.count)), end) }
        if let candidate = shown.candidate, let text = CandidateSpan.text(of: candidate, in: 0..<end, reading: shown.reading), shown.converted.hasPrefix(text) {
            return (text, end)
        }
        // 切れ目までの字を切り出せなければ，見せた所をすべて残す
        return (shown.converted, shown.convertedCount)
    }

    /// 読み全体に対応する候補のうち，いちばんよいもの．ライブ変換で見せる文字はすべてここから取る
    private func bestWholeCandidate(for reading: String) -> Candidate? {
        guard !reading.isEmpty else { return nil }
        return converter.candidates(for: reading).first { $0.readingCount == reading.count }
    }

    private func makeSelection(focus: CandidateSelection.Focus) -> CandidateSelection {
        var candidates: [Candidate] = []
        var annotations: [String?] = []
        let whole = composition.conversionReading.count
        if let correction = corrector.active {
            let prefix = livePrefix(upTo: correction.kanaStart)
            let typed = String(composition.displayReading.dropFirst(correction.kanaStart))
            let following = corrector.followingReading(in: composition).conversionReading
            candidates += [
                Candidate(text: prefix + correction.word + following, readingCount: whole, origin: .correction),
                Candidate(text: prefix + typed, readingCount: whole, origin: .asTyped),
            ]
            annotations += [nil, PanelBuilder.asTypedNote]
        }
        var listed = listCandidates(for: composition.conversionReading)
        let ordered = listed
        // 文節を 1 か所だけ替えた文を，エンジンの文全体の候補と交互に並べる(一覧では文節を選び直せないため)
        if settings.current.listSegmentAlternatives, corrector.active == nil, !readingCorrector.isApplied {
            var builder = listLatticeBuilder
            // 替えた文に使う文節は採点しない(文節ごとに推論すると Space が遅くなる．文全体の候補は上で採点した)
            builder.scorer = nil
            let reading = composition.conversionReading
            // 前後の語を含めた変換は，一覧を出したあと打鍵の合間に求め(followUps)，求め終えていれば並べ替えに使う．
            // 求めていなければ，求めてある文全体の候補だけで並べ替える．打鍵が止まったあいだには求めない(1 歩が長くなる．CI のマシンで 0.056 秒)
            builder.contextRanker?.usesNeighborConversion = listContextReading == reading
            // 文節の候補も，打鍵が止まったあいだに求め終えた文節の分だけをすぐに使う．残りの文節は打鍵の合間に求めて足す(followUps)．
            // Space のときにすべての文節を変換すると，長い文を止まらずに打って Space を押したときに遅くなる(CI のマシンで 0.32 秒)
            var lattice = builder.filled(builder.quickBuild(reading: reading), reading: reading) { listWarmedSegments.contains($0) }
            let needsContext = builder.contextRanker != nil && listContextReading != reading
            listSubstitutionPending = lattice.segments.contains(where: \.isPending) || needsContext ? reading : nil
            // 替えた文に使う文節の候補を，迷う文節から順に前後の文脈で並べ替える(一覧の 1 ページに出る分だけ)
            let order = lattice.segments.indices.sorted { (lattice.segments[$0].confidenceGap, $0) < (lattice.segments[$1].confidenceGap, $1) }
            for index in order.prefix(DefaultSettings.listContextRankedSegments) {
                lattice.segments[index] = builder.rankedByContext(lattice.segments[index], reading: composition.conversionReading,
                                                                  context: LatticeBuilder.context(in: lattice, at: index))
            }
            // 文節を替えた文は，ほかの文節の崩れた書き方(すね毛スった)も引き継ぐので，崩れた候補を除き直す(BrokenSpellings)
            // 合議が点数を足して並べた候補は，上位の決めた数まで続けて出し，替えた文はそのあとから挟む
            let ranked = Set(activeFusing?.fusionRanking(for: reading).map(\.text) ?? [])
            let leading = min(DefaultSettings.listRankedLeadCount, listed.prefix { ranked.contains($0.text) }.count)
            listed = BrokenSpellings.cleaned(SegmentSubstitution.interleave(
                listed, with: SegmentSubstitution.sentences(from: lattice, perSegment: DefaultSettings.listSubstitutionsPerSegment), leading: leading))
        }
        if corrector.active == nil, !rereading.replacements.isEmpty, let live = liveCandidate() {
            // 読み直しのチップで入れ替えた文を先頭に置く(見えている文と一覧の 1 番目をそろえる)
            let replaced = applyingReplacements(to: live, reading: composition.conversionReading)
            if replaced.text != live.text {
                candidates.append(listed.first { $0.text == replaced.text } ?? replaced)
                annotations.append(nil)
            }
        }
        listed = exactWords?.placed(listed, reading: composition.conversionReading, isWholeInput: true) ?? listed
        if let kept = sentenceKeptInConversion, kept.reading == composition.conversionReading, listed.first?.text != kept.candidate.text {
            listed = [listed.first { $0.text == kept.candidate.text } ?? kept.candidate] + listed.filter { $0.text != kept.candidate.text }
        }
        // 登録した語とコマンドは，見えていた文を先頭に置いたあとも，決まった位置に出す
        listed = listed.placesRestored(from: ordered)
        for candidate in listed where !candidates.contains(where: { $0.text == candidate.text }) {
            candidates.append(candidate)
            annotations.append(nil)
        }
        if candidates.isEmpty {
            candidates.append(Candidate(text: composition.conversionReading, readingCount: whole, origin: .variant(.hiragana)))
            annotations.append(nil)
        }
        // 打ち間違いを直したときも，打ったままの読みの候補を並べる．上位は直した第 1 候補のすぐ後ろに，残りは末尾に置く．
        // 直すかどうかは利用者が選ぶので，直した読みの候補だけに絞らない
        let typedAlternatives = typedReadingAlternatives(readingCount: whole, listing: true)
        for (offset, candidate) in typedAlternatives.enumerated() where !candidates.contains(where: { $0.text == candidate.text }) {
            let index = offset < DefaultSettings.typedAlternativeCount ? min(1 + offset, candidates.count) : candidates.count
            candidates.insert(candidate, at: index)
            annotations.insert(PanelBuilder.asTypedNote, at: index)
        }
        // 再変換の別の読みの文も並べる．読みごとの上位は第 1 候補のすぐ後ろに，残りは末尾に置く
        var front = 1
        for other in otherReadings {
            let added = converter.listCandidates(for: other)
                .filter { candidate in candidate.readingCount == other.count && candidate.commandID == nil && candidate.origin != .emoji
                    && !candidates.contains { $0.text == candidate.text } }
                .map { Candidate(text: $0.text, readingCount: whole, origin: .otherReading) }
            let top = LatticeBuilder.otherReadingLeads(added)
            candidates.insert(contentsOf: top, at: min(front, candidates.count))
            annotations.insert(contentsOf: top.map { _ in nil }, at: min(front, annotations.count))
            front += top.count
            let rest = added.filter { candidate in !top.contains { $0.text == candidate.text } }
            candidates += rest
            annotations += rest.map { _ in nil }
        }
        // 「nn」のあとの母音を な行に読み替えた読み(konnichiha → こんにちは)の文を，2 番目に「修正」の印を付けて並べる．
        // 分岐図では該当の文節に入れる(initialLattice)．一覧でも選べるようにする．1 番目は打ったとおりの読みのまま
        if corrector.active == nil, !readingCorrector.isApplied,
           let reread = readingCorrector.nasalAlternative(for: composition, makeComposition: newComposition),
           let text = bestWholeCandidate(for: reread.conversionReading)?.text, !candidates.contains(where: { $0.text == text }) {
            let index = min(1, candidates.count)
            candidates.insert(Candidate(text: text, readingCount: whole, origin: .correction), at: index)
            annotations.insert(PanelBuilder.correctedNote, at: index)
        }
        // 読み全体が英語にも日本語にも読める語(「home」→ ほめ)を日本語として変換したときも，打ったままの英単語を選べるようにする．
        // 第 1 候補は変えず，日本語の上位の候補のあとに置く
        // 読みの頭が英単語で助詞が続くとき(「time」+「で」→ ちめで)も，英単語にした文(timeで)を並べる．
        // 日本語か英語かを決めつけない．日本語の語らしくない読みなら 2 番目，日本語として読める語なら 3 番目に置く
        // 打ち間違いを直した読み(「image」→ まげ)ではなく，打ったままの読みから探す(「mageを」ではなく「imageを」)
        if corrector.active == nil,
           let english = corrector.englishAlternative(in: readingCorrector.isApplied ? readingCorrector.typedComposition(from: composition) ?? composition : composition) {
            let following = english.following.isEmpty ? "" : (bestWholeCandidate(for: english.following)?.text ?? english.following)
            let prefix = english.prefix.isEmpty ? "" : (bestWholeCandidate(for: english.prefix)?.text ?? english.prefix)
            let text = prefix + english.word + following
            if !candidates.contains(where: { $0.text == text }) {
                let index = min(english.offset, candidates.count)
                candidates.insert(Candidate(text: text, readingCount: whole, origin: .asTyped), at: index)
                annotations.insert(nil, at: index)
            }
        }
        // 英単語にした語(「demo」)を，打ったキーをローマ字として読んだかな(でも)でも変換して後ろに並べる．
        // 前の語から英語と見分けても，日本語のつもりで打ったときに選び直せるようにするため
        // 日本語として読める読み(「metやくちゃ」→ めちゃくちゃ)なら，上位は第 1 候補のすぐ後ろに置く(英単語の取り違えから戻しやすくする)
        if let romaji = composition.conversionReadingWithFrozenWordsAsKana {
            let front = romajiReadingReadsAsJapanese(romaji) ? DefaultSettings.typedAlternativeCount : 0
            var added = 0
            for candidate in converter.listCandidates(for: romaji)
            where candidate.readingCount == romaji.count && candidate.commandID == nil && !candidates.contains(where: { $0.text == candidate.text }) {
                let index = added < front ? min(1 + added, candidates.count) : candidates.count
                candidates.insert(Candidate(text: candidate.text, readingCount: whole, origin: .romajiReading), at: index)
                annotations.insert(nil, at: index)
                added += 1
            }
        }
        // 文節を替えた文や打ったままの読みの候補を間に入れたので，絵文字を置き場所に置き直す
        if let placement = settings.current.emojiPlacement {
            let placed = placement.placed(Array(zip(candidates, annotations))) { $0.0.origin == .emoji }
            candidates = placed.map(\.0)
            annotations = placed.map(\.1)
        }
        return CandidateSelection(candidates: candidates, annotations: annotations, focus: focus)
    }

    /// もう見せている一覧(shown)に，あとから求めた一覧(next)の候補を足す．
    /// 見せた候補の順と番号は変えない: 並びを見て番号キーを押すあいだに入れ替わると，違う候補を確定してしまうため．
    /// まだ何もしていなければ見えている 1 ページ目だけを，何かしたあとは(先のページを見ていることがあるので)すべてを動かさない
    private func extending(_ shown: CandidateSelection, with next: CandidateSelection) -> CandidateSelection {
        let kept = listUntouched ? min(listPerPage, shown.candidates.count) : shown.candidates.count
        var result = shown
        result.candidates = Array(shown.candidates.prefix(kept))
        result.annotations = Array(shown.annotations.prefix(kept))
        let texts = Set(result.candidates.map(\.text))
        for (candidate, annotation) in zip(next.candidates, next.annotations) where !texts.contains(candidate.text) {
            result.candidates.append(candidate)
            result.annotations.append(annotation)
        }
        return result
    }

    /// 英単語にした語をローマ字として読んだ読み(romaji)の，今の読みと違う部分が日本語として読めるか
    private func romajiReadingReadsAsJapanese(_ romaji: String) -> Bool {
        let reading = composition.conversionReading
        guard let changed = CorrectedSpan.changedRange(from: romaji, to: reading) else { return false }
        let end = changed.upperBound + romaji.count - reading.count
        guard changed.lowerBound < end, end <= romaji.count else { return false }
        return latticeBuilder.readsAsJapanese(String(Array(romaji)[changed.lowerBound..<end]))
    }

    /// 打っているあいだにウィンドウを出す設定か(display は入力中の候補の設定)
    private func shows(_ display: SuggestionDisplay) -> Bool {
        display == .always || (display == .whenLiveConversionOff && !settings.current.liveConversion)
    }

    /// 打っているあいだに，読みを変換した候補のウィンドウを出す設定か
    private var showsSuggestions: Bool { shows(settings.current.suggestionDisplay) }

    /// 打っているあいだに，続く語句の予測のウィンドウを出す設定か．打鍵が止まってから出す設定では，設定の時間止まったあとだけ
    private var showsPredictions: Bool {
        switch settings.current.predictionDisplay {
        case .off: false
        case .whenLiveConversionOff: !settings.current.liveConversion
        case .always: true
        case .afterPause: predictionPauseElapsed
        }
    }

    /// 打ち間違いを直しているときの，打ったままの読み全体の候補(readingCount は今の読みの文字数にそろえる)．直していなければ空．
    /// listing なら一覧と同じ候補(記号や絵文字などを足したもの)を使う
    private func typedReadingAlternatives(readingCount: Int, listing: Bool) -> [Candidate] {
        guard readingCorrector.isApplied, let typed = readingCorrector.typedComposition(from: composition) else { return [] }
        let reading = typed.conversionReading
        guard reading != composition.conversionReading else { return [] }
        // 打ったままの読みの絵文字は入れない(絵文字は今の読みのものを置き場所に置く)
        return (listing ? converter.listCandidates(for: reading) : converter.candidates(for: reading))
            .filter { $0.readingCount == reading.count && $0.commandID == nil && $0.origin != .emoji }
            .map { Candidate(text: $0.text, readingCount: readingCount, origin: .asTyped) }
    }

    /// 読みが，打っているあいだのウィンドウを出すのに足りる長さか
    private var readingIsLongEnough: Bool { composition.conversionReading.count >= DefaultSettings.minimumSuggestionReading }

    /// 打ちかけのローマ字(「ky」)が無いか．あるあいだは候補も予測も求めない(かなになってから求める)
    private var readingIsSettled: Bool { composition.isSettled }

    /// 入力中の候補を求める読み．子音を打ちかけているあいだ(「えぴ」+「s」)は，打ちかけより前の，かなになった読み(「えぴ」)．
    /// そのあいだの候補は打ちかけを含まない読みに対するもので，選ぶと打ちかけを残して前の部分だけを選ぶ(CandidateSelection.keepsPending)
    private var suggestionReading: String { Self.liveReading(of: composition) }

    /// 今の読みで候補を求めるか．打っているあいだに候補のウィンドウを出す設定で，読みが出すのに足りる長さのとき(打ちかけの子音は読みに数えない)
    /// 子音を打ちかけて読みが短くなったとき(「ゆん」→「ゆ」+ ny)も，窓を出しているあいだは，1 字の読みの候補に替える(窓を消して出し直さない)
    private var suggestionsShown: Bool {
        guard showsSuggestions else { return false }
        let count = suggestionReading.count
        return count >= DefaultSettings.minimumSuggestionReading || (count >= 1 && !composition.isSettled && shownSuggestionPanel != nil)
    }

    /// 今の読みで続く語句の予測を求めるか．打ち間違いを直して見せているときと「もしかして」と示しているときは，
    /// 直した読みから予測する設定(predictionFromCorrection)のときだけ求める
    private var predictionsShown: Bool {
        showsPredictions && readingIsLongEnough && readingIsSettled
            && (settings.current.predictionFromCorrection || (!readingCorrector.isApplied && readingCorrector.suggestion == nil))
    }

    /// 続く語句の予測を求める読みと，その前に置く文節．「もしかして」と示しているときは，示した読み全体から予測する．
    /// ほかは入力中の候補と同じ(打ち間違いを直して見せているときは直した読み)
    private func predictionTarget() -> (reading: String, prefix: SuggestionPrefix?) {
        if let suggested = readingCorrector.suggestion { return (suggested.conversionReading, nil) }
        return suggestionTarget()
    }

    /// 打っているあいだの候補を求める読みと，その前に置く文節．ライブ変換で文が見えているときは，文全体の候補を並べても
    /// 頭が同じ文ばかりで見分けられないので，今打っている最後の文節の候補を出す(その前の文節は見えている変換のまま)．
    /// ライブ変換でないとき，文節が 1 つのときは，読み全体
    private func suggestionTarget() -> (reading: String, prefix: SuggestionPrefix?) {
        let reading = suggestionReading
        guard settings.current.liveConverts(readingLength: composition.kana.count), !holdsLiveConversionForCode,
              corrector.active == nil, forcedBoundaries.isEmpty, !readingCorrector.isApplied,
              let best = bestWholeCandidate(for: reading) else { return (reading, nil) }
        let clauses = ClauseSplitter.clauses(of: best.words, reading: reading)
        guard clauses.count > 1, clauses.reduce(0, { $0 + $1.readingCount }) == reading.count, let last = clauses.last else { return (reading, nil) }
        let prefix = SuggestionPrefix(text: clauses.dropLast().map(\.text).joined(), readingCount: reading.count - last.readingCount)
        return (String(reading.dropFirst(prefix.readingCount)), prefix)
    }

    /// 打っているあいだに出す，読みを変換した候補．出さない設定，読みが短いとき，候補が設定の件数(suggestionSkipCount)以下のときは空．
    /// 続く語句の予測は混ぜない(変換とは体験が違うので別のウィンドウに出す．makePrediction)．
    /// ライブ変換で文が見えているときは最後の文節の候補(suggestionTarget)
    private func suggestionCandidates() -> (candidates: [Candidate], prefix: SuggestionPrefix?) {
        guard suggestionsShown else { return ([], nil) }
        // 子音を打ちかけているあいだは，その前に求めた同じ読みの候補をそのまま使う(打つたびに候補が変わってウィンドウが出し直しにならないように．
        // 見せている候補と，Tab・↓・番号キーで選ぶ候補も同じになる)
        // 促音(「ちょっ」+ t)でかなが増えても，前に求めた読みがその頭なら同じ候補を使う(消して出し直さない．選ぶと，増えたかなと打ちかけが残る)
        if !composition.isSettled, let memo = suggestionMemo, suggestionReading.hasPrefix(memo.reading) { return (memo.candidates, memo.prefix) }
        // 子音を打ちかけているあいだは，窓を新しく開かない(開くのは，かなが決まったとき．促音で増えた読み(「じっ」+ k)の窓は一瞬しか出ない)
        if !composition.isSettled, shownSuggestionPanel == nil { return ([], nil) }
        let found = findSuggestionCandidates()
        // 変換を待たずに裏へ回したときの(足りない)答えは覚えない(届いたら求め直す．待っているあいだは前のウィンドウを出す)
        if !missedConversion() { suggestionMemo = (suggestionReading, found.candidates, found.prefix) }
        return found
    }

    private func findSuggestionCandidates() -> (candidates: [Candidate], prefix: SuggestionPrefix?) {
        let (reading, prefix) = suggestionTarget()
        var seen = Set<String>()
        // 絵文字は変換したときの候補にだけ出す(打っているあいだのウィンドウには出さない．最後の文節の候補は文節の候補から求めるので，そこに入る絵文字を除く)
        let whole = conversionCandidates(for: reading, prefix: prefix).filter { $0.origin != .emoji }
        // 打ち間違いを直しているときは，直した第 1 候補のすぐ後ろに打ったままの読みの候補を出す(一覧と同じ)
        let typed = prefix == nil && composition.isSettled ? Array(typedReadingAlternatives(readingCount: reading.count, listing: false).prefix(DefaultSettings.typedAlternativeCount)) : []
        let candidates = (Array(whole.prefix(1)) + typed + Array(whole.dropFirst(1)))
            .filter { seen.insert($0.text).inserted }
            .prefix(DefaultSettings.suggestionCount)
        // 候補が少ないときはウィンドウを出さない．出さないあいだの ↓ は変換を始める(moveCandidate)
        guard candidates.count > settings.current.suggestionSkipCount else { return ([], nil) }
        return (Array(candidates), prefix)
    }

    /// 読み(最後の文節なら文節の読み)を変換した候補．文節の候補は，ライブ変換と別の変換の状態で Zenzai を使わずに求める
    /// (打つたびに求めるため．分岐図の文節と同じ)．
    /// 文節の候補は前を知らないので，ライブ変換で求めた文全体の候補でその文節になった字の順に並べ替える(設定の contextualSegmentCandidates．
    /// 「プログラムを」のあとの「かこう」で「書こう」を上に)．打つたびに求めるので，分岐図と違って前後の語を含めた変換は求めない
    private func conversionCandidates(for reading: String, prefix: SuggestionPrefix?) -> [Candidate] {
        guard let prefix else {
            return converter.candidates(for: reading).filter { $0.readingCount == reading.count && $0.commandID == nil }
        }
        let candidates = converter.segmentCandidates(for: reading).filter { $0.readingCount == reading.count && $0.commandID == nil }
        guard settings.current.contextualSegmentCandidates else { return candidates }
        var ranker = SegmentContextRanker(converter: converter)
        ranker.usesNeighborConversion = false
        return ranker.ranked(candidates, start: prefix.readingCount, length: reading.count, reading: suggestionReading)
    }

    /// 予測のウィンドウに出している予測と，確定したときの候補
    private struct ShownPrediction: Equatable {
        var prediction: Prediction
        /// 求めたときの読み全体．読みが変わっていたら確定しない
        var reading: String
        /// 確定する候補(前の文節とつないだ，読み全体の候補)
        var candidate: Candidate
        /// 予測の語句の読みのうち，打った読みに続く部分．エンジンが読みを教えない・打った読みで始まらないときは nil
        var readingRest: String?
    }

    /// 予測を選んで読みを補った記録．すぐ次のキーが Backspace なら，補う前の読みに戻す
    private struct PredictionCompletion {
        /// 補ったあとの読み．読みが変わっていたら戻さない
        var completed: Composition
        /// 補う前の読み
        var typed: Composition
        /// 予測した語句
        var text: String
    }

    /// 予測のウィンドウに出す予測．出さない設定，読みが短いとき，英単語を直しているとき(確定のキーをそちらに使う)，
    /// 確定のキーが無いとき，予測をまだ求めていないときは nil．変換の候補と同じ語句は出さない(予測ではないため)．
    /// 予測した語句のうち，見えている字・ひらがなとカタカナの読み・変換の候補のどれかと頭が重なる部分を打った部分にし，残りを補う部分にする
    /// (ライブ変換がオフで「きょう」と見えているときも，「今日は」を「今日」と「は」に分ける)．
    /// 確定した履歴(学習)にある語句を先に出す設定なら，それを先に選ぶ．
    /// 「もしかして」と示しているときは示した読みから予測し，確定のキーは添えない(キーはまず読みを直す．直すと添える)．
    /// 設定の「予測に表示しない語句」にある語句と，確定を取り消した予測(同じ読みのあいだ)は出さない
    private func makePrediction(marked: MarkedText) -> ShownPrediction? {
        guard predictionsShown, corrector.active == nil,
            let key = keyLabel(.acceptSuggestion, in: .composing) else { return nil }
        let (reading, prefix) = predictionTarget()
        guard let stored = suggestionPredictions, stored.reading == reading else { return nil }
        let suggesting = readingCorrector.suggestion != nil
        let conversions = conversionCandidates(for: reading, prefix: prefix).map(\.text)
        // 示しているだけの読みは組み立て中の文字に見えていないので，見えている字とは比べない
        let shown = suggesting ? reading : String(marked.text.dropFirst(prefix?.text.count ?? 0))
        let typedForms = ([shown, reading, KanaWidth.katakana(from: reading)] + conversions).map(Array.init)
        let whole = composition.conversionReading
        let ordered = settings.current.predictionPrefersHistory
            ? stored.candidates.filter(\.isLearned) + stored.candidates.filter { !$0.isLearned } : stored.candidates
        let declined = declinedPrediction?.reading == whole ? declinedPrediction?.text : nil
        for candidate in ordered where candidate.commandID == nil && !conversions.contains(candidate.text)
            && !settings.current.hiddenPredictions.contains(candidate.text) && candidate.text != declined {
            let characters = Array(candidate.text)
            let typedCount = typedForms.map { form in zip(characters, form).prefix { $0 == $1 }.count }.max() ?? 0
            // 見えている字と同じなら，補うものが無い
            guard typedCount < characters.count else { continue }
            let prediction = Prediction(typed: String(characters[..<typedCount]), completion: String(characters[typedCount...]),
                                        key: settings.current.showsKeyHints && !suggesting ? key : nil)
            let committed = prefix.map { $0.joined(with: candidate, readingCount: whole.count) } ?? candidate
            // 「もしかして」と示しているときは，先に読みを直す(直すと求め直す)ので，続きの読みは持たない
            let rest = suggesting ? nil : candidate.reading.flatMap { $0.count > reading.count && $0.hasPrefix(reading) ? String($0.dropFirst(reading.count)) : nil }
            return ShownPrediction(prediction: prediction, reading: whole, candidate: committed, readingRest: rest)
        }
        return nil
    }

    /// 今の読みに対して，表示と操作の両方が有効な予測．読みが変わっていれば nil．
    /// 打ちかけの子音があるときは，その子音と矛盾しない読みの続きを持つ予測だけを残す(Tab で確定でき，確定すると子音も使われる)
    private var actionablePrediction: ShownPrediction? {
        guard let shown = shownPrediction else { return nil }
        if composition.isSettled { return shown.reading == composition.conversionReading ? shown : nil }
        guard shown.reading == composition.kana, let rest = shown.readingRest,
              composition.pendingCanContinue(into: rest) else { return nil }
        return shown
    }

    /// 予測のウィンドウを next に変える操作．出しているものと同じなら何もしない(打つたびにウィンドウを出し直さない)
    private func predictionUpdate(to next: ShownPrediction?) -> [ClientAction] {
        defer { shownPrediction = next }
        return next?.prediction == shownPrediction?.prediction ? [] : [.showPrediction(next?.prediction)]
    }

    /// 予測のウィンドウの予測を選ぶ．設定(predictionKeepsComposing)がオンなら，確定せずに読みを予測の読みに補い，入力を続ける
    /// (続けて打つ・Space で変換する・文節を操作する・Enter で予測の語句のまま確定する)．
    /// オフか，予測の読みが分からないときは確定する．入力中の候補のウィンドウから選んで確定したのと同じに，読み全体の候補として確定して学ぶ．
    /// すぐ次のキーで取り消せるよう，入れた文字と確定する前の組み立て中の文字を覚える
    private func acceptPrediction(_ shown: ShownPrediction, context: InputContext) -> [ClientAction] {
        // 打ちかけの子音(「えぴ」+「s」)は，予測の読みの頭として使ったものとして捨てる(予測の後ろに残さない)
        if !composition.isSettled { composition.discardPending() }
        if settings.current.predictionKeepsComposing, let rest = shown.readingRest {
            return completePrediction(shown, rest: rest, context: context)
        }
        let typed = composition
        phase = .selecting(CandidateSelection(candidates: [shown.candidate], annotations: [nil], focus: .candidate(0)))
        let actions = commitKeepingClosers()
        if let committed = undoableCommit?.committed {
            undoableCommit = UndoableCommit(committed: committed, restore: .prediction(text: shown.prediction.text, typed: typed))
        }
        return actions
    }

    /// 読みを予測の読みに補い，予測の語句で見せる．確定はしない(学ぶのは確定したとき)．
    /// 読みを変えるまでは予測の語句のまま確定でき，すぐ次の Backspace で補う前の読みに戻せる
    private func completePrediction(_ shown: ShownPrediction, rest: String, context: InputContext) -> [ClientAction] {
        let typed = composition
        composition.insertKana(rest)
        // 打ち間違いを直して見せていた読みは，そのまま受け入れたことにする
        readingCorrector.didInsertLiteral()
        var candidate = shown.candidate
        candidate.readingCount = composition.conversionReading.count
        acceptedPrediction = (composition, candidate)
        completedPrediction = PredictionCompletion(completed: composition, typed: typed, text: shown.prediction.text)
        return render(context: context)
    }

    /// 確定した直後に取り消すための記録
    private struct UndoableCommit {
        /// 入力先に入れた文字
        var committed: String
        var restore: Restore

        /// 取り消したときに戻す先
        enum Restore {
            /// 予測を確定した．予測した語句と，補う前の読み(組み立て中の文字)
            case prediction(text: String, typed: Composition)
            /// 読みか変換を確定した．確定する前の入力の状態
            case composition(CommitSnapshot)
        }
    }

    /// 確定する前の入力の状態．確定を取り消すと，この状態に戻す(文節の区切り・選んだ候補・直前の変更の取り消しの段も戻る)
    private struct CommitSnapshot {
        var phase: Phase
        var composition: Composition
        var forcedBoundaries: [Int]
        var conversionHistory: ConversionHistory<ConversionSnapshot>
        var heldReading: Composition?
        var typedLiteral: Composition?
        var reconverting: String?
        var otherReadings: [String] = []
        var convertedFromEnglish: String?
        var rereading: RereadingState
        /// 置いてあった閉じ括弧
        var closers = ""
        /// 確定したときに学んだ語があるか．あれば取り消すときに学習も取り消す
        var learned = false
    }

    /// 取り消す確定の種類(キー設定の表のコマンドごと)
    private enum UndoTarget {
        /// 予測の確定だけ(予測の確定を取り消し)
        case prediction
        /// 読みと変換の確定だけ(再変換のキーを確定の直後に押したとき)
        case conversion
        /// どちらも(確定の取り消し)
        case any
    }

    /// 確定した直後なら，入れた文字を消して確定する前に戻し，確定で学んだ語の学習も取り消す．
    /// 予測は補う前の読みに，読みと変換は確定する前の組み立て中の文字・分岐図・一覧に戻す．
    /// 直後でない・入力位置の前が入れた文字でない(カーソルを動かした・アプリが文字を変えた・前の文字列を読めない)・
    /// 取り消す種類でなければ，何もせずキーをアプリに渡す
    private func undoCommit(_ target: UndoTarget, context: InputContext) -> KeyResult {
        guard !hasComposition, let undo = undoingCommit, context.canReplacePrecedingText,
              let preceding = context.precedingText, Self.endsWith(preceding, committed: undo.committed) else { return .passThrough }
        let replacement = ClientAction.replacePrecedingText(undo.committed.utf16.count)
        switch (undo.restore, target) {
        case (.prediction(let text, let typed), .prediction), (.prediction(let text, let typed), .any):
            _ = converter.forgetLastCommit()
            setLeftContext(String(preceding.dropLast(undo.committed.count)))
            composition = typed
            phase = .composing
            declinedPrediction = (typed.conversionReading, text)
            return KeyResult(handled: true, actions: [replacement] + render(context: context))
        case (.composition(let snapshot), .conversion), (.composition(let snapshot), .any):
            if snapshot.learned { _ = converter.forgetLastCommit() }
            converter.reopenLastCommit()
            // 取り消した確定で記録した直しも戻す
            correctionRecorder?.undoLastCommit()
            setLeftContext(String(preceding.dropLast(undo.committed.count)))
            restore(snapshot)
            reopenedCommit = true
            if phase == .composing, target == .conversion {
                // 再変換のキーは変換のキーでもあるので，読みのまま確定したものは変換して出す
                return KeyResult(handled: true, actions: [replacement] + convert(withoutLearning: false, context: context).actions)
            }
            if phase != .composing { pendingNote = PanelBuilder.commitUndoneNote }
            return KeyResult(handled: true, actions: [replacement] + render(context: context))
        default:
            return .passThrough
        }
    }

    /// 入力位置の前の文字列が，確定した文字で終わるか．アプリから読む前の文字列は長さに上限があるので
    /// (DefaultSettings.maximumLeftContextLength)，確定した文字のほうが長いときは，上限まで読めた分が確定した文字の終わりと同じかで決める
    private static func endsWith(_ preceding: String, committed: String) -> Bool {
        preceding.hasSuffix(committed)
            || (preceding.utf16.count >= DefaultSettings.maximumLeftContextLength && committed.hasSuffix(preceding))
    }

    /// 確定する前の入力の状態を覚える．確定で学んだ語があるかは確定してから足す
    private func commitSnapshot() -> CommitSnapshot {
        CommitSnapshot(phase: phase, composition: composition, forcedBoundaries: forcedBoundaries, conversionHistory: conversionHistory,
                       heldReading: heldReading, typedLiteral: typedLiteral, reconverting: reconverting, otherReadings: otherReadings, convertedFromEnglish: convertedFromEnglish,
                       rereading: rereading, closers: pendingClosers)
    }

    /// 確定を取り消して，確定する前の入力の状態に戻す．打鍵が止まったときの表示(ライブ変換した文)で見せる
    private func restore(_ snapshot: CommitSnapshot) {
        composition = snapshot.composition
        phase = snapshot.phase
        forcedBoundaries = snapshot.forcedBoundaries
        conversionHistory = snapshot.conversionHistory
        heldReading = snapshot.heldReading
        typedLiteral = snapshot.typedLiteral
        reconverting = snapshot.reconverting
        otherReadings = snapshot.otherReadings
        convertedFromEnglish = snapshot.convertedFromEnglish
        rereading = snapshot.rereading
        pendingClosers = snapshot.closers
        isSettled = true
    }

    /// 確定を取り消せる(すぐ次のキーが取り消しのキーなら取り消す)か．Windows の DLL に取り消しのキーを送ってもらうかに使う
    public var hasUndoableCommit: Bool { undoableCommit != nil }

    /// 予測の確定を取り消せるか．予測の確定だけを取り消すキーを送ってもらうかに使う
    public var hasUndoablePrediction: Bool {
        if case .prediction? = undoableCommit?.restore { true } else { false }
    }

    /// 打っているあいだの候補のウィンドウ．どれも選んでいない状態で出し，↓ で選び始める(予測のウィンドウを出していなければ Tab でも．↑ は字種の行から)．
    /// 番号キーは読みに数字を打つキーなので，選び始めるまでは番号を振らない(選び始めると一覧と同じに番号で選べる)
    /// predicting は予測のウィンドウを出しているか．出しているあいだの確定のキー(Tab)は予測を確定するので，選び始めるキーの案内に入れない
    private func suggestionPanel(predicting: Bool) -> CandidatePanel? {
        let (suggestions, prefix) = suggestionCandidates()
        guard !suggestions.isEmpty else { return nil }
        var panel = CandidatePanel(
            variants: [],
            selectedVariant: nil,
            entries: suggestions.map {
                CandidatePanel.Entry(text: $0.text, annotation: $0.origin == .asTyped ? PanelBuilder.asTypedNote : nil, detail: emojiName($0))
            },
            selectedEntry: nil,
            focus: .candidate,
            position: 0,
            total: suggestions.count,
            // 選び始めるキーの案内．キーの案内を出さない設定では出さない
            note: settings.current.showsKeyHints
                ? PanelBuilder.suggestionNote(keys: [keyLabel(.nextCandidate, in: .composing), predicting ? nil : keyLabel(.acceptSuggestion, in: .composing)].compactMap { $0 })
                : nil
        )
        panel.showsNumbers = false
        // ウィンドウを今打っている文節の下にそろえる
        panel.anchor = prefix.map { $0.text.utf16.count }
        return panel
    }

    /// - Parameter waits: false なら，まだ求めていない読みのもっともらしさは待たずに裏で求め，届いてから求め直す(conversionDidArrive)
    /// - Parameter afterDeletion: Backspace で消した直後か(EnglishWordCorrector.update)
    private func updateCorrection(waits: Bool = true, afterDeletion: Bool = false) {
        converter.setDeferring(!waits && defersLiveConversion)
        _ = converter.consumeDeferredMiss()
        defer {
            correctionPending = converter.consumeDeferredMiss()
            converter.setDeferring(false)
            // 手がかりがそろうまでは補正を見せない(そろわないうちの判断で，語が英単語と日本語で入れ替わって見えないように)
            if correctionPending { corrector.withhold() }
        }
        let before = corrector.active
        // プログラミング用のアプリでは，日本語の文の中にある英単語だけを直す(R-06)
        let context = EnglishWordCorrector.Context(correctsOnlyInJapanese: profile.prefersHalfwidthSymbols,
                                                   precedingCharacter: compositionLeftContext?.last)
        corrector.update(for: composition, context: context, afterDeletion: afterDeletion)
        if before == nil, corrector.active != nil { usage?.record(.englishCorrected) }
    }

    /// ライブ変換で変換して見せる読み．打ち切ればすべてかなになる読み(末尾の打ちかけの「n」)は，「ん」にした読み．
    /// 打ちかけの子音が残る読み(「ky」)は，かなになった部分だけ
    private static func liveReading(of composition: Composition) -> String {
        composition.isSettled ? composition.conversionReading : composition.kana
    }

    /// declinedReading の見せ方
    private var declinedText: String { composition.isSettled ? composition.conversionReading : composition.displayReading }

    /// ライブ変換するかを決める読みの長さ(Settings.liveConverts)．末尾の打ちかけの「n」も 1 文字に数える．
    /// 数えないと，「にほn」は 2 文字でライブ変換しない長さになり，Enter で「にほn」のまま確定してしまう
    private var liveReadingLength: Int { Self.liveReading(of: composition).count }

    /// 読みの先頭から kanaStart 文字目までを，ライブ変換の設定に従って表示する文字にする
    private func livePrefix(upTo kanaStart: Int) -> String {
        let prefix = String(composition.kana.prefix(kanaStart))
        guard !prefix.isEmpty, settings.current.liveConverts(readingLength: composition.kana.count) else { return prefix }
        return bestWholeCandidate(for: prefix)?.text ?? prefix
    }

    // MARK: - 読みのウィンドウ(R-31)

    /// 外から呼ばれる操作の結果に，読みのウィンドウを今の表示に合わせる操作を足す．出しているものと同じなら足さない(打つたびにウィンドウを出し直さない)
    private func withReading(_ body: () -> [ClientAction]) -> [ClientAction] {
        var actions = body()
        for case .setMarkedText(let marked) in actions { displayedText = marked.text }
        let next = readingToShow()
        if next != shownReading {
            shownReading = next
            actions.append(.showReading(next))
        }
        return showingClosers(actions)
    }

    /// 置いてある閉じ括弧を，組み立て中の文字の入力位置の右に足して見せる．入力位置は閉じ括弧の前に置く
    private func showingClosers(_ actions: [ClientAction]) -> [ClientAction] {
        guard !pendingClosers.isEmpty else { return actions }
        // 確定で終わるときは，組み立て中の文字が入力先から消えるので，閉じ括弧だけを見せ直す(半角の記号をそのまま確定したときなど)
        let endsWithCommit = if case .commit = actions.last { true } else { false }
        return (endsWithCommit ? actions + [.setMarkedText(.empty)] : actions).map { action in
            guard case .setMarkedText(let marked) = action else { return action }
            return .setMarkedText(MarkedText(marked.segments + [.init(pendingClosers, style: .reading)], caret: marked.caret ?? marked.text.count))
        }
    }

    /// 読みのウィンドウに出す読み．出すのは，設定がオンで，日本語のモードで読みを組み立てていて，見えている文字が読みと違うとき
    /// (ライブ変換で変換して見せているとき，予測で補った語句を見せているとき，Space のあとの分岐図・一覧・表)．
    /// 打っているあいだは見えているとおりの読み(かなになっていないローマ字も含む)，変換しているあいだは変換した読みを出す．
    /// 打ち間違いを直して見せているとき(R-02)は，直したあとの読み(変換に使っている読み)を出す．直す前の読みは案内に出ている．
    /// 英単語に直して見せているとき・連想の一覧・文節をその場で打ち直しているとき・パレットを開いているときは出さない
    /// (見えている文字が，その読みを変換したものではないため)
    private func readingToShow() -> String? {
        guard settings.current.showsReadingWindow, mode == .japanese, palette == nil, !composition.isEmpty,
              corrector.active == nil, inlineEdit == nil else { return nil }
        let reading: String
        switch phase {
        case .composing: reading = composition.displayReading
        case .selecting, .lattice: reading = composition.conversionReading
        case .association: return nil
        }
        return displayedText.isEmpty || displayedText == reading ? nil : reading
    }

    // MARK: - 表示

    private func render(context: InputContext) -> [ClientAction] {
        var actions = renderActions(context: context)
        // 打っているあいだのほか(分岐図や一覧で選んでいるとき)は，予測のウィンドウを消す
        if phase != .composing || composition.isEmpty { actions += predictionUpdate(to: nil) }
        if let marked = actions.lazy.compactMap({ action -> MarkedText? in
            if case .setMarkedText(let marked) = action { return marked }
            return nil
        }).last {
            renderedMarkedText = marked
        }
        return actions
    }

    private func renderActions(context: InputContext) -> [ClientAction] {
        if composition.isEmpty, let style = composingStyles.first { return style.render() }
        guard hasComposition else {
            // 読みが無くなっても，置いてある閉じ括弧は置いたままにする(消すのは取り消しのキーと Backspace)
            keepsClosers = true
            defer { keepsClosers = false }
            return reset()
        }
        if pendingNote == nil, inlineEdit == nil, case .lattice(let lattice) = phase {
            pendingNote = learningFirstUseNote(for: lattice) ?? styleProposalNote()
        }
        // 学習から消したときの案内は，その操作のあとの 1 回だけ出す(あとから足して出し直すときは同じ案内を出す)
        renderedNote = pendingNote
        defer { pendingNote = nil }
        switch phase {
        case .composing where readingCaret != nil:
            return renderReadingCaret()
        case .composing:
            // 読みに戻ったら表を閉じる(次に変換したときはふつうの出し方で出す)
            expandedCandidates = false
            // 打鍵が止まる前の表示だけを入力中として求める(Space の分岐図や，止まったときの表示は Zenzai を使う)
            converter.setTyping(!isSettled)
            // 打鍵が止まる前は変換を待たない(裏で求め，届いたら出し直す)．止まったときは待って求める
            converter.setDeferring(defersLiveConversion && !isSettled)
            _ = converter.consumeDeferredMiss()
            renderAwaitsConversion = false
            defer {
                converter.setTyping(false)
                converter.setDeferring(false)
            }
            var marked = composingMarkedText()
            // 予測のウィンドウは，ローマ字を打ちかけているあいだは前の予測を出しておく
            let keepsPrediction = showsPredictions && readingIsLongEnough && !readingIsSettled
            var nextPrediction = keepsPrediction ? actionablePrediction : makePrediction(marked: marked)
            let suggested = suggestionPanel(predicting: nextPrediction != nil)
            // 変換を待っているあいだは，前の予測と候補のウィンドウをそのまま出しておく(届いたら出し直す)
            let awaiting = missedConversion()
            if awaiting { nextPrediction = shownPrediction }
            let panel: ClientAction
            if awaiting, let shown = shownSuggestionPanel {
                panel = .showCandidates(shown)
            } else if let shown = suggested {
                shownSuggestionPanel = shown
                panel = .showCandidates(shown)
            } else {
                shownSuggestionPanel = nil
                panel = .hideCandidates
            }
            // 読み直しのチップは，予測も入力中の候補も出していないときだけ出す(Tab の意味が途中で変わらないように)
            let wasShown = showsRereadingChip
            showsRereadingChip = false
            // 利用者が → ← で移ってきたときは，予測と入力中の候補を消して出す
            let isFree = panel == .hideCandidates && nextPrediction == nil
            if isFree || rereading.isPinned, readingCorrector.suggestion == nil, let chip = rereadingChip() {
                shownSuggestionPanel = nil
                showsRereadingChip = true
                marked = chip.marked
                return [.setMarkedText(marked), .showCandidates(chip.panel)] + predictionUpdate(to: nil)
            }
            // 打ち足すなどで消えたチップは，同じ読みに戻っても自動では出し直さない
            if wasShown { rereading.hideChip() }
            return [.setMarkedText(marked), panel] + predictionUpdate(to: nextPrediction) + correctionNote()
        case .selecting(let selection):
            let candidate = currentCandidate()
            // 子音を打ちかけているときの候補(keepsPending)は，打ちかけをローマ字のまま後ろに見せる
            let remainder = String((selection.keepsPending ? composition.displayReading : composition.conversionReading).dropFirst(candidate.readingCount))
            // 最後の文節だけを選んでいるときは，前の文節は変換したまま見せ，選んでいる文節だけを強調する
            let shownPrefix = candidate.text.hasPrefix(selection.shownPrefix) ? selection.shownPrefix : ""
            let marked = MarkedText([.init(shownPrefix, style: .converted), .init(String(candidate.text.dropFirst(shownPrefix.count)), style: .focused),
                                     .init(remainder, style: .reading)].filter { !$0.text.isEmpty })
            var panel = PanelBuilder.listPanel(for: selection, composition: composition, showsVariants: settings.current.showsVariantRow && !selection.keepsPending,
                                               perPage: listPerPage, nextKey: keyLabel(.nextCandidate, in: .converting),
                                               corrected: correctedRange(of: \.conversionReading), detail: emojiName)
            if expandedCandidates { panel.columnLength = gridRows }
            if case .candidate = selection.focus, candidate.commandID != nil, let note = commandNote { panel.note = note }
            if readingCorrector.isApplied { panel.note = PanelBuilder.readingCorrectionNote(key: conversionCancelKeyLabel) }
            if let pendingNote { panel.note = pendingNote }
            if !selection.shownPrefix.isEmpty { panel.anchor = selection.shownPrefix.utf16.count }
            if case .candidate = selection.focus {
                panel.associationHint = associationHint(text: candidate.text, reading: String(composition.conversionReading.prefix(candidate.readingCount)))
            }
            return [.setMarkedText(marked), .showCandidates(panel)]
        case .association(let list, let origin):
            return renderAssociation(list, origin: origin)
        case .lattice(let lattice) where inlineEdit != nil:
            return renderInlineEdit(lattice)
        case .lattice(var lattice):
            // 注目している文節の候補は今すぐ要る(ほかの文節は followUps で足す)
            if lattice.focused.isPending {
                fillPendingSegments(only: lattice.focusedIndex)
                if case .lattice(let filled) = phase { lattice = filled }
            }
            // 注目している文節の候補の前後の文脈と点数(検証木)での並べ替えは，キーでは待たずに出し，続く処理(followUps)で求めて出し直す．
            // 上の枝(字種)と同じ表記を除くのは軽いので，すぐ行う(あとから候補の数が変わらないように)
            if !lattice.focused.isContextRanked {
                let filtered = LatticeBuilder.withoutVariantDuplicates(lattice.focused)
                if filtered != lattice.focused {
                    lattice.segments[lattice.focusedIndex] = filtered
                    phase = .lattice(lattice)
                }
            }
            // 打ち間違いを直した文節は，注目していなければ点線の下線にする
            let corrected = correctedRange(of: \.conversionReading)
            let marked = MarkedText(lattice.segments.enumerated().map { index, segment in
                let style: MarkedText.Style = index == lattice.focusedIndex ? .focused
                    : PanelBuilder.isCorrected(segment, changed: corrected) ? .correction : .converted
                return .init(segment.selected.text, style: style)
            })
            if expandedCandidates, !splitMode { return [.setMarkedText(marked), .showCandidates(gridPanel(lattice, corrected: corrected))] }
            if isSegmentList { return [.setMarkedText(marked), .showCandidates(segmentListPanel(lattice, corrected: corrected))] }
            let recalled = isRecalled(lattice)
            var panel = PanelBuilder.latticePanel(for: lattice, perPage: settings.current.branchCandidatesPerPage, showsVariants: settings.current.showsVariantRow,
                                                  corrected: corrected, recalled: recalled, detail: emojiName)
            // 文節の長さを変えたときの先読みは，求めてあれば出す(無ければ followUps で求めて出し直す)
            let preview = resizePreviews[resizePreviewKey(lattice)] ?? (nil, nil)
            if let focused = panel.columns.firstIndex(where: \.isFocused) {
                panel.columns[focused].shorter = preview.shorter
                panel.columns[focused].longer = preview.longer
                panel.columns[focused].usageNote = usageNote(for: lattice)
                panel.columns[focused].homophone = homophone(for: lattice)
                panel.meaningPlacement = settings.current.meaningPlacement
                let segment = lattice.focused
                let segmentReading = String(composition.conversionReading.dropFirst(segment.readingStart).prefix(segment.readingLength))
                panel.columns[focused].sourceName = converter.sourceName(of: segment.selected.text, reading: segmentReading)
                panel.associationHint = associationHint(text: segment.selected.text, reading: segmentReading)
            }
            // 文節へ移るキーと，文字種にするキーの名前(分岐図の丸の上に出す)
            // まとまりに区切って出しているときは，出しているまとまりの中で左から数える
            applyTrunk(to: &panel, lattice: lattice)
            for (command, index) in zip(KeymapCommand.segmentJumps, jumpRange(of: lattice)) {
                panel.columns[index].jumpKey = keyLabel(command, in: .converting)
            }
            if let focused = panel.columns.firstIndex(where: \.isFocused), panel.columns[focused].variants.count == lattice.focused.variants.count {
                panel.columns[focused].variantKeys = lattice.focused.variants.map(variantKey)
            }
            if branchStations, !splitMode { applyBranch(to: &panel, lattice: lattice) }
            panel.trunkFocused = trunkLevel && treeNavigation
            panel.pageSize = latticePerPage
            if settings.current.showsFewerItems { panel = PanelBuilder.reduced(panel, showsDetail: branchDetailShown || branchStation != nil) }
            if let note = commandNote(for: lattice) { panel.note = note }
            if readingCorrector.isApplied { panel.note = PanelBuilder.readingCorrectionNote(key: conversionCancelKeyLabel) }
            if splitMode {
                panel = PanelBuilder.splitting(panel, pieces: focusedSplit(lattice).pieces)
            }
            if let pendingNote { panel.note = pendingNote }
            panel.hintsOnHold = !settings.current.alwaysShowsBranchHints
            panel.conversionID = conversionSerial
            return [.setMarkedText(marked), .showLattice(panel)]
        }
    }

    /// 選んでいる文節が入っているまとまり(長い文を区切って 1 つずつ出す)．区切らない設定のとき，文節がまとまり 1 つに収まるとき，
    /// まとまりを描けない候補のウィンドウ(groupsBranchSegments が false)では nil
    private func segmentGroup(of lattice: SegmentLattice) -> Range<Int>? {
        let size = settings.current.branchSegmentsPerGroup
        guard groupsBranchSegments, size > 0, lattice.segments.count > size else { return nil }
        return SegmentGrouping.group(containing: lattice.focusedIndex, texts: lattice.segments.map(\.selected.text), size: size)
    }

    /// 文節へ移るキーを付ける文節の範囲．まとまりに区切って出しているときは，出しているまとまり．
    /// 区切らずに出していて文節がキーの数より多いときは，選んでいる文節が入っているキーの数ずつの区間
    /// (幹を横に送っても，選んでいる文節のまわりの文節にキーが付く)
    private func jumpRange(of lattice: SegmentLattice) -> Range<Int> {
        if let group = segmentGroup(of: lattice) { return group }
        let keys = KeymapCommand.segmentJumps.count
        guard groupsBranchSegments, keys > 0, lattice.segments.count > keys else { return lattice.segments.indices }
        let start = lattice.focusedIndex / keys * keys
        return start..<min(start + keys, lattice.segments.count)
    }

    /// 幹の出し方(出すまとまりと，ウィンドウの幅の決め方)を panel に入れる
    private func applyTrunk(to panel: inout LatticePanel, lattice: SegmentLattice) {
        panel.group = segmentGroup(of: lattice)
        panel.keepsWidth = settings.current.branchWindowWidth == .fixed
    }

    /// 文節ごとの一覧で見せるか(分岐図と同じ文節格子を，注目している文節の一覧として見せる)．
    /// 文全体の一覧でも，文節を移るキーで文節格子に切り替えたあとは文節ごとの一覧で見せる(enterSegmentList)
    private var isSegmentList: Bool { settings.current.candidatePresentation != .automatic }

    /// 文節格子の 1 ページの候補の数．文節ごとの一覧なら一覧の候補数，表に広げていれば表の候補の数
    private var latticePerPage: Int {
        if expandedCandidates { return gridSize }
        return isSegmentList ? settings.current.listCandidatesPerPage : settings.current.branchCandidatesPerPage
    }

    /// 一覧の 1 ページの候補の数．表に広げていれば表の候補の数
    private var listPerPage: Int { expandedCandidates ? gridSize : settings.current.listCandidatesPerPage }

    /// 番号キーで選ぶまとまりの候補の数．表では選んでいる列の中で選ぶので列の長さ
    private var latticeNumberPerPage: Int { expandedCandidates ? gridRows : latticePerPage }
    private var listNumberPerPage: Int { expandedCandidates ? gridRows : listPerPage }

    /// 表の 1 列の候補の数(一覧の候補の数．番号キーの 1〜9 に合わせる)と，表の候補の数
    private var gridRows: Int { settings.current.listCandidatesPerPage }
    private var gridSize: Int { gridRows * settings.current.candidateGridColumns }

    /// 分岐図の文節の候補を広げた表．文節ごとの一覧と同じ中身を，表の候補の数で列に分けて並べ，注目している文節の頭にそろえる．
    /// 語の意味は表の下に出す(右に出すとウィンドウが横に長くなりすぎる)
    private func gridPanel(_ lattice: SegmentLattice, corrected: Range<Int>?) -> CandidatePanel {
        var panel = segmentListPanel(lattice, corrected: corrected)
        panel.columnLength = gridRows
        panel.meaningPlacement = .below
        panel.anchor = lattice.segments.prefix(lattice.focusedIndex).map { $0.selected.text.utf16.count }.reduce(0, +)
        return panel
    }

    /// 文節ごとの一覧のウィンドウ．分岐図の足元の案内(打ち間違い・使い分け・連想・区切る状態)も同じに出す
    private func segmentListPanel(_ lattice: SegmentLattice, corrected: Range<Int>?) -> CandidatePanel {
        if splitMode { return PanelBuilder.splittingList(pieces: focusedSplit(lattice).pieces) }
        let recalled = isRecalled(lattice)
        var panel = PanelBuilder.segmentListPanel(for: lattice, perPage: latticePerPage, showsVariants: settings.current.showsVariantRow,
                                                  corrected: corrected, recalled: recalled,
                                                  reading: composition.conversionReading, detail: emojiName)
        let segment = lattice.focused
        let segmentReading = focusedReading(lattice)
        if case .candidate = segment.choice {
            panel.associationHint = associationHint(text: segment.selected.text, reading: segmentReading)
        }
        if let usage = usageNote(for: lattice) { panel.note = .info(usage) }
        if let note = commandNote(for: lattice) { panel.note = note }
        panel.homophone = homophone(for: lattice)
        panel.meaningPlacement = settings.current.meaningPlacement
        if readingCorrector.isApplied { panel.note = PanelBuilder.readingCorrectionNote(key: conversionCancelKeyLabel) }
        if let pendingNote { panel.note = pendingNote }
        return panel
    }

    /// 上の枝の字種を，注目している文節だけその字種にするキーの名前．そのキーが無ければ nil
    private func variantKey(_ candidate: Candidate) -> String? {
        guard case .variant(let variant) = candidate.origin else { return nil }
        switch variant {
        case .hiragana: return keyLabel(.segmentToHiragana, in: .converting)
        case .katakana: return keyLabel(.segmentToKatakana, in: .converting)
        case .halfwidthKatakana: return keyLabel(.segmentToHalfwidthKatakana, in: .converting)
        case .fullwidthRoman, .halfwidthRoman: return nil
        }
    }

    /// 字種(variant)が文節の字種(上の枝)の何番目か．無ければ nil
    private func segmentVariantIndex(_ variant: ScriptVariant?, in segment: SegmentLattice.Segment) -> Int? {
        guard let variant else { return nil }
        return segment.variants.firstIndex { $0.origin == .variant(variant) }
    }

    /// コマンドの候補を選んでいるときの案内(確定のキーで動く)
    private var commandNote: Note? { PanelBuilder.commandNote(key: keyLabel(.commit, in: .converting)) }

    /// 文節格子でコマンドの候補を選んでいるときの案内．コマンドは読み全体の 1 つの文節で選んだときだけ動く(commitComposition)
    private func commandNote(for lattice: SegmentLattice) -> Note? {
        guard lattice.segments.count == 1, lattice.focused.selected.commandID != nil, case .candidate = lattice.focused.choice else { return nil }
        return commandNote
    }

    /// 変換中に読みに戻すキーの名前(打ち間違いを直したときの案内に出す)．
    /// 取り消しのキーが無ければ，直前の変更の取り消しのキー(取り消すものが無ければ読みに戻す)
    private var conversionCancelKeyLabel: String? {
        keyLabel(.cancel, in: .converting) ?? keyLabel(.undoConversionEdit, in: .converting)
    }

    /// キー設定の表で，その状態のそのコマンドに割り当てた最初のキーの名前(案内に出す)．無ければ nil
    private func keyLabel(_ command: KeymapCommand, in state: KeymapState) -> String? {
        settings.current.keymap.strokes(for: command, in: state).first?.label(style: keyNames)
    }

    /// 打ち間違いを直したこと，または「もしかして」を入力位置の近くに出す．
    /// 文はライブ変換の設定に従って見せる(直す前の文・直した文のどちらも)
    private func correctionNote() -> [ClientAction] {
        guard showsCorrectionNote else { return [] }
        let shown = { (reading: String) -> String in
            guard self.settings.current.liveConverts(readingLength: reading.count) else { return reading }
            return self.bestWholeCandidate(for: reading)?.text ?? reading
        }
        if readingCorrector.isApplied, let typed = readingCorrector.typedComposition(from: composition) {
            return [.showNote(PanelBuilder.readingCorrectedNote(typed: shown(typed.conversionReading), key: keyLabel(.cancel, in: .composing)))]
        }
        if let suggestion = readingCorrector.suggestion {
            let phrase = correctedPhrase(reading: suggestion.conversionReading, other: composition.conversionReading) ?? shown(suggestion.conversionReading)
            return [.showNote(PanelBuilder.readingSuggestionNote(phrase, key: keyLabel(.acceptSuggestion, in: .composing)))]
        }
        return []
    }

    /// 直した読み(reading)を変換した文のうち，other と違う部分を含む文節(「もしかして」の案内に出す)．
    /// 文全体を出すと，長い文ではどこを直す案なのかが分からないため．文節に分けられなければ nil
    private func correctedPhrase(reading: String, other: String) -> String? {
        guard settings.current.liveConverts(readingLength: reading.count), let best = bestWholeCandidate(for: reading),
            let changed = CorrectedSpan.changedRange(from: other, to: reading) else { return nil }
        let units = ClauseSplitter.clauses(of: best.words, reading: reading).map { CorrectedSpan.Unit(text: $0.text, readingCount: $0.readingCount) }
        guard let pieces = CorrectedSpan.pieces(of: best.text, units: units, readingCount: reading.count, changed: changed),
            let range = CorrectedSpan.textRange(of: pieces) else { return nil }
        return String(Array(best.text)[range])
    }

    private func setLeftContext(_ text: String?) {
        if let text { textBeforeCommit = text }
        // 入力位置の前が，打って確定した文字で終わっていなければ(カーソルを動かした，アプリが前の文字を渡さない)，続きとはみなさない
        if !(text ?? "").hasSuffix(typedText) { typedText = "" }
        compositionTypedBefore = typedText
        compositionLeftContext = text
        converter.setLeftContext(text)
    }

    /// 変換している文の誤用と文の直し方の注釈(設定でオンのものだけ)
    private func usageNote(for lattice: SegmentLattice) -> String? {
        let notes = [
            settings.current.misuseNotes ? UsageGuide.misuseNote(for: lattice.text) : nil,
            settings.current.proofreading ? Proofreading.note(for: lattice.text) : nil,
        ].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: "　")
    }

    /// 読みで引いた絵文字の候補の横に控えめに添える名前(CLDR の日本語の名前．😄 なら「笑顔」)．
    /// 絵文字でない候補と，名前を添えない設定のときは nil
    private func emojiName(_ candidate: Candidate) -> String? {
        guard candidate.origin == .emoji, settings.current.showsEmojiNames else { return nil }
        return converter.emojiName(of: candidate.text)
    }

    /// 注目している文節で選んでいる候補の語の意味と同音異義語の使い分け(設定でオンのときだけ)．
    /// 意味の数・品詞・使い方の例・ほかの語は設定に合わせて絞る
    private func homophone(for lattice: SegmentLattice) -> HomophoneNote? {
        let current = settings.current
        guard current.homophoneNotes else { return nil }
        let segment = lattice.focused
        // 読みで引いた絵文字は語の意味のカードを開かない(名前は候補の横に添える．emojiName)
        if segment.selected.origin == .emoji { return nil }
        let reading = String(composition.conversionReading.dropFirst(segment.readingStart).prefix(segment.readingLength))
        return UsageGuide.homophoneNote(for: segment.selected.text, reading: reading, dictionary: usageDictionary?.usageDictionary)?
            .limited(senseLimit: current.meaningSenseLimit, partOfSpeech: current.showsPartOfSpeech,
                     examples: current.showsUsageExamples, homophones: current.showsHomophones)
    }

    // MARK: - 分岐図と一覧の操作(キー設定の表のコマンド)

    /// 候補の動かし方
    private enum CandidateMove {
        case next, previous, nextPage, previousPage, first, last
    }

    /// 候補を動かす．分岐図では注目している文節の候補，一覧では一覧の候補．
    /// 入力中の 次の候補・前の候補 は変換を始める(変換 と違い，英単語を直した直後でも戻さない)
    private func moveCandidate(_ move: CandidateMove, context: InputContext) -> KeyResult {
        switch phase {
        case .composing:
            alphabetRun = false
            // 打っているあいだの候補を出しているときは，↓ でその候補の先頭から選ぶ．↑ は一覧の先頭からさらに上へ動かしたのと同じに，
            // 字種の行(出さない設定なら末尾の候補)から選ぶ．ウィンドウを出していなければ変換を始める
            let (suggestions, prefix) = move == .next || move == .previous ? suggestionCandidates() : ([], nil)
            if suggestions.isEmpty {
                enterConversion()
            } else {
                // 最後の文節の候補は，前の文節(見えている変換)とつないだ読み全体の候補にして選ぶ．一覧には文節の部分だけを出す
                let candidates = prefix.map { prefix in suggestions.map { prefix.joined(with: $0, readingCount: suggestionMemo?.reading.count ?? suggestionReading.count) } } ?? suggestions
                var selection = CandidateSelection(candidates: candidates, annotations: suggestions.map { $0.origin == .asTyped ? PanelBuilder.asTypedNote : nil },
                                                   focus: .candidate(0))
                selection.shownPrefix = prefix?.text ?? ""
                // 子音を打ちかけているあいだの候補は，打ちかけより前の読みの候補．選んで確定しても打ちかけは消さず，確定した文字の後ろに残す
                selection.keepsPending = !composition.isSettled
                phase = .selecting(selection)
                if move == .previous { return moveCandidate(.previous, context: context) }
            }
        case .lattice(var lattice):
            trunkLevel = false
            let perPage = latticePerPage
            let before = lattice.focused.choice
            switch move {
            case .next: lattice.moveSelection(by: 1)
            case .previous: lattice.moveSelection(by: -1, entersVariants: settings.current.showsVariantRow)
            case .nextPage: lattice.moveToPage(by: 1, perPage: perPage)
            case .previousPage: lattice.moveToPage(by: -1, perPage: perPage)
            case .first: lattice.selectCandidate(at: 0)
            case .last: lattice.selectCandidate(at: lattice.focused.candidates.count - 1)
            }
            phase = .lattice(lattice)
            if case .candidate(let from) = before, case .candidate(let to) = lattice.focused.choice {
                expandGridIfPaged(from: from, to: to, perPage: perPage, move: move)
            }
        case .selecting(var selection):
            let perPage = listPerPage
            let before = selection.focus
            switch move {
            case .next:
                // 種類の行からは候補の先頭に戻る
                selection.moveCandidate(by: 1)
            case .previous:
                switch selection.focus {
                case .variant:
                    break
                case .candidate(let index):
                    if index == 0 && settings.current.showsVariantRow && !selection.keepsPending {
                        // 候補一覧の先頭で前の候補に進むと種類の行に移る(R-03)
                        selection.focus = .variant(.hiragana)
                    } else {
                        selection.moveCandidate(by: -1)
                    }
                }
            case .nextPage: selection.movePage(by: 1, perPage: perPage)
            case .previousPage: selection.movePage(by: -1, perPage: perPage)
            case .first: selection.focus = .candidate(0)
            case .last: selection.focus = .candidate(max(selection.candidates.count - 1, 0))
            }
            phase = .selecting(selection)
            if case .candidate(let from) = before, case .candidate(let to) = selection.focus {
                expandGridIfPaged(from: from, to: to, perPage: perPage, move: move)
            }
        case .association:
            // 連想の一覧の中の動きは performInAssociation が受け持つ
            break
        }
        return KeyResult(handled: true, actions: render(context: context))
    }

    // MARK: - 候補の表

    /// 候補を送るキーで最初のページの最後の候補から次のページへ進んだら，候補を表に広げる(設定 expandsGridOnPaging．
    /// 目当ての候補が最初のページに無かったので，まとめて見せる)．ページ送りのキーや，表に広げているときは何もしない
    private func expandGridIfPaged(from: Int, to: Int, perPage: Int, move: CandidateMove) {
        guard settings.current.expandsGridOnPaging, !expandedCandidates, move == .next, from == perPage - 1, to == perPage else { return }
        expandedCandidates = true
    }

    /// 候補を表に広げる．広げていれば元に戻す．分岐図・文節ごとの一覧・一覧のどれでも，選んでいる候補はそのまま
    private func toggleGrid(context: InputContext) -> KeyResult {
        switch phase {
        case .lattice, .selecting:
            guard inlineEdit == nil, !splitMode else { return KeyResult(handled: true) }
            expandedCandidates.toggle()
            return KeyResult(handled: true, actions: render(context: context))
        case .composing, .association:
            return KeyResult(handled: true)
        }
    }

    /// 表に広げていれば閉じて元の出し方に戻す(取り消しのキー)．選んでいる候補はそのまま．広げていなければ nil
    private func collapseGrid(context: InputContext) -> KeyResult? {
        guard expandedCandidates, inlineEdit == nil else { return nil }
        switch phase {
        case .lattice, .selecting:
            expandedCandidates = false
            return KeyResult(handled: true, actions: render(context: context))
        case .composing, .association:
            return nil
        }
    }

    /// 表で隣の列の同じ行へ移る(文節を移るキー)．右の端の列で同じ行が無ければ最後の候補へ，左の端からは動かない．
    /// 列を越えると次・前のページを見せる．字種の行にいるときは nil(字種を左右に選ぶ)
    private func moveGridColumn(forward: Bool, context: InputContext) -> KeyResult? {
        let step = forward ? gridRows : -gridRows
        switch phase {
        case .lattice(var lattice):
            guard case .candidate(let index) = lattice.focused.choice else { return nil }
            let target = index + step
            guard target >= 0 else { return KeyResult(handled: true) }
            lattice.selectCandidate(at: min(target, lattice.focused.candidates.count - 1))
            phase = .lattice(lattice)
        case .selecting(var selection):
            guard case .candidate(let index) = selection.focus else { return nil }
            let target = index + step
            guard target >= 0 else { return KeyResult(handled: true) }
            selection.focus = .candidate(min(target, selection.candidates.count - 1))
            phase = .selecting(selection)
        case .composing, .association:
            return nil
        }
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 文節の動かし方
    private enum SegmentMove: Equatable {
        /// 位置(0 から)で指した文節へ移る
        case index(Int)
        case next, previous, first, last, nextUncertain, previousUncertain, extend, shrink, extendToWord, shrinkToWord, split
    }

    /// 文全体の一覧から，文節ごとの一覧に切り替える(文節を移るキーを押したとき)．文節は Space で分けるときと同じに分け，同じ文節から始める．
    /// 英単語の補正を選んでいるあいだは切り替えない(直した語か打ったままかを，文全体の一覧で選ぶ)．切り替えたら true
    private func enterSegmentList() -> Bool {
        guard case .selecting = phase, corrector.active == nil else { return false }
        let lattice = initialLattice(latticeBuilder, quick: true)
        // 文節が 1 つなら移る先が無いので，文全体の一覧のままにする
        guard lattice.segments.count > 1 else { return false }
        phase = .lattice(lattice)
        trunkLevel = false
        // このあとすぐ文節を移るので，最初の注目を迷う文節へ置き直す処理(followUps)は動かさない
        latticeUntouched = false
        if case .lattice(let lattice) = phase { fillPendingSegments(only: lattice.focusedIndex) }
        return true
    }

    /// 文節を移る・長さを変える・区切る．文全体の一覧は文節が 1 つなので，文節を移るキーで文節ごとの一覧に切り替えてから移る．
    /// 種類の行にいるときの左右は字種を移る
    private func moveSegment(_ move: SegmentMove, event: KeyEvent? = nil, context: InputContext) -> KeyResult {
        if expandedCandidates, move == .next || move == .previous, let moved = moveGridColumn(forward: move == .next, context: context) {
            return moved
        }
        switch phase {
        case .composing, .association:
            // 連想の一覧の中の動きは performInAssociation が受け持つ
            return KeyResult(handled: true)
        case .selecting(let selection):
            if case .variant = selection.focus, move == .next || move == .previous, event?.key != .tab {
                // 種類の行は横に並ぶので，左右のキーで字種を移る．Tab は種類の行にいても次の文節へ移る(文節ごとの一覧と同じ)
                return handleHorizontal(forward: move == .next, context: context)
            }
            switch move {
            case .index, .next, .previous, .first, .last, .nextUncertain, .previousUncertain:
                guard enterSegmentList() else { return KeyResult(handled: true) }
                return moveSegment(move, event: event, context: context)
            case .extend, .shrink, .extendToWord, .shrinkToWord, .split:
                return KeyResult(handled: true)
            }
        case .lattice(var lattice):
            if isSegmentList, case .variant(let index) = lattice.focused.choice, move == .next || move == .previous,
                event?.key != .tab {
                // 文節ごとの一覧の種類の行は横に並ぶので，左右のキーで字種を移る(文全体の一覧と同じ)．
                // Tab は向きを持たない「次の項目へ」のキーなので，種類の行にいても次の文節へ移る
                let count = lattice.focused.variants.count
                _ = lattice.selectVariant(at: (index + (move == .next ? 1 : count - 1)) % count)
                phase = .lattice(lattice)
                return KeyResult(handled: true, actions: render(context: context))
            }
            if move == .nextUncertain || move == .previousUncertain {
                // 迷う文節は候補を求めないと分からない
                fillPendingSegments()
                if case .lattice(let filled) = phase { lattice = filled }
            }
            let builder = latticeBuilder
            switch move {
            // Tab は端で反対の端へ回る．最初の注目は迷う文節に置くので最後の文節から始まることがあり，
            // 端で止まると Tab で次の文節に移れない．← → は端で止める(選び終えた文節に戻らないように)
            case .next: lattice.moveFocus(by: 1, wraps: event?.key == .tab)
            case .previous: lattice.moveFocus(by: -1, wraps: event?.key == .tab)
            case .index(let position):
                // 出しているまとまりの中で左から数える．その位置に文節が無ければ何もしない
                let shown = jumpRange(of: lattice)
                guard position >= 0, position < shown.count else { return KeyResult(handled: true) }
                lattice.focusedIndex = shown.lowerBound + position
            case .first: lattice.focusedIndex = 0
            case .last: lattice.focusedIndex = lattice.segments.count - 1
            case .nextUncertain: lattice.moveToUncertain(forward: true)
            case .previousUncertain: lattice.moveToUncertain(forward: false)
            case .extend, .shrink:
                // すぐ後ろの文節だけを分け直して出し，残りは打鍵の合間に分け直す(followUps)
                let length = lattice.focused.readingLength + (move == .extend ? 1 : -1)
                lattice = builder.resize(lattice, segmentAt: lattice.focusedIndex, to: length, reading: composition.conversionReading, nearby: true)
                pendingRestResegmentation = RestResegmentation(lattice: lattice, reading: composition.conversionReading)
            case .extendToWord, .shrinkToWord:
                // 文節の終わりを次・前の語の切れ目まで動かす(1 文字ずつより少ない打鍵で長さを変える)
                lattice = builder.resizeToWord(lattice, grow: move == .extendToWord, reading: composition.conversionReading, nearby: true)
                pendingRestResegmentation = RestResegmentation(lattice: lattice, reading: composition.conversionReading)
            case .split:
                // 区切れる位置が 2 つ以上の文字のときだけ区切る状態にする
                splitMode = !splitMode && !focusedSplit(lattice).positions.isEmpty
            }
            phase = .lattice(lattice)
            // 矢印キーで木をたどれるときは，文節を移ったら幹の上にいる(↓ で候補へ下りる)
            switch move {
            case .index, .next, .previous, .first, .last, .nextUncertain, .previousUncertain: trunkLevel = treeNavigation && !isSegmentList && !expandedCandidates
            case .extend, .shrink, .extendToWord, .shrinkToWord, .split: break
            }
            return KeyResult(handled: true, actions: render(context: context))
        }
    }

    // MARK: - 直前の変更の取り消し

    /// 直前の候補の選択や文節の区切りの変更を取り消す．取り消すものが無ければ，取り消しと同じに全文を読みに戻し，読みのまま見せる
    private func undoConversionEdit(context: InputContext) -> KeyResult {
        if let snapshot = conversionHistory.undo(), snapshot.reading == composition.conversionReading {
            splitMode = false
            phase = snapshot.phase
            return KeyResult(handled: true, actions: render(context: context))
        }
        conversionHistory.clear()
        return handleEscape(context: context, holdsReading: true)
    }

    /// 変換中なら，キーを処理する前の状態．連想の一覧を見ているときは，連想に切り替える前の変換を段にする
    private func editBaseline(command: KeymapCommand?) -> EditBaseline? {
        guard phase != .composing, !composition.isEmpty else { return nil }
        let base: Phase = if case .association(_, let origin) = phase { origin } else { phase }
        let segment: Int = if case .lattice(let lattice) = base { lattice.focusedIndex } else { 0 }
        return EditBaseline(snapshot: ConversionSnapshot(phase: base, reading: composition.conversionReading), look: editLook(of: base),
                            run: ConversionHistory<ConversionSnapshot>.Run(command, segment: segment), undoes: command == .undoConversionEdit)
    }

    /// キーを処理したあと，候補の選択や文節の区切りが変わっていれば，変える前の状態を取り消しの段にする．
    /// 変換を終えたときと，読みが変わったとき(打ち直した・先頭の文節を確定した)は，段を捨てる
    private func trackConversionEdit(from baseline: EditBaseline?) {
        guard let baseline else { return }
        guard phase != .composing, !composition.isEmpty, composition.conversionReading == baseline.snapshot.reading else {
            conversionHistory.clear()
            return
        }
        guard !baseline.undoes else { return }
        // 連想の一覧を見ているあいだは，まだ語を選んでいない(一覧を閉じて語を入れたときに段にする)
        if case .association = phase {
            conversionHistory.breakRun()
            return
        }
        guard editLook(of: phase) != baseline.look else {
            conversionHistory.breakRun()
            return
        }
        conversionHistory.record(before: baseline.snapshot, run: baseline.run)
        // 続けた変更で元に戻ったら(候補を送って戻した)，その段は取り消しても何も変わらないので捨てる
        if let latest = conversionHistory.steps.last, latest.reading == composition.conversionReading,
            editLook(of: latest.phase) == editLook(of: phase) {
            conversionHistory.discardLatest()
        }
    }

    private func editLook(of phase: Phase) -> EditLook {
        switch phase {
        case .composing:
            return .none
        case .lattice(let lattice):
            return .lattice(lattice.segments.map { EditLook.Piece(start: $0.readingStart, length: $0.readingLength, text: $0.selected.text) })
        case .selecting:
            let candidate = candidate(in: phase)
            return .list(text: candidate.text, readingCount: candidate.readingCount)
        case .association(let list, let origin):
            return editLook(of: applying(list, to: origin))
        }
    }

    // MARK: - 読みの途中の編集(R-38)

    private static func caretMove(for event: KeyEvent) -> ReadingCaret.Move? {
        guard event.modifiers.isEmpty else { return nil }
        return switch event.key {
        case .left: .left
        case .right: .right
        case .home: .start
        case .end: .end
        default: nil
        }
    }

    /// 入力中に ← か Home を押したら，読みを読みのまま見せ，その中に入力位置を置く．英字入力の英字を打っているあいだと，
    /// 末尾より右へ動かすキーでは始めない(nil)．動かしただけでは読みを変えないので，末尾に戻せば，打っている途中と同じに続けられる
    private func beginReadingCaret(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        guard phase == .composing, !composition.isEmpty, composingStyles.isEmpty, let move = Self.caretMove(for: event) else { return nil }
        var caret = ReadingCaret(reading: composition.conversionReading, empty: newComposition())
        guard caret.move(move) else { return nil }
        alphabetRun = false
        readingCaret = caret
        heldReading = composition
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 読みの途中に入力位置があるあいだのキー．← → Home End で動かし，文字は入力位置に入れ，Backspace は左，Delete は右の 1 文字を消す．
    /// Esc は編集をやめ(直した読みは残す)，打っている途中の表示に戻す．ほかのキーは，直した読み全体に対してふつうに行う(nil を返す)．
    /// Enter では見えている読みのまま確定する
    private func handleReadingCaret(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        guard var caret = readingCaret, phase == .composing else {
            readingCaret = nil
            return nil
        }
        if let move = Self.caretMove(for: event) {
            caret.move(move)
            // 入力位置を動かしたら，英字の続きを終える(動かした先で打つ文字は，前の文字の続きではない)
            alphabetRun = false
            return update(caret, edits: false, context: context)
        }
        let isPlain = event.modifiers.subtracting(.shift).isEmpty
        let command = lookUp(event, context: context)
        switch event.key {
        case .character(let character) where isPlain:
            caret.insert { insert(character, event: event, into: &$0, context: context) }
            return update(caret, edits: true, context: context)
        case _ where command == .deleteBackward:
            guard caret.deleteBackward() else { return KeyResult(handled: true) }
            // 英字を消し切ったら，英字の続きを終える(末尾で消すときと同じ)
            if alphabetRun, !(caret.left.conversionReading.last.map { $0.isASCII && $0.isLetter } ?? false) { alphabetRun = false }
            return update(caret, edits: true, context: context)
        case .delete where event.modifiers.isEmpty:
            return caret.deleteForward() ? update(caret, edits: true, context: context) : KeyResult(handled: true)
        case .left, .right, .home, .end:
            return KeyResult(handled: true)
        case .escape:
            readingCaret = nil
            heldReading = nil
            return KeyResult(handled: true, actions: render(context: context))
        default:
            readingCaret = nil
            return nil
        }
    }

    /// 入力位置の左の読みに 1 文字足す．末尾で打つときと違い，英単語の補正と打ち間違いの直しは行わない(直している途中の読みを動かさない)
    private func insert(_ character: Character, event: KeyEvent, into typed: inout Composition, context: InputContext) {
        let current = settings.current
        let previous = typed.pending.isEmpty ? typed.kana.last : nil
        // 末尾で打つときと同じに，Shift で始めた英字(設定 shiftStartsAlphabet)は，続く英字と「-」を英字のまま入れる
        if current.shiftStartsAlphabet && character.isASCII && character.isLetter && character.isUppercase { alphabetRun = true }
        if alphabetRun, !(character.isASCII && (character.isLetter || character == "-")) { alphabetRun = false }
        if let kana = current.inputStyle.kana(for: event, settings: current) {
            typed.insertKana(kana)
        } else if alphabetRun && character == "-" {
            typed.insertLiteral("-")
        } else if !alphabetRun && (character.isASCII && character.isLetter && character.isLowercase || character == "'" && typed.pending == "n"
                    || character == "-" && SymbolTable.hyphen(after: previous, settings: current) == nil || typed.readsAsRomajiByTable(character)) {
            typed.insertRomaji(character)
        } else if character.isASCII && (character.isLetter || character.isNumber) {
            let width = character.isNumber ? current.numberWidth : current.alphabetWidth
            typed.insertLiteral(width == .fullwidth ? KanaWidth.fullwidthASCII(from: String(character)) : String(character))
        } else {
            typed.insertLiteral((character == "-" ? SymbolTable.hyphen(after: previous, settings: current) : nil)
                                ?? SymbolTable.numberSeparator(for: character, after: previous, settings: current)
                                ?? SymbolTable.text(for: character, profile: context.profile, settings: current))
        }
    }

    /// 動かした(直した)あとの読みに替えて出し直す．右の読みが無くなったら編集を終え，末尾で打っている途中の表示に戻す
    private func update(_ caret: ReadingCaret, edits: Bool, context: InputContext) -> KeyResult {
        if edits {
            // 打ったキーと読みが対応しなくなるので，打ち間違いの訂正・英単語の補正・文節の区切りの記録は捨てる
            composition = newComposition()
            if caret.isAtEnd {
                composition = caret.left
            } else if !caret.reading.isEmpty {
                composition.insertKana(caret.reading)
            }
            readingCorrector.reset()
            corrector.reset()
            forcedBoundaries = []
            isSettled = false
        }
        readingCaret = caret.isAtEnd ? nil : caret
        heldReading = caret.isAtEnd ? nil : composition
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 読みの途中に入力位置があるあいだは，変換も予測も出さず，読みと入力位置だけを見せる
    private func renderReadingCaret() -> [ClientAction] {
        guard let readingCaret else { return [] }
        shownSuggestionPanel = nil
        showsRereadingChip = false
        return [.setMarkedText(MarkedText([.init(readingCaret.displayReading, style: .reading)], caret: readingCaret.offset)), .hideCandidates]
            + predictionUpdate(to: nil)
    }

    // MARK: - その場で打ち直す

    /// 分岐図で注目している文節を消し，その場で読みを打ち直し始める．分岐図でなければ何もしない
    private func beginInlineEdit(context: InputContext) -> KeyResult {
        guard case .lattice(let lattice) = phase else { return KeyResult(handled: true) }
        splitMode = false
        inlineEdit = (lattice.focusedIndex, newComposition(), false)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 打ち直しているあいだのキー．文字は打ち直す読みに足し，Backspace で消し，Esc で打ち直しをやめる(文節を元に戻す)．
    /// ほかのキーは，打ち直した読みに替えて変換してから，分岐図のキーとして行う(nil を返す)．
    /// Space と変換のキーは替えるだけにし，候補は進めない(打ち直した文節の第 1 候補を見せる)．確定のキーも，設定
    /// (segmentEditEnterKeepsConverting)がオンなら替えるだけにする．続けてほかの文節を直せるように，確定はもう 1 度押したときに行う
    private func handleInlineEdit(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        guard var edit = inlineEdit, case .lattice = phase else {
            inlineEdit = nil
            return nil
        }
        let typesText = !event.modifiers.contains(.command) && !event.modifiers.contains(.control) && !event.modifiers.contains(.option)
        // 入力モードを切り替えるキー(かな・英数・半角/全角 など)は，打ち直しを終えずに，打ち直しているあいだの入力だけを切り替える．
        // 文節の中に英字を打てるようにするため．変換と分岐図はそのまま続け，組み立て全体の入力モードは変えない
        if let command = lookUp(event, context: context), [.japaneseMode, .directMode, .toggleMode].contains(command) {
            edit.direct = command == .directMode || (command == .toggleMode && !edit.direct)
            inlineEdit = edit
            return KeyResult(handled: true, actions: render(context: context) + modeIndicator(edit.direct ? .direct : .japanese))
        }
        switch event.key {
        case .character(let character) where typesText && edit.direct:
            edit.typed.insertLiteral(String(character), rawKey: character.isNumber ? character : nil)
            inlineEdit = edit
            return KeyResult(handled: true, actions: render(context: context))
        case .character(let character) where typesText:
            if let kana = settings.current.inputStyle.kana(for: event, settings: settings.current) {
                edit.typed.insertKana(kana)
            } else {
                edit.typed.insertRomaji(character)
            }
            inlineEdit = edit
            return KeyResult(handled: true, actions: render(context: context))
        case .backspace where typesText:
            edit.typed.deleteBackward()
            inlineEdit = edit
            return KeyResult(handled: true, actions: render(context: context))
        case .escape:
            inlineEdit = nil
            return KeyResult(handled: true, actions: render(context: context))
        default:
            let command = lookUp(event, context: context)
            guard finishInlineEdit() else { return KeyResult(handled: true, actions: reset()) }
            let staysConverting = command == .commit && settings.current.segmentEditEnterKeepsConverting
            if command == .nextCandidate || command == .convert || event.key == .space || staysConverting {
                return KeyResult(handled: true, actions: render(context: context))
            }
            return nil
        }
    }

    /// 打ち直した読みに替えて，その文節を変換し直す．ほかの文節の選んだ候補はそのまま．
    /// 打ち直した読みが空なら文節を消す．文節が 1 つも残らなければ false(呼び出し側で組み立てをやめる)
    private func finishInlineEdit() -> Bool {
        guard let edit = inlineEdit, case .lattice(let lattice) = phase, lattice.segments.indices.contains(edit.index) else {
            inlineEdit = nil
            return true
        }
        inlineEdit = nil
        let old = lattice.segments[edit.index]
        let slice = edit.typed.conversionReading
        let reading = composition.conversionReading
        let replacedReading = String(reading.prefix(old.readingStart)) + slice + String(reading.dropFirst(old.readingStart + old.readingLength))
        guard !replacedReading.isEmpty else { return false }
        // 読みを替えたので，打ち間違いの訂正と英単語の補正の記録は捨てる(打ち直した読みのまま確定する)
        composition = newComposition()
        composition.insertKana(replacedReading)
        readingCorrector.reset()
        corrector.reset()
        forcedBoundaries = []
        phase = .lattice(latticeBuilder.replacing(lattice, segmentAt: edit.index, with: slice))
        return true
    }

    /// 打ち直しているあいだの表示．打ち直す文節の位置に打った読みを入れる．分岐図は幹のその文節を打っている読みに差し替えて
    /// 打ち直していると分かる形にし(isEditing)，その文節の枝は打ち直す前の候補を薄く出す．文節ごとの一覧は候補を薄く出す．
    /// 1 打鍵ごとには変換しない(候補は Space・Tab・Enter で変換したときに出す)
    private func renderInlineEdit(_ lattice: SegmentLattice) -> [ClientAction] {
        guard let edit = inlineEdit else { return [] }
        let segments: [MarkedText.Segment] = lattice.segments.enumerated().map { index, segment in
            index == edit.index ? .init(edit.typed.displayReading, style: .reading) : .init(segment.selected.text, style: .converted)
        }
        let note = PanelBuilder.inlineEditNote(replacing: lattice.segments[edit.index].selected.text, key: keyLabel(.nextSegment, in: .converting))
        let caret = lattice.segments.prefix(edit.index).reduce(0) { $0 + $1.selected.text.count } + edit.typed.displayReading.count
        if isSegmentList {
            var panel = PanelBuilder.segmentListPanel(for: lattice, perPage: latticePerPage, showsVariants: settings.current.showsVariantRow,
                                                      reading: composition.conversionReading, detail: emojiName)
            panel.note = note
            panel.isEditing = true
            panel.selectedEntry = nil
            panel.homophone = nil
            panel.associationHint = nil
            return [.setMarkedText(MarkedText(segments, caret: caret)), .showCandidates(panel)]
        }
        var panel = PanelBuilder.latticePanel(for: lattice, perPage: settings.current.branchCandidatesPerPage,
                                              showsVariants: settings.current.showsVariantRow, corrected: nil, detail: emojiName)
        panel.note = note
        panel.associationHint = nil
        if panel.columns.indices.contains(edit.index) {
            var column = panel.columns[edit.index]
            column.text = edit.typed.displayReading
            column.isEditing = true
            column.selectedAlternative = nil
            column.selectedVariant = nil
            column.isUncertain = false
            column.isCorrected = false
            column.preview = nil
            column.usageNote = nil
            column.homophone = nil
            column.sourceName = nil
            column.split = nil
            panel.columns[edit.index] = column
        }
        panel.hintsOnHold = !settings.current.alwaysShowsBranchHints
        panel.conversionID = conversionSerial
        applyTrunk(to: &panel, lattice: lattice)
        return [.setMarkedText(MarkedText(segments, caret: caret)), .showLattice(panel)]
    }

    // MARK: - 連想変換(R-18)

    /// 連想の一覧の 1 ページの語の数．元の出し方(分岐図か一覧)の候補の数に合わせる
    private var associationPerPage: Int {
        if case .association(_, .selecting) = phase { return settings.current.listCandidatesPerPage }
        return latticePerPage
    }

    /// 連想変換のキー．入力中なら変換してから，変換中なら選んでいる文節を，連想の一覧に切り替える．
    /// 連想変換を使わない設定のときは，入力中ならふつうに変換する
    private func associate(context: InputContext) -> KeyResult {
        // 先の枝を丸として出す作りでは，連想変換のキーで先の枝へ入る(連想の語と変換マクロは，それぞれの丸の中に出す)
        if branchStations, phase != .composing, let result = enterBranch(context: context) { return result }
        // 表示項目を減らす設定の分岐図では，1 回目で選んでいる候補の先の枝(語の意味・連想)を開く．2 回目から連想の一覧に移る
        if !branchStations, settings.current.showsFewerItems, !branchDetailShown, case .lattice(let lattice) = phase, inlineEdit == nil, !splitMode,
           !expandedCandidates, !isSegmentList, hasBranchDetail(lattice) {
            branchDetailShown = true
            return KeyResult(handled: true, actions: render(context: context))
        }
        guard associationFinder.isEnabled else {
            return phase == .composing ? convert(withoutLearning: false, context: context) : KeyResult(handled: true)
        }
        if phase == .composing {
            alphabetRun = false
            enterConversion()
            // 入力中から押したときも，変換してから先の枝へ入る
            if branchStations, let result = enterBranch(context: context) { return result }
        }
        if !enterAssociation() {
            pendingNote = associationFinder.hasDictionaries ? PanelBuilder.noAssociationNote : PanelBuilder.noAssociationDictionaryNote
        }
        return KeyResult(handled: true, actions: render(context: context))
    }

    // MARK: - 先の枝(語の意味・連想・変換マクロ)

    /// 先の枝の丸と，その中身(連想の語・マクロの結果)．意味の丸は中身を持たない
    private struct BranchStation {
        var station: BranchDetail.Station
        var list: AssociationList?
    }

    /// 注目している文節で選んでいる候補の，先の枝の丸．機能ごとに独立していて，使える物だけを並べる
    private func stations(for lattice: SegmentLattice) -> [BranchStation] {
        guard branchStations else { return [] }
        var result: [BranchStation] = []
        let text = lattice.focused.selected.text
        let reading = focusedReading(lattice)
        if settings.current.meaningPlacement == .side, homophone(for: lattice) != nil {
            result.append(BranchStation(station: .init(kind: .meaning, title: IndicatorLabels.branchMeaningTitle), list: nil))
        }
        if let associations = associationFinder.find(text: text, reading: reading, includesMacros: false) {
            result.append(BranchStation(station: .init(kind: .association, title: IndicatorLabels.branchAssociationTitle), list: AssociationList(associations)))
        }
        if let macros = associationFinder.macros(text: text, reading: reading) {
            result.append(BranchStation(station: .init(kind: .macro, title: IndicatorLabels.branchMacroTitle), list: AssociationList(macros)))
        }
        return result
    }

    /// 分岐図で先の枝を出せる状態か
    private func latticeForBranch() -> SegmentLattice? {
        guard branchStations, case .lattice(let lattice) = phase, inlineEdit == nil, !splitMode, !expandedCandidates, !isSegmentList else { return nil }
        return lattice
    }

    /// 候補から先の枝へ入る．もう入っていれば次の丸へ移る．先の枝が無ければ nil(呼んだ側が，ほかの動きをする)
    private func enterBranch(context: InputContext) -> KeyResult? {
        guard let lattice = latticeForBranch() else { return nil }
        let count = stations(for: lattice).count
        guard count > 0 else { return nil }
        branchStation = branchStation.map { min($0 + 1, count - 1) } ?? 0
        branchDetailShown = true
        trunkLevel = false
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 先の枝の丸の上にいるあいだの，矢印キーでないキー．矢印キーは navigateTree が受け持つ．
    /// 連想変換のキーと取り消しのキーは候補へ戻る．「意味・連想・マクロへ移動」を矢印でないキーに割り当てていれば，次の丸へ移る．
    /// ほかのキー(Space・Tab など)は，候補へ戻ってから今までどおりに動く(丸の上で Space を押して，選ぶつもりのない中身が入ることを避ける)
    private func performOnBranchStation(_ command: KeymapCommand, context: InputContext) -> KeyResult? {
        guard let current = branchStation else { return nil }
        guard let lattice = latticeForBranch(), stations(for: lattice).indices.contains(current) else {
            branchStation = nil
            return nil
        }
        switch command {
        case .enterBranch:
            branchStation = min(current + 1, stations(for: lattice).count - 1)
        case .associate, .cancel, .undoConversionEdit:
            branchStation = nil
        default:
            branchStation = nil
            return nil
        }
        return KeyResult(handled: true, actions: render(context: context))
    }

    // MARK: - 変換マクロのショートカット

    /// 変換中に，マクロに割り当てたショートカットを押したとき，選んでいる文節の選んでいる候補にそのマクロをかけた結果を，その文節に採る．
    /// 丸の中身を Enter で採ったときと同じで，全文は確定しない．かけた結果が無いとき(元の語と同じなど)は，何もしない．
    /// ショートカットでなければ nil(ふつうの処理に回す)．連想の一覧を見ているときは，一覧を閉じて元の変換に採る
    private func performMacroShortcut(_ event: KeyEvent, context: InputContext) -> KeyResult? {
        let current = settings.current
        guard mode == .japanese, context.profile != .direct, current.conversionMacros, inlineEdit == nil, !splitMode,
              let stroke = KeyStroke(event), let macro = ConversionMacros.macro(for: stroke, in: current.macros) else { return nil }
        var base = phase
        if case .association(_, let origin) = phase { base = origin }
        let word: (text: String, reading: String)
        switch base {
        case .lattice(let lattice):
            word = (lattice.focused.selected.text, focusedReading(lattice))
        case .selecting:
            let chosen = candidate(in: base)
            word = (chosen.text, String(composition.conversionReading.prefix(chosen.readingCount)))
        case .composing, .association:
            return nil
        }
        guard let result = associationFinder.apply(macro, text: word.text, reading: word.reading) else { return KeyResult(handled: true) }
        let associations = Associations(headword: word.text, groups: [AssociationGroup(label: "", words: [result])])
        phase = applying(AssociationList(associations), to: base)
        branchStation = nil
        trunkLevel = treeNavigation
        return KeyResult(handled: true, actions: render(context: context))
    }

    // MARK: - 矢印キーで木をたどる

    /// 木の上の，今いる場所
    private enum TreePlace {
        /// 幹の上(文節)
        case trunk
        /// 文字種の枝の上
        case variant(Int)
        case candidate
        /// 先の枝の丸の上
        case station(Int)
        /// 丸の中身(連想の語・マクロの結果)
        case items(AssociationList, origin: Phase)
    }

    private enum Arrow {
        case up, down, left, right

        var opposite: Arrow {
            switch self {
            case .up: .down
            case .down: .up
            case .left: .right
            case .right: .left
            }
        }
    }

    /// 木をたどる矢印キーか．矢印キーに，候補・文節を移るコマンドか「意味・連想・マクロへ移動」が割り当てられているときだけ
    /// (⇧→ のような修飾キー付きの操作や，矢印キーをほかの操作に割り当てた設定は，そのコマンドのまま動かす)
    private func treeArrow(_ command: KeymapCommand, event: KeyEvent) -> Arrow? {
        guard branchStations, [.nextCandidate, .previousCandidate, .nextSegment, .previousSegment, .enterBranch].contains(command) else { return nil }
        switch event.key {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        default: return nil
        }
    }

    /// 今いる場所．分岐図を路線図の形で出していないとき(表・文節ごとの一覧・区切っているあいだ・打ち直しているあいだ)は nil
    private var treePlace: TreePlace? {
        guard inlineEdit == nil, !splitMode, !expandedCandidates, !isSegmentList else { return nil }
        switch phase {
        case .association(let list, let origin):
            return branchStation == nil ? nil : .items(list, origin: origin)
        case .lattice(let lattice):
            if let branchStation { return .station(branchStation) }
            // 幹の上・文字種・候補を矢印でたどるのは，「意味・連想・マクロへ移動」が割り当てられているときだけ
            guard treeNavigation else { return nil }
            if trunkLevel { return .trunk }
            if case .variant(let index) = lattice.focused.choice { return .variant(index) }
            return .candidate
        case .composing, .selecting:
            return nil
        }
    }

    /// 矢印キーは，表示の向きに効く．上下は縦に並ぶ物(候補・丸の中身)を移り，幹との行き来をする．左右は横に並ぶ物(文節・文字種・先の枝の丸)を移る．
    /// 先の枝は，描く側が左へ出しているとき(branchMirrored)は左へ伸びているので，左右を入れ替える．
    ///
    /// | 今いる場所 | ↑ | ↓ | 枝のある側 | 反対の側 |
    /// |---|---|---|---|---|
    /// | 幹の上 | 文字種へ | 候補へ | (← → で前・次の文節) | |
    /// | 文字種 | 次の文字種(前の候補へ移るキーと同じ．端では動かない) | 幹の上へ | (← → で前・次の文字種．並びは反転しない) | |
    /// | 候補 | 前の候補(先頭なら幹の上) | 次の候補 | 先の枝の最初の丸(無ければその向きの文節) | 選んだ候補のまま幹の上へ |
    /// | 丸 | 候補へ | 中身へ | 次の丸 | 前の丸(最初の丸なら候補へ) |
    /// | 丸の中身 | 前の項目(先頭なら丸へ) | 次の項目 | 次のまとまり | 前のまとまり(最初なら，選んでいる語を採って幹の上へ) |
    ///
    /// 戻る向きの矢印は，選んだものを捨てない．丸の中身を選ばずに出るのは，先頭の項目の ↑ と取り消しのキー
    private func navigateTree(_ arrow: Arrow, event: KeyEvent, context: InputContext) -> KeyResult? {
        guard let place = treePlace else { return nil }
        let toward: Arrow = branchMirrored ? .left : .right
        let done = { KeyResult(handled: true, actions: self.render(context: context)) }
        let stay = KeyResult(handled: true)
        switch place {
        case .trunk:
            guard case .lattice(var lattice) = phase else { return nil }
            switch arrow {
            case .left, .right:
                return moveOrEnterBranch(arrow, toward: toward, event: event, context: context)
            case .down:
                trunkLevel = false
                return done()
            case .up:
                guard settings.current.showsVariantRow, lattice.selectVariant(at: 0) else { return stay }
                trunkLevel = false
                phase = .lattice(lattice)
                return done()
            }
        case .variant(let index):
            guard case .lattice(var lattice) = phase else { return nil }
            switch arrow {
            case .left, .right:
                // 文字種は，枝が左右のどちらへ出ていても左から右へ並ぶ
                guard lattice.selectVariant(at: index + (arrow == .right ? 1 : -1)) else { return stay }
                phase = .lattice(lattice)
                return done()
            case .down:
                // 幹の上へ戻る(候補は先頭に戻る)．どの文字種からでも 1 回で戻る
                // (次の候補へ進む操作は，文字種を 1 つずつ下りるので使わない)
                lattice.selectCandidate(at: 0)
                phase = .lattice(lattice)
                trunkLevel = true
                return done()
            case .up:
                // 前の候補へ移るキー(Ctrl+P など)を続けて押したときと同じく，上の枝の先へ進む
                guard lattice.selectVariant(at: index + 1) else { return stay }
                phase = .lattice(lattice)
                return done()
            }
        case .candidate:
            guard case .lattice(let lattice) = phase else { return nil }
            switch arrow {
            case .down: return moveCandidate(.next, context: context)
            case .up:
                guard case .candidate(0) = lattice.focused.choice else { return moveCandidate(.previous, context: context) }
                trunkLevel = true
                return done()
            case .left, .right:
                // 設定で矢印の動きを選んでいるときは，丸の有無で行き先を変えない
                if settings.current.convertingArrowStyle != .automatic {
                    return moveOrEnterBranch(arrow, toward: toward, event: event, context: context)
                }
                if arrow == toward {
                    if let result = enterBranch(context: context) { return result }
                    return moveSegment(arrow == .right ? .next : .previous, event: event, context: context)
                }
                // 先の枝と反対の向きは，選んだ候補のまま幹の上へ戻る(幹の上の ← → で，ほかの文節へ移れる)
                trunkLevel = true
                return done()
            }
        case .station(let current):
            guard let lattice = latticeForBranch() else {
                branchStation = nil
                return nil
            }
            let stations = stations(for: lattice)
            guard stations.indices.contains(current) else {
                branchStation = nil
                return nil
            }
            switch arrow {
            case .up: branchStation = nil
            case .down:
                // 丸の中身(連想の語・マクロの結果)へ入る．意味の丸には中身が無い
                guard let list = stations[current].list else { return stay }
                phase = .association(list, origin: phase)
            case .left, .right:
                if arrow == toward {
                    branchStation = min(current + 1, stations.count - 1)
                } else {
                    branchStation = current > 0 ? current - 1 : nil
                }
            }
            return done()
        case .items(var list, let origin):
            switch arrow {
            case .down: list.move(by: 1)
            case .up:
                guard list.indexInGroup > 0 else {
                    phase = origin
                    return done()
                }
                list.move(by: -1)
            case .left, .right:
                if arrow == toward {
                    list.moveGroup(by: 1)
                } else {
                    // 最初のまとまりから戻る向きは，選んでいる語をその文節に採って幹の上へ戻る
                    guard list.groupIndex > 0 else { return adoptStationItem(context: context) }
                    list.moveGroup(by: -1)
                }
            }
            phase = .association(list, origin: origin)
            return done()
        }
    }

    /// 幹の上か候補の上での，← →．設定「変換中の矢印キーの動き」(convertingArrowStyle)で行き先を決める．
    /// 常に次の文節へ(segment)は，→ が次の文節，← が前の文節．枝を左へ出していても変わらない(文節は左から右に並ぶ)．
    /// 常に枝へ(branch)は，先の枝のある側(toward)の矢印はいつも先の枝へ入り(丸が無ければ何もしない)，反対の側の矢印は文節を移る(→ は次，← は前)．
    /// 今の動き(automatic)の幹の上は，← → で文節を移る
    private func moveOrEnterBranch(_ arrow: Arrow, toward: Arrow, event: KeyEvent, context: InputContext) -> KeyResult {
        if settings.current.convertingArrowStyle == .branch, arrow == toward {
            return enterBranch(context: context) ?? KeyResult(handled: true)
        }
        return moveSegment(arrow == .right ? .next : .previous, event: event, context: context)
    }

    /// 幹の上にいるあいだの，矢印キーでないキー．文節を移るキーはそのまま動き，幹の上に残る．ほかのキーは，候補へ戻ってから今までどおりに動く
    private func performOnTrunk(_ command: KeymapCommand) {
        guard trunkLevel else { return }
        switch command {
        case .nextSegment, .previousSegment, .firstSegment, .lastSegment, .nextUncertainSegment, .previousUncertainSegment,
             .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8:
            break
        default:
            trunkLevel = false
        }
    }

    /// 先の枝の表示を panel に入れる．丸の上にいれば，その丸の中身の先頭のページも入れる(選ぶ前に中身が見える)
    private func applyBranch(to panel: inout LatticePanel, lattice: SegmentLattice) {
        guard let focused = panel.columns.firstIndex(where: \.isFocused) else { return }
        let stations = stations(for: lattice)
        guard !stations.isEmpty else {
            branchStation = nil
            return
        }
        if let current = branchStation, !stations.indices.contains(current) { branchStation = stations.count - 1 }
        var detail = BranchDetail(stations: stations.map(\.station), current: branchStation)
        if let current = branchStation {
            if let list = stations[current].list { fill(&detail, from: list, selects: false) }
            // 語の意味は，候補にいるあいだと，意味の丸にいるあいだだけ出す
            if stations[current].station.kind != .meaning { panel.columns[focused].homophone = nil }
        }
        panel.associationHint = nil
        panel.detail = detail
    }

    /// 丸の中身(今のまとまりの今のページ)を detail に入れる
    private func fill(_ detail: inout BranchDetail, from list: AssociationList, selects: Bool) {
        let page = list.page(perPage: settings.current.branchCandidatesPerPage)
        detail.items = page.words
        detail.selectedItem = selects ? page.selected : nil
        detail.label = list.group.label
        detail.group = list.groupIndex + 1
        detail.groupCount = list.associations.groups.count
        detail.position = list.indexInGroup - page.selected + 1
        detail.total = list.group.words.count
        detail.pageSize = settings.current.branchCandidatesPerPage
    }

    /// 注目している文節で選んでいる候補に，先の枝に出すもの(語の意味か，連想があることの知らせ)があるか
    private func hasBranchDetail(_ lattice: SegmentLattice) -> Bool {
        homophone(for: lattice) != nil || associationHint(text: lattice.focused.selected.text, reading: focusedReading(lattice)) != nil
    }

    /// 選んでいる文節(一覧なら選んでいる候補)の連想の一覧に切り替える．連想が無ければ false
    private func enterAssociation() -> Bool {
        let base: (text: String, reading: String)
        switch phase {
        case .lattice(let lattice):
            base = (lattice.focused.selected.text, focusedReading(lattice))
        case .selecting:
            let candidate = currentCandidate()
            base = (candidate.text, String(composition.conversionReading.prefix(candidate.readingCount)))
        case .composing, .association:
            return false
        }
        guard let associations = associationFinder.find(text: base.text, reading: base.reading) else { return false }
        phase = .association(AssociationList(associations), origin: phase)
        return true
    }

    /// 連想の一覧を出しているときのコマンド．一覧の中で動く・元の変換に戻るものはここで行う．
    /// ほかのコマンドは，選んでいる語を元の変換の文節に入れてから，ふつうに行う(nil を返す)
    private func performInAssociation(_ command: KeymapCommand, list: AssociationList, origin: Phase, context: InputContext) -> KeyResult? {
        var list = list
        if isInStationItems {
            // 先の枝の丸の中身にいるとき: 先頭の語で前へ進むと，丸の上へ戻る
            if command == .previousCandidate, list.indexInGroup == 0 {
                phase = origin
                return KeyResult(handled: true, actions: render(context: context))
            }
            // 確定のキーと，先頭のまとまりで前のまとまりへ進むキーは，選んでいる語をその文節に採る．全文は確定しない
            if command == .commit || (command == .previousSegment && list.groupIndex == 0) {
                return adoptStationItem(context: context)
            }
        }
        switch command {
        case .nextCandidate: list.move(by: 1)
        case .previousCandidate: list.move(by: -1)
        case .nextCandidatePage: list.movePage(by: 1, perPage: associationPerPage)
        case .previousCandidatePage: list.movePage(by: -1, perPage: associationPerPage)
        case .firstCandidate: list.selectFirst()
        case .lastCandidate: list.selectLast()
        // 左右(と迷う文節へ移るキー)で意味のまとまりを移る
        case .nextSegment, .nextUncertainSegment, .enterBranch: list.moveGroup(by: 1)
        case .previousSegment, .previousUncertainSegment: list.moveGroup(by: -1)
        case .cancel, .backToReading, .associate, .undoConversionEdit:
            // 元の変換に戻る
            phase = origin
            return KeyResult(handled: true, actions: render(context: context))
        default:
            resolveAssociation()
            branchStation = nil
            return nil
        }
        phase = .association(list, origin: origin)
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 先の枝の丸の中身(連想の語・マクロの結果)を選んでいるところか
    private var isInStationItems: Bool {
        guard branchStations, branchStation != nil, case .association(_, .lattice) = phase else { return false }
        return true
    }

    /// 先の枝の丸の中身で選んでいる語を，その文節に採って丸を閉じる．全文は確定しないので，ほかの文節の変換を続けられる．
    /// 矢印で木をたどれる表では幹の上へ戻る(← → でほかの文節へ移れる．もう一度確定のキーを押すと全文を確定する)
    private func adoptStationItem(context: InputContext) -> KeyResult {
        resolveAssociation()
        branchStation = nil
        trunkLevel = treeNavigation
        return KeyResult(handled: true, actions: render(context: context))
    }

    /// 連想の一覧で選んでいる語を元の変換の文節に入れ，連想の一覧を閉じる
    private func resolveAssociation() {
        guard case .association(let list, let origin) = phase else { return }
        phase = applying(list, to: origin)
    }

    /// origin(一覧か文節格子)の選んでいるところを，連想の一覧で選んでいる語にしたもの．
    /// 語は候補に足して選ぶ(元の候補にあればそれを選ぶ)．足した語は学習しない(CandidateOrigin.association)
    private func applying(_ list: AssociationList, to origin: Phase) -> Phase {
        let word = list.selectedWord
        switch origin {
        case .lattice(var lattice):
            var segment = lattice.focused
            if let index = segment.candidates.firstIndex(where: { $0.text == word }) {
                segment.choice = .candidate(index)
            } else {
                segment.candidates.append(Candidate(text: word, readingCount: segment.readingLength, origin: .association))
                segment.choice = .candidate(segment.candidates.count - 1)
            }
            segment.isDecided = true
            lattice.segments[lattice.focusedIndex] = segment
            return .lattice(lattice)
        case .selecting(var selection):
            let base = candidate(in: origin)
            if let index = selection.candidates.firstIndex(where: { $0.text == word && $0.readingCount == base.readingCount }) {
                selection.focus = .candidate(index)
            } else {
                selection.candidates.append(Candidate(text: word, readingCount: base.readingCount, origin: .association))
                selection.annotations.append(nil)
                selection.focus = .candidate(selection.candidates.count - 1)
            }
            return .selecting(selection)
        case .composing, .association:
            return origin
        }
    }

    /// 連想の一覧の表示．入力欄には選んでいる語を入れた文を見せる
    private func renderAssociation(_ list: AssociationList, origin: Phase) -> [ClientAction] {
        switch applying(list, to: origin) {
        case .lattice(let lattice):
            let marked = MarkedText(lattice.segments.enumerated().map { index, segment in
                .init(segment.selected.text, style: index == lattice.focusedIndex ? .focused : .converted)
            })
            if isSegmentList {
                return [.setMarkedText(marked), .showCandidates(PanelBuilder.associationListPanel(for: list, perPage: latticePerPage))]
            }
            var panel = PanelBuilder.associationLatticePanel(for: lattice, list: list, perPage: settings.current.branchCandidatesPerPage)
            panel.hintsOnHold = !settings.current.alwaysShowsBranchHints
            panel.conversionID = conversionSerial
            applyTrunk(to: &panel, lattice: lattice)
            // 先の枝の丸の中身として出す: 丸の並びと，元の候補(候補の列に控えめに出す)を添える
            if branchStations, let current = branchStation, case .lattice(let original) = origin {
                let stations = stations(for: original)
                if stations.indices.contains(current) {
                    var detail = BranchDetail(stations: stations.map(\.station), current: current)
                    fill(&detail, from: list, selects: true)
                    let source = PanelBuilder.latticePanel(for: original, perPage: settings.current.branchCandidatesPerPage)
                    if let column = source.columns.first(where: \.isFocused), let focused = panel.columns.firstIndex(where: \.isFocused) {
                        detail.candidates = column.alternatives
                        detail.selectedCandidate = column.selectedAlternative
                        // 文字種の枝も，候補にいるときと同じに出す(丸の中身へ入っても，幹が上下に動かないように)
                        panel.columns[focused].variants = column.variants
                        if column.variants.count == original.focused.variants.count {
                            panel.columns[focused].variantKeys = original.focused.variants.map(variantKey)
                        }
                    }
                    panel.detail = detail
                }
            }
            return [.setMarkedText(marked), .showLattice(panel)]
        case .selecting(let selection):
            let candidate = candidate(in: .selecting(selection))
            let remainder = String(composition.conversionReading.dropFirst(candidate.readingCount))
            let marked = MarkedText([.init(candidate.text, style: .focused), .init(remainder, style: .reading)])
            let panel = PanelBuilder.associationListPanel(for: list, perPage: settings.current.listCandidatesPerPage)
            return [.setMarkedText(marked), .showCandidates(panel)]
        case .composing, .association:
            return []
        }
    }

    /// 選んでいる候補に連想があるときの知らせ．知らせない設定か，連想が無ければ nil
    private func associationHint(text: String, reading: String) -> AssociationHint? {
        guard settings.current.showsAssociationHint, associationFinder.hasDictionaries,
            associationFinder.find(text: text, reading: reading, includesMacros: false) != nil else { return nil }
        return PanelBuilder.associationHint(key: keyLabel(.associate, in: .converting))
    }

    /// 分岐図の先頭の文節だけを確定し，残りの文節は選んだ候補のまま変換を続ける．文節が 1 つなら全体を確定する
    private func commitFirstSegment(context: InputContext) -> KeyResult {
        guard case .lattice(var lattice) = phase, lattice.segments.count > 1 else { return KeyResult(handled: true, actions: commitAll()) }
        // 直した語を，後ろの語が分かるうちに記録する
        correctionRecorder?.beginCommit()
        recordCorrections(shown: shownPieces(for: lattice), committed: Self.pieces(of: lattice), in: 0..<lattice.segments[0].readingLength)
        // 次の文節が決まっていないので，まとまりでは学ばせない
        let holds = usesContextLearning && !isSettledCorrection(lattice.segments[0], in: lattice)
        let first = lattice.segments.removeFirst()
        shownLattice = nil
        if first.selected.isLearnable {
            if holds { converter.didCommitWithoutLearning(first.selected) } else { converter.didCommit(first.selected) }
        }
        usage?.record(.committed(changedSegments: first.choice == .candidate(0) ? 0 : 1, viaConversion: true))
        composition.dropReadingPrefix(first.readingLength)
        for index in lattice.segments.indices { lattice.segments[index].readingStart -= first.readingLength }
        lattice.focusedIndex = max(lattice.focusedIndex - 1, 0)
        forcedBoundaries = forcedBoundaries.map { $0 - first.readingLength }.filter { $0 > 0 }
        // 確定した文節で読みの先頭が変わるので，打ち間違いの訂正と英字に戻す手がかりは捨てる
        readingCorrector.reset()
        corrector.reset()
        convertedFromEnglish = nil
        // 再変換の一部を確定したので，Esc で元の文字に戻すと確定した部分と重なる．元の文字には戻さない
        reconverting = nil
        otherReadings = []
        phase = .lattice(lattice)
        return KeyResult(handled: true, actions: [.commit(spaced(Self.pieces(of: first.selected)))] + render(context: context))
    }

    /// 文節を数字で区切っているときのキー．数字で区切り，Esc でやめる．ほかのキーは区切るのをやめてからふつうに処理する(nil)
    private func handleSplit(_ event: KeyEvent, lattice: inout SegmentLattice, context: InputContext) -> KeyResult? {
        splitMode = false
        switch event.key {
        case .character(let character) where character.wholeNumberValue != nil && event.modifiers.isEmpty:
            // 数字で選んだ位置で区切る．区切ったあとは前の文節に注目したまま
            let positions = focusedSplit(lattice).positions
            if let number = character.wholeNumberValue, positions.indices.contains(number - 1) {
                let builder = latticeBuilder
                lattice = builder.resize(lattice, segmentAt: lattice.focusedIndex, to: positions[number - 1], reading: composition.conversionReading)
            }
            phase = .lattice(lattice)
            return KeyResult(handled: true, actions: render(context: context))
        case .escape:
            phase = .lattice(lattice)
            return KeyResult(handled: true, actions: render(context: context))
        default:
            return nil
        }
    }

    /// 分岐図の番号キー．番号で選んだら，まだ選んでいない迷う文節へ進む．残っていなければ確定する(1 回の判断で済ませる)．
    /// 番号キーでなければ nil
    private func selectInLattice(_ character: Character, lattice: inout SegmentLattice, context: InputContext) -> KeyResult? {
        guard let number = numberKey(character) else { return nil }
        // 並べ替えて出し直した直後の番号は，出し直す前の並びを見て押したものとみなす(見ていた候補と違う候補を選ばない)
        let seen = reordered.flatMap { shown -> String? in
            guard now() - shown.at < .milliseconds(DefaultSettings.numberKeyReactionMilliseconds), shown.start == lattice.focused.readingStart,
                  shown.length == lattice.focused.readingLength, number <= latticeNumberPerPage, shown.texts.indices.contains(number - 1),
                  case .candidate(let index) = lattice.focused.choice, index < latticeNumberPerPage else { return nil }
            return shown.texts[number - 1]
        }
        guard seen.map({ lattice.select(text: $0) }) ?? false || lattice.select(number: number, perPage: latticeNumberPerPage) else { return nil }
        reordered = nil
        branchStation = nil
        trunkLevel = false
        // 表から選んだら表を閉じ，分岐図に戻って次の文節へ進む
        expandedCandidates = false
        return KeyResult(handled: true, actions: advance(after: lattice, context: context))
    }

    /// 分岐図で文節の候補を選んだあと，まだ選んでいない迷う文節へ進む．残っていなければ確定する
    private func advance(after chosen: SegmentLattice, context: InputContext) -> [ClientAction] {
        var lattice = chosen
        guard let next = lattice.segments.indices.first(where: { !lattice.segments[$0].isConfident && !lattice.segments[$0].isDecided }) else {
            phase = .lattice(lattice)
            return commitAll()
        }
        lattice.focusedIndex = next
        phase = .lattice(lattice)
        return render(context: context)
    }

    /// 入力メニューの「再変換」．再変換のキーと同じく，確定した直後なら確定する前の変換に戻し，そうでなければ入力先の選んでいる文字を求める
    /// (入力先を読めるのはアプリ側なので，読んだ文字は reconvert に渡してもらう)．組み立て中と，IME を使わないアプリでは何もしない．
    /// 英数のときも使える．選んでいる文字を変換し直せたときだけ，日本語にする(reconvertInField)
    public func requestReconversion(context: InputContext) -> [ClientAction] {
        guard !context.isSecure else { return leaveForSecureField() }
        return inField(context) {
            withReading {
                guard context.profile != .direct, !isComposing, !isPaletteOpen else { return [] }
                undoingCommit = undoableCommit
                undoableCommit = nil
                defer { undoingCommit = nil }
                let undone = undoCommit(.conversion, context: context)
                return undone.handled ? undone.actions : [.requestReconversion]
            }
        }
    }

    /// 再変換．入力先で選んでいる確定済みの文字(text)を読みに戻して変換し，分岐図か一覧を出す．
    /// 読み(reading)はアプリ側が OS の機能で求めて渡す．渡されなければ transcriber で求める．どちらも無ければ，かなだけの文字はその文字を読みにし，
    /// ほかの文字は同梱の辞書から求める(surfaceReadings)．
    /// 読みが求められない・長すぎる・かなも漢字も無い・組み立て中なら何もしない(アプリ側は，始まらなければキーをアプリに渡す)．Esc で元の文字に戻す(reconverting)
    public func reconvert(_ text: String, reading given: String? = nil, transcriber: (any ReadingTranscribing)? = nil,
                          context: InputContext) -> [ClientAction] {
        guard !context.isSecure else { return leaveForSecureField() }
        return inField(context) { reconvertInField(text, reading: given, transcriber: transcriber, context: context) }
    }

    private func reconvertInField(_ text: String, reading given: String?, transcriber: (any ReadingTranscribing)?, context: InputContext) -> [ClientAction] {
        withReading {
            undoableCommit = nil
            guard !hasComposition, !text.isEmpty, text.count <= DefaultSettings.maximumReconversionLength, ReconvertibleText.contains(text) else { return [] }
            let supplied = KanaWidth.hiragana(from: given ?? transcriber?.reading(of: text) ?? text)
            // OS の読みがかなでない(読みを求められない)ときは，同梱の辞書から求める
            let readings = Self.isKanaReading(supplied) ? [SurfaceReading(reading: supplied)]
                : surfaceReadings?.readings(of: text, after: context.precedingText ?? "") ?? []
            guard let first = readings.first, !first.reading.isEmpty, first.reading.count <= DefaultSettings.maximumReconversionLength else { return [] }
            // 英数のとき(入力メニューから)は，候補を選ぶキーが効くよう日本語にする
            let modeActions: [ClientAction] = mode == .direct ? [.selectMode(.japanese)] : []
            mode = .japanese
            composition = newComposition()
            insertReading(first.reading)
            if !Self.isKanaReading(supplied) {
                // 選んだ文字そのものを 1 番目に置く(ほかの候補を選びに来ているので，何を選び直しているかを見せる)．
                // ほかの読みの候補も並べる
                let reading = composition.conversionReading
                sentenceKeptInConversion = (Candidate(text: text, readingCount: reading.count, origin: .sentencePart, words: first.words), reading)
                otherReadings = readings.dropFirst().map(\.reading).filter { $0.count <= DefaultSettings.maximumReconversionLength }
            }
            let result = convert(withoutLearning: false, context: context)
            // 変換に入れなかった(読みのまま)ときも，Esc で元の文字に戻せるようにする
            reconverting = text
            return modeActions + result.actions
        }
    }

    /// かなだけの読みか
    private static func isKanaReading(_ reading: String) -> Bool {
        !reading.isEmpty && reading.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0 == "ー" }
    }

    /// 読みを組み立て中の文字に入れる．英数字と記号は，打ったときと同じく，かなでない字として入れる
    private func insertReading(_ reading: String) {
        var rest = reading[...]
        while let first = rest.first {
            let isKana = Self.isKanaReading(String(first))
            let part = rest.prefix { Self.isKanaReading(String($0)) == isKana }
            if isKana { composition.insertKana(String(part)) } else { composition.insertLiteral(String(part)) }
            rest = rest.dropFirst(part.count)
        }
    }

    /// 候補のウィンドウをマウスで押した．キーで同じことをしたときと同じに動く:
    /// 分岐図の幹は文節を選び(←→)，枝は番号キーで選んだのと同じ(迷う文節へ進むか確定)，一覧の行は選んで確定する(番号 → Enter)．
    /// 押した対象が今の状態に無ければ何もしない
    public func choose(_ target: PointerTarget, context: InputContext) -> [ClientAction] {
        listUntouched = false
        shownScoring = nil
        guard !context.isSecure else { return leaveForSecureField() }
        return inField(context) { chooseInField(target, context: context) }
    }

    private func chooseInField(_ target: PointerTarget, context: InputContext) -> [ClientAction] {
        withReading {
            undoableCommit = nil
            branchStation = nil
            trunkLevel = false
            let baseline = editBaseline(command: nil)
            defer { trackConversionEdit(from: baseline) }
            return pick(target, context: context)
        }
    }

    private func pick(_ target: PointerTarget, context: InputContext) -> [ClientAction] {
        if inlineEdit != nil, !finishInlineEdit() { return reset() }
        switch (phase, target) {
        case (.composing, .entry(let index)) where showsRereadingChip:
            guard let entries = rereading.focused?.entries, entries.indices.contains(index) else { return [] }
            rereading.choose(entries[index])
            return renderRereading(context: context)
        case (.lattice(var lattice), .segment(let index)):
            guard lattice.segments.indices.contains(index) else { return [] }
            lattice.focusedIndex = index
            phase = .lattice(lattice)
            return render(context: context)
        case (.lattice(var lattice), .alternative(let index)):
            guard lattice.select(number: index + 1, perPage: latticePerPage) else { return [] }
            return advance(after: lattice, context: context)
        case (.lattice(var lattice), .variant(let index)):
            guard lattice.selectVariant(at: index) else { return [] }
            return advance(after: lattice, context: context)
        case (.lattice(var lattice), .entry(let index)):
            // 文節ごとの一覧と表の候補．分岐図の下の枝と同じに選ぶ(表は閉じる)
            guard lattice.select(number: index + 1, perPage: latticePerPage) else { return [] }
            expandedCandidates = false
            return advance(after: lattice, context: context)
        case (.lattice(var lattice), .listVariant(let index)):
            guard let variant = segmentVariantIndex(ScriptVariant.allCases.indices.contains(index) ? ScriptVariant.allCases[index] : nil, in: lattice.focused),
                  lattice.selectVariant(at: variant) else { return [] }
            return advance(after: lattice, context: context)
        case (.selecting, .entry(let index)):
            guard selectByNumber(index + 1, perPage: listPerPage) else { return [] }
            return commitAll()
        case (.selecting(var selection), .listVariant(let index)):
            guard ScriptVariant.allCases.indices.contains(index), ScriptVariant.allCases[index].apply(to: composition) != nil else { return [] }
            selection.focus = .variant(ScriptVariant.allCases[index])
            phase = .selecting(selection)
            return commitAll()
        case (.selecting, .comment(let index)):
            // 一覧の行を選び，その候補をコメントに置き換えて確定する
            guard selectByNumber(index + 1, perPage: listPerPage), case .selecting(var selection) = phase, case .candidate(let focused) = selection.focus,
                  let replaced = Self.commentCandidate(for: selection.candidates[focused], prefix: selection.shownPrefix) else { return [] }
            selection.candidates[focused] = replaced
            phase = .selecting(selection)
            return commitAll()
        case (.lattice(var lattice), .comment(let index)):
            // 下の枝の候補を選び，その文節をコメントに置き換える(番号キーで選んだのと同じに進む)
            guard lattice.select(number: index + 1, perPage: latticePerPage), case .candidate(let chosen) = lattice.focused.choice,
                  let replaced = Self.commentCandidate(for: lattice.focused.selected, prefix: "") else { return [] }
            lattice.segments[lattice.focusedIndex].candidates[chosen] = replaced
            expandedCandidates = false
            return advance(after: lattice, context: context)
        default:
            return []
        }
    }

    /// 組み立て中の文字として今見えている語(変換していれば選んでいる候補，していなければ読み)
    private var shownText: String {
        switch phase {
        case .lattice(let lattice): return lattice.text
        case .selecting(let selection):
            if case .candidate(let index) = selection.focus, selection.candidates.indices.contains(index) { return selection.candidates[index].text }
            return composition.displayReading
        default: return composition.displayReading
        }
    }

    /// 候補をユーザー辞書のコメントに置き換えた候補．読みの長さはそのまま．prefix は候補の頭の一覧に出さない字(前の文節)で，残す．
    /// コメントが無ければ nil
    private static func commentCandidate(for candidate: Candidate, prefix: String) -> Candidate? {
        guard let comment = candidate.comment, !comment.isEmpty else { return nil }
        let kept = !prefix.isEmpty && candidate.text.hasPrefix(prefix) ? prefix : ""
        return Candidate(text: kept + comment, readingCount: candidate.readingCount, origin: .userDictionary)
    }

    /// 注目している文節の読み
    private func focusedReading(_ lattice: SegmentLattice) -> String {
        String(composition.conversionReading.dropFirst(lattice.focused.readingStart).prefix(lattice.focused.readingLength))
    }

    /// 注目している文節を区切れる位置で分けたもの．意味のある切れ目(「問題｜が｜ある」)だけにし，1 文字ずつは ⇧←→ に任せる．
    /// 切れ目が無い文節では positions が空(区切る状態に入らない)
    private func focusedSplit(_ lattice: SegmentLattice) -> SegmentSplitter.Split {
        let reading = focusedReading(lattice)
        let converter = converter
        return SegmentSplitter.split(
            shown: lattice.focused.selected.text, reading: reading,
            candidates: { part in converter.dictionaryCandidates(for: part).filter { $0.readingCount == part.count }.map(\.text) },
            words: converter.segmentationWords(for:))
    }

    /// エディタとターミナルでライブ変換を控えめにするか(R-06．設定)
    private var codeRestraintApplies: Bool {
        settings.current.restrainsLiveConversionInCode && (profile == .programming || profile == .terminal)
    }

    /// 読みの末尾が英数字か(識別子を打っている途中)
    private var readingEndsWithAlphanumeric: Bool {
        composition.pending.isEmpty && composition.kana.last.map(Composition.isAlphanumeric) == true
    }

    /// ライブ変換を控え，読みのまま見せるか(R-06)．打鍵が止まるまでと，英数字を打っているあいだ
    private var holdsLiveConversionForCode: Bool {
        codeRestraintApplies && (!isSettled || readingEndsWithAlphanumeric)
    }

    private func composingMarkedText() -> MarkedText {
        if let heldReading, heldReading == composition {
            // 全文を読みに戻したあとは，読みを変えるまで読みのまま見せる(もう一度 Space を押したら，前の Space と同じ文を 1 番目にする)
            return MarkedText([.init(composition.displayReading, style: .reading)])
        }
        if let declinedReading, declinedReading == composition { return MarkedText([.init(declinedText, style: .reading)]) }
        sentenceKeptInConversion = nil
        if let accepted = acceptedPrediction, accepted.composition == composition {
            // 予測で補った読みは，読みを変えるまで予測の語句で見せる(ライブ変換がオフでも，選んだ語句が見える)
            return MarkedText([.init(accepted.candidate.text, style: .converted)])
        }
        if let correction = corrector.active {
            let prefix = livePrefix(upTo: correction.kanaStart)
            lastPrefix = (String(composition.kana.prefix(correction.kanaStart)), prefix)
            return MarkedText([
                .init(prefix, style: .converted),
                .init(correction.word, style: .correction),
                .init(corrector.followingReading(in: composition).displayReading, style: .reading),
            ])
        }
        guard settings.current.liveConverts(readingLength: liveReadingLength), !holdsLiveConversionForCode else {
            // 打ち間違いを直した読みは，直したかなだけを点線の下線にする
            if let changed = correctedRange(of: \.kana) {
                let kana = Candidate(text: composition.kana, readingCount: composition.kana.count, origin: .variant(.hiragana))
                return MarkedText(Self.markedSegments(CorrectedSpan.pieces(of: kana, reading: composition.kana, changed: changed), otherwise: .reading)
                    + [.init(composition.pending, style: .reading)])
            }
            // エディタとターミナルで控えているあいだも，前に止まったときに変換して見せた読み(今の読みの先頭)はかなに戻さない．
            // 続けて打った分だけを読みのまま足す(打つたびに全文がかなと漢字で入れ替わってちらつかない)．
            // 英数字を打っているあいだは，Enter で読みのまま確定するので，見せ方も読みのままにする
            if codeRestraintApplies, !readingEndsWithAlphanumeric, let settled = settledLive, !settled.reading.isEmpty, composition.kana.hasPrefix(settled.reading),
               settings.current.liveConverts(readingLength: liveReadingLength) {
                return MarkedText([
                    .init(settled.candidate.text, style: .converted),
                    .init(String(composition.kana.dropFirst(settled.reading.count)) + composition.pending, style: .reading),
                ])
            }
            return MarkedText([.init(composition.displayReading, style: .reading)])
        }
        // ローマ字の途中(「ky」など)は変換せず，かなになった部分だけを変換して見せる．
        // 打鍵が止まったら，打ち切ればかなになる末尾の「n」も「ん」として変換して見せる(Enter で確定する文と同じにする．「にほn」→ 日本)．
        // 打っているあいだは続きで読みが変わる(「にほn」+「a」→ にほな)ので，「n」のまま見せる
        let finalizesPending = isSettled && composition.isSettled
        let reading = finalizesPending ? composition.conversionReading : composition.kana
        let pending = finalizesPending ? "" : composition.pending
        if !forcedBoundaries.isEmpty, !readingCorrector.isApplied {
            // 区切りを入れたところで分けて変換し，文節ごとに下線を分けて見せる
            var segments: [MarkedText.Segment] = []
            var start = 0
            for end in (forcedBoundaries.sorted() + [reading.count]) where end > start && end <= reading.count {
                let piece = String(reading.dropFirst(start).prefix(end - start))
                segments.append(.init(bestWholeCandidate(for: piece)?.text ?? piece, style: .converted))
                start = end
            }
            lastPieces = (reading, forcedBoundaries, segments.map(\.text).joined())
            return MarkedText(segments + [.init(pending, style: .reading)])
        }
        let rule = LiveConversionRule()
        var best = bestWholeCandidate(for: reading)
        if missedConversion() {
            return MarkedText([
                .init(pendingLiveText(for: reading), style: .converted),
                .init(pending, style: .reading),
            ])
        }
        if isSettled {
            if let candidate = best { rereading.prune(for: candidate, reading: reading) }
            best = best.map { applyingReplacements(to: $0, reading: reading) }
            settledLive = best.map { ($0, reading) }
        } else if let candidate = best {
            var steady = rule.stabilized(candidate, reading: reading, settled: settledLive)
            if steady.text != candidate.text {
                // 先頭を前に見せた文に合わせた文は，エンジンが出した候補ではない(そのまま学習に渡すと，見えている文と違う語を学ぶ)
                steady.origin = .combined
                steady.learnedParts = []
            }
            best = applyingReplacements(to: steady, reading: reading)
        }
        // 前に止まったときに変換して見せた読み(今の読みの先頭)は，打ち続けてもかなに戻さない
        let converted = settledLive.flatMap { reading.hasPrefix($0.reading) ? $0.reading.count : nil } ?? 0
        let shown = best.map { rule.display(of: $0, reading: reading, settled: isSettled, convertedLength: converted) } ?? reading
        let held = best.flatMap { rule.heldTail(of: $0, reading: reading, convertedLength: converted) }
        lastLive = ShownSentence(candidate: best, shown: shown, reading: reading, held: held)
        if ZenzaiTrace.isEnabled { ZenzaiTrace.note("display \(isSettled ? "settled" : "typing") \(reading.count) held=\(held != nil) \(shown)") }
        // 打ち間違いを直した読みは，直した語句だけを点線の下線にする．どこを直したかが分かるように
        if readingCorrector.isApplied {
            let candidate = best ?? Candidate(text: reading, readingCount: reading.count, origin: .variant(.hiragana))
            let pieces = correctedRange(of: \.kana).map {
                CorrectedSpan.aligning(CorrectedSpan.pieces(of: candidate, reading: reading, changed: $0), to: shown)
            } ?? [CorrectedSpan.Piece(shown, isCorrected: true)]
            return MarkedText(Self.markedSegments(pieces, otherwise: .converted) + [.init(pending, style: .reading)])
        }
        // 読み直しで変換が分かれた所に下線を付ける．割れが無ければ今までどおり 1 つの区間のまま
        if isSettled, pending.isEmpty, let parts = rereading.segments(reading: reading, shown: shown, focuses: false) { return MarkedText(parts.segments) }
        return MarkedText([
            .init(shown, style: .converted),
            .init(pending, style: .reading),
        ])
    }

    /// 打ち間違いを直して見せている読みのうち，直した部分(読みの先頭からの文字数)．直していなければ nil．
    /// reading は比べる読み(ライブ変換の表示は kana，変換は conversionReading)
    private func correctedRange(of reading: KeyPath<Composition, String>) -> Range<Int>? {
        guard readingCorrector.isApplied, let typed = readingCorrector.typedComposition(from: composition) else { return nil }
        return CorrectedSpan.changedRange(from: typed[keyPath: reading], to: composition[keyPath: reading])
    }

    /// 直した部分は補正の下線，そのほかは style にする
    private static func markedSegments(_ pieces: [CorrectedSpan.Piece], otherwise style: MarkedText.Style) -> [MarkedText.Segment] {
        pieces.map { .init($0.text, style: $0.isCorrected ? .correction : style) }
    }
}

extension InputSession {
    fileprivate static let fullwidthSpace = "\u{3000}"
    fileprivate static let zSymbolKeys: Set<Character> = [".", ",", "/", "[", "]"]

    fileprivate func numberKey(_ character: Character) -> Int? {
        guard settings.current.numberKeySelection, let value = character.wholeNumberValue, (1...9).contains(value) else { return nil }
        return value
    }
}

