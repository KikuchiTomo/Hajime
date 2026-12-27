/// 設定の既定値と，コードの中で使う上限などの値の置き場所(docs/dev/GUIDELINES.md)．
public enum DefaultSettings {
    /// 既定の設定．項目ごとの既定値は Settings に書いてある
    public static let settings = Settings()

    // R-06，R-07: 既定でプロファイルを割り当てるアプリ
    public static let terminalRules: [ProfileRule] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "dev.warp.Warp",
        "io.alacritty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "windowsterminal.exe",
        "cmd.exe",
        "powershell.exe",
        "pwsh.exe",
        "conhost.exe",
        "wezterm-gui.exe",
        "alacritty.exe",
    ].map { ProfileRule(applicationPrefix: $0, profile: .terminal) }

    /// バージョン 24 で足した，既定でプロファイルを割り当てるアプリ．前から使っている人の保存した一覧にも足す(ProfileRulesUpgrade)．
    /// 名前が広く知られていて確かなものだけを入れる．日本語の文書も書くテキストエディター(Notepad++ など)は，記号が半角になると困るので入れない
    public static let addedProfileRules: [ProfileRule] = [
        "co.zeit.hyper",
        "org.tabby",
        "mintty.exe", // Git Bash，Cygwin
        "ttermpro.exe", // Tera Term
        "putty.exe",
        "rlogin.exe",
        "hyper.exe",
        "tabby.exe",
    ].map { ProfileRule(applicationPrefix: $0, profile: .terminal) } + [
        "com.vscodium",
        "org.gnu.Emacs",
        "code - insiders.exe",
        "vscodium.exe",
        "windsurf.exe",
        "studio64.exe", // Android Studio
        "phpstorm64.exe",
        "rubymine64.exe",
        "rustrover64.exe",
        "datagrip64.exe",
        "eclipse.exe",
        "gvim.exe",
        "emacs.exe",
    ].map { ProfileRule(applicationPrefix: $0, profile: .programming) }

    public static let programmingRules: [ProfileRule] = [
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.jetbrains.",
        "com.google.android.studio",
        "dev.zed.Zed",
        "com.apple.dt.Xcode",
        "com.sublimetext.",
        "org.vim.MacVim",
        "com.panic.Nova",
        "code.exe",
        "cursor.exe",
        "devenv.exe",
        "idea64.exe",
        "pycharm64.exe",
        "rider64.exe",
        "clion64.exe",
        "webstorm64.exe",
        "goland64.exe",
        "zed.exe",
        "sublime_text.exe",
    ].map { ProfileRule(applicationPrefix: $0, profile: .programming) }

    /// 日本語入力と英数入力を切り替えたときに，入力位置の近くにモードを出すか(Settings.showsModeIndicator)．
    /// macOS は自分でも入力位置の下に入力ソースの表示を出すので，2 つ並ばないように出さない
    #if os(macOS)
    public static let showsModeIndicator = false
    #else
    public static let showsModeIndicator = true
    #endif

    /// 手書き入力を使うか(Settings.handwriting)．Linux は認識に別のパッケージ(Zinnia と日本語のモデル)が要るので使わない
    #if os(Linux)
    public static let handwriting = false
    #else
    public static let handwriting = true
    #endif

    /// 英数のときと IME を使わないアプリでも，パレット・単語の登録・入力メニューなどのキーを受け取るか(R-06)．
    /// Windows と Linux では Ctrl+Alt と Ctrl+ファンクションキーをアプリがよく使うので，受け取らずにアプリへ渡す
    /// (英数の状態に書いた行は，利用者が決めたキーなので受け取る)．macOS の ⌃⌥ はアプリのショートカットとほとんど重ならない
    #if os(macOS)
    public static let takesToolKeysInDirectMode = true
    #else
    public static let takesToolKeysInDirectMode = false
    #endif

    /// Linux のアプリ．名前は，GNOME Shell の拡張(Wayland の app_id か X11 の WM_CLASS)，Fcitx 5，IBus から届くもの．
    /// 本物のデスクトップで届いたか，アプリのソースで確かめた名前だけを，小文字で入れる(ProfileRule.isShown が小文字で比べる)．
    /// Ghostty と VS Code は，macOS と同じ名前(com.mitchellh.ghostty，com.microsoft.VSCode)でも届くので，ここには入れない．
    /// macOS と Windows の設定の画面には出さない(ProfileRule.isShown．Linux と Windows の画面の分け方は apps/windows/crates/settings/src/list.rs)
    public static let linuxTerminalRules: [ProfileRule] = [
        "gnome-terminal-server",
        "org.gnome.terminal",
        "org.gnome.ptyxis",
        "org.gnome.console",
        "org.kde.konsole",
        "konsole",
        "kitty",
        "alacritty",
        "foot",
        "xterm",
        "terminator",
        "tilix",
        "xfce4-terminal",
        "lxterminal",
        "mate-terminal",
        "qterminal",
        "org.wezfurlong.wezterm",
        "org.kde.yakuake", // Wayland
        "yakuake", // X11
        "guake",
        "urxvt",
        "st-256color",
    ].map { ProfileRule(applicationPrefix: $0, profile: .terminal) }

    public static let linuxProgrammingRules: [ProfileRule] = [
        "code",
        "org.gnome.builder",
        "org.kde.kate",
        "geany",
        "gvim",
        "emacs",
    ].map { ProfileRule(applicationPrefix: $0, profile: .programming) }

    public static let linuxApplications = Set((linuxTerminalRules + linuxProgrammingRules).map(\.applicationPrefix))

    /// 入力先の種類の記録(TargetLog)に残す数．新しいものから数える
    public static let maximumTargetRecords = 8
    /// 入力先のウィンドウのクラス名として受け取る長さの上限(Windows のクラス名の上限と同じ)
    public static let maximumWindowClassLength = 256

    /// ゲームを見分けて，入力先を移したときに英数のモードにするか(Settings.autoDirectModeInGames)
    public static let autoDirectModeInGames = true
    /// 自動で英数にするゲームで，入力していないときに Enter か Esc を押したら英数のモードに戻すか(Settings.returnsToDirectInGames)
    public static let returnsToDirectInGames = true
    /// 既知のゲームの実行ファイルの名前(小文字)．入力欄の無いあいだも IME を切らない版があるもの(GameDetector)．
    /// 除外設定の決まり(Settings.profileRules)とは別に持つので，保存済みの設定にも届く
    public static let knownGameApplications: [String] = [
        "minecraft.windows.exe",
        "robloxplayerbeta.exe",
    ]
    /// 実行ファイルの名前だけでは決まらない既知のゲームの，実行ファイルの名前とウィンドウのクラス名の組(GameDetector)．
    /// Minecraft Java 版は 26.1 より前，入力欄の無いあいだも IME を切らない．GLFW でウィンドウを作り，そのクラス名は GLFW30
    public static let knownGameWindows: [GameDetector.KnownWindow] = [
        GameDetector.KnownWindow(application: "javaw.exe", windowClass: "GLFW30"),
        GameDetector.KnownWindow(application: "java.exe", windowClass: "GLFW30"),
    ]

    /// 候補一覧に一度に出す数．番号キーの 1〜9 に対応させる
    public static let candidatesPerPage = 9
    /// 候補を表に広げたとき(KeymapCommand.expandCandidates)の列の数．1 列の行の数は一覧の候補の数(9 なら 9 行 × 4 列で 36 件)
    public static let candidateGridColumns = 4
    /// エンジンに求める候補の数
    public static let engineCandidateCount = 20
    /// 文字 n-gram の言語モデル(CharacterNGramModel)の点数に掛ける重みと，並べ直す文全体の候補の数．
    /// Zenzai を使わない変換で，辞書のコスト(対数)の上位の候補に 重み × 言語モデルの点数(対数) を足して並べ直す．
    /// 2026-12-11 の計測(Linux，Tatoeba 8 万文と Wikipedia 100 万文から作った 4-gram のデータ，表記の違いを許した正解率)．
    /// Tatoeba 1,959 文は重み 0 で 87.3%，0.3 で 91.2%，0.6 で 92.2%，1.0 で 92.8%．AJIMEE-Bench 200 文は 0 で 51.5%，0.6 で 63.5%，1.0 で 62.5%
    /// (ここまで Wikipedia 30 万文のデータ)．100 万文のデータでは重み 1.0 で 93.0% と 67.0%．変換の時間の中央値は変わらない(13.5 ミリ秒)
    public static let languageModelWeight: Float = 1.0
    public static let languageModelCandidateCount = 64
    /// 1 番目になる候補が辞書の 1 語だけのときに，辞書の値に足す言語モデルの点の重み(languageModelWeight の代わりに使う)．
    /// 1 語だけの入力には前後の語が無い．文字の並びの点は「その文字で始まる文」の出やすさなので，送り仮名の無い語(「作」)や
    /// カタカナの語(「シル」)が，辞書でいちばん出やすい語(「作る」「知る」)より上になる．そこで，1 語の候補どうしは辞書の値を重く見て比べる．
    /// 0 にはしない(辞書の値が高すぎる固有名詞を言語モデルが下げているので，切るとそれらが上に来る)．
    /// 2026-12-12 の計測(Linux，よく使う 4,348 の読みを 1 語ずつ変換，正解と完全に同じ．singleWordPhraseEndWeight は 0):
    /// 重み 1.0 で 91.3%，0.25 で 93.1%(直った 108，壊れた 31)．重み 0 は 直った 154，壊れた 91，0.5 は 直った 62，壊れた 15(候補の値からの見積もり)
    public static let singleWordLanguageModelWeight: Float = 0.25
    /// 1 番目になる候補が辞書の 1 語だけのときに足す，「候補のすぐあとで句が終わる」もっともらしさ
    /// (次の字が singleWordPhraseEnds のどれかである確率の対数)の重み．
    /// 言語モデルの点は「その文字で始まる文」の出やすさなので，続きのある語と頭の字が同じ候補(「学ぶ」に対する「学」)は，重みを下げても上に来る．
    /// そこで句が終わるかを足して，言い切りの形を選ぶ．
    /// 2026-12-12 の計測(Linux，同じ 4,348 の読み): 重み 0 で 93.1%，0.5 で 93.9%(直った 60，壊れた 23．重みを下げる前の 91.3% からは 直った 157，壊れた 43)．
    /// 候補の値からの見積もりでは 0.25 で 93.7%，0.75 で 93.3%，1.0 で 92.6%．動詞 1,051 語は 88.8% → 91.6%．
    /// 2 つを合わせた動きは，文の終わりのひとまとまり 3,013 行(「登る」「行こうよ」)が 85.3% → 85.8%(直った 19，壊れた 3)，
    /// 文の途中までの入力 6,428 行(「、」の前まで，最初の助詞まで)が 直った 15，壊れた 4．
    /// 2 まとまりの句 1,144 行と句点を取った文 3,465 行は変わらない(1 番目が 2 語以上の候補なら何もしない)
    public static let singleWordPhraseEndWeight: Float = 0.5
    /// 句の終わりとして数える字(singleWordPhraseEndWeight)
    public static let singleWordPhraseEnds: [Character] = ["。", "、", "！", "？"]
    /// 言語モデルで文の終わりの点を足す，候補の末尾の文字．これ以外で終わる候補は，打っている途中の文として終わりの点を足さない
    public static let languageModelSentenceEnds: Set<Character> = ["。", "．", "！", "？", "!", "?"]
    /// 探索の中で言語モデルの点を足す変換(試作．データを渡したときだけ働く)の設定．
    /// 探索の中で足す点の重み(同梱の 4-gram と可変長の並びのデータ)と，ラティスのノードごとに残す経路の数(表記の違う経路)．
    /// 重みは，書き方をそろえた文から作ったデータに合わせた値(下の共起と表記の出やすさの重みも同じ)．開発用の 6,973 文で，
    /// 前のデータと前の重み(1.0，1.0，共起 1.0，表記の出やすさ 0.5)の 79.3% に対して 83.6% になることを確かめた
    public static let searchBundledWeight: Float = 0.75
    public static let searchTableWeight: Float = 1.5
    public static let searchPathCount = 16
    /// 共起のデータでの再ランキング: 上位の何件を再ランキングするか，点の重み，組にするまとまりの間隔の上限
    public static let pairCandidateCount = 16
    public static let pairWeight: Float = 1.5
    public static let pairReach = 8
    /// 共起の点の式で回数に足す値と，1 組の点の上限と下限(絶対値)
    public static let pairSmoothing = 0.5
    public static let pairScoreLimit = 3.0
    /// 読みの文脈のデータの点(前後の読みから同じ読みの語を選ぶ点)の重みと，読みごとの表記の出やすさの点の重み
    public static let readingContextWeight = 0.25
    public static let readingPriorWeight = 0.75
    /// 読みの文脈の特徴に使う，隣の 2 字より外の読みの範囲(字数)
    public static let readingContextReach = 6
    /// 学習した重みでの文全体の候補の選び直し(試作．重みを渡したときだけ働く): 1 番目を替えるのに要る点の差．
    /// 語や区切りが違う候補に替えるときと，表記だけが違う候補に替えるとき(重みと一緒に決めた値)
    public static let rankingWordMargin = 0.4
    public static let rankingNotationMargin = 0.6
    /// 選び直した候補に割り当てる点の，隣どうしの間隔の下限
    public static let rankingValueGap: Float = 0.001
    /// 探索の中で，文字ごとの点を覚えておく数(直前の数文字が同じ並びは何度も引かれる．1 つ 32 バイト)
    public static let searchScoreCacheCount = 65_536
    /// 変換候補の語の書き直しの結果を覚えておく数の上限(語・読み・品詞の組．越えたら捨てて覚え直す)
    public static let maximumRewriteMemoEntries = 20_000
    /// 言語モデルのファイルの大きさの上限(バイト)．これより大きいファイルは読まない
    public static let maximumLanguageModelFileBytes = 512 * 1024 * 1024
    /// 打っているあいだに出す変換の候補の数．続く語句の予測を求める数も同じ
    public static let suggestionCount = 5
    /// 辞書の語から読みの前方一致で予測する索引(ReadingIndex)に入れる語の，読みの文字数の下限・上限と，値(対数)の下限．
    /// 値の下限は，予測を出す順位の点の下限(predictionIndexMinimumScore)から，補う読みが 1 文字のときの値を引いたもの(それより低い値の語は出ない)．
    /// 2026-12-18 の開発用の文(Tatoeba 4,000 文と，ウィキニュース由来の 2,700 文．評価用の文は使っていない)で決めた:
    /// 語を前から打っていったとき，Tab で当たる語の割合が 27〜33% から 39〜40% に，外れた予測を見せた回数は 1 語あたり 0.3〜0.4 回の増え
    public static let predictionIndexMinimumReading = 4
    public static let predictionIndexMaximumReading = 20
    public static let predictionIndexMinimumValue: Float = -12
    /// 索引から予測を出し始める，打った読みの文字数．これより短いと候補が多すぎて当たらない
    public static let predictionIndexMinimumPrefix = 3
    /// 索引から取る予測の数
    public static let predictionIndexCount = 3
    /// 予測する読みの始まりにする，いまの第 1 候補の語の数(後ろから)
    public static let predictionIndexLookbackWords = 3
    /// 索引の予測で，補う読み 1 文字あたりに引く点．これより順位の点が低い語は出さない
    public static let predictionIndexLengthPenalty = 1.0
    public static let predictionIndexMinimumScore = -13.0
    /// 文節の候補のうち，前後の語とのつながりで先頭へ集める数(SegmentContextRanker)
    public static let contextualSegmentCandidateCount = 5
    /// 一覧に入れる，文節を 1 か所だけ替えた文(SegmentSubstitution)で，1 つの文節から使う候補の数
    public static let listSubstitutionsPerSegment = 2
    /// 一覧に入れる替えた文のために，前後の文脈で候補を並べ替える文節の数(迷う文節から)．一覧の 1 ページに出る替えた文の数
    public static let listContextRankedSegments = 4
    /// 文節の先頭の語を選び直した候補(LatticeBuilder.headWordAlternatives)の数
    public static let headWordAlternativeCount = 8
    /// 読みの全体が一致する辞書の語を前に集める(ExactWordPlacement)ときの，移す語の数の上限，並べ替える読みの最短の長さ，長い読みとみなす長さ
    public static let exactWordLimit = 3
    public static let exactWordMinimumReading = 3
    public static let exactWordLongReading = 5
    /// これより値(対数)の低い語は，エンジンが文の組み立てに使わず，候補の後ろに並べるだけ．これ以上の値の語は，ふだん使う語として順を変えない
    public static let exactWordRareValue = -17.0
    /// 前に集める語の値の上限．読みが表記の全体を表すと確かめた語には，辞書を作るときにこれより低い値を付けて印にする．
    /// 値が低いだけの語には，読みが表記の一部しか表していない行(「かぶしきがいしゃ」= 中央映画貿易 など)が混じるので，集めない
    public static let exactWordVerifiedValue = -55.0
    /// 動かさない候補の数．打った読みの全体の候補と，文の一部の文節の候補．
    /// 2026-12-12 の計測(辞書に地名を 17.7 万語足した 2,000 語と，調整用の 1 語 4,000 読み，文節 41,453 個．Zenzai なし)で，
    /// 足した語が 3 番目以内に入る割合は 24% → 84%．1 語の正解は 3 番目以内から外れた語が 0 で，文節は外れた 2，入った 1
    public static let exactWordWholeOffsets = ExactWordPlacement.Offsets(long: 1, short: 2, particle: 5)
    public static let exactWordSegmentOffsets = ExactWordPlacement.Offsets(long: 2, short: 3, particle: 5)
    /// 打ち間違いを直した文節に入れる，打ったままの読みの候補(LatticeBuilder.addingTyped)の数
    public static let typedAlternativeCount = 2
    /// 英単語にした語の文節に入れる，ローマ字として読んだかなの候補(LatticeBuilder.addingRomajiReading)の数
    public static let romajiReadingCandidateCount = 8
    /// 打っているあいだの候補を出し始める読みの長さ(1 文字では候補が多すぎて役に立たない)
    public static let minimumSuggestionReading = 2
    /// タイプミスの補正を試す最短の長さ．短い並びは英単語と偶然一致しやすい
    public static let minimumCorrectionLength = 4
    /// タイプミスの補正を試す最長の長さ．長い並びを英単語の辞書に問い合わせる手間を抑える
    public static let maximumCorrectionLength = 24
    /// ローマ字として読めてしまう英単語(「gitwotukau」の「git」)を見つける最短の長さ
    public static let minimumWordReadAsRomajiLength = 3
    /// 先頭を大文字にして打った英語の辞書の語(「Go」)を英単語にする最短の長さ．Shift で打った大文字は英字として打ったものなので，
    /// 小文字の語(minimumWordReadAsRomajiLength)より短くてよい
    public static let minimumCapitalizedWordLength = 2
    /// 大文字の混ざる語の頭の小文字(「iOS」の i)を，前の日本語の続きとして読むときに比べる手間(対数尤度)．
    /// 頭を付けた読みのもっともらしさが，付けない読みからこれを引いた値より大きければ日本語の続きとみなす．
    /// 形容詞の終わり(あたらし -12.4 に対し あたらしい -11.0，ふる -12.3 に対し ふるい -12.5)は続きとみなし，
    /// 助詞のあと(きょうは -10.5 に対し きょうはい -19.9，この -7.1 に対し このま -13.8)は英単語にする
    public static let capitalizedWordHeadCost = 5.0
    /// ローマ字として読めてしまう英単語を探す最長の長さ．打鍵が止まるたびに英単語の辞書を引くので抑える
    public static let maximumWordReadAsRomajiLength = 12
    /// 読み全体が英語の辞書の語(「home」)のとき，日本語として変換した一覧に打ったままの英単語を置く位置(0 から数える)．
    /// 日本語の上位 2 つのあと
    public static let typedEnglishWordOffset = 2
    /// 日本語として変換した読みが英語の辞書の語を含むとき(「time」+「で」→ ちめで)に，英単語にした候補(timeで)を並べる位置．
    /// 日本語か英語かを決めつけず，第 1 候補は日本語のままにする．
    /// 英単語を含む文のもっともらしさと日本語の文のもっともらしさの差が小さい語(nearEnglishWordMargin まで)は設定の位置(既定は 2 番目)に並べる．
    /// 位置は 1 から数えた何番目か．第 1 候補にはしないので 2 から(englishWordPositionRange)
    public static let commonEnglishWordPosition = 2
    public static let englishWordPositionRange = 2...9
    /// 差がそれより大きい語(englishWordCandidateMargin まで)を英単語にした候補を並べる位置(1 から数えて 3 番目)．
    /// 範囲の上の端(hiddenEnglishWordPosition)は「表示しない」で，この語を候補に並べない
    public static let otherEnglishWordPosition = 3
    /// 「表示しない」を表す値．設定のファイルと同期のファイルに書く値なので，位置の範囲(englishWordPositionRange)から求めずに数で決める．
    /// 位置の範囲を広げてこの値と重なるときは，設定の形式のバージョン(SettingsSchema)を上げて，書いてある値を移し替える
    public static let hiddenEnglishWordPosition = 10
    public static let otherEnglishWordPositionRange = englishWordPositionRange.lowerBound...hiddenEnglishWordPosition
    /// 差の大きい語を候補に並べるときの，語の最短の長さ(英字)．選べるのは，読みの中の英単語として調べる最短の長さ(minimumWordReadAsRomajiLength)から
    public static let otherEnglishWordMinimumLength = 3
    public static let otherEnglishWordMinimumLengthRange = minimumWordReadAsRomajiLength...8
    /// 英単語にしなかった語を候補に並べる，日本語の文との差(対数尤度)．2026-12-22 の計測(EnglishSentence の点．開発用の日本語 11,779 文と，
    /// 英単語にできなかった 183 文)で，差が 8 までの語を並べると，日本語の文の 1.9% に英単語の候補が付き，183 文のすべてで正しい英単語が候補に入る．
    /// 差が 4 までなら 0.6% と 145 文．近い語は commonEnglishWordPosition に，ほかの語は otherEnglishWordPosition に並べる
    public static let englishWordCandidateMargin = 8.0
    public static let nearEnglishWordMargin = 4.0
    /// ローマ字として読める拡張子の前の語(「それ。ご」の それ)を，よく使う日本語とみなす，読みのもっともらしさ(対数尤度)の下限
    public static let commonJapaneseWordPlausibility = -10.5
    /// 英単語にした候補を探す読みの長さの上限(文字)．長い読みは区切りの組み合わせが増えるので調べない
    public static let maximumEnglishAlternativeReadingLength = 40
    /// 英語の辞書の語を，読みが日本語らしくないことから英語と見分ける読みの最短の長さ(文字)．
    /// 1 文字の読み(「chi」→ ち)は，もっともらしさが日本語の語でも低く出るので見分けない
    public static let minimumUnlikeJapaneseReadingLength = 2
    /// 打ったとおりに入れるメールアドレスや URL(TypedAddress)の長さの上限と，ドメインの最後の部分(「.jp」の jp)の最短の長さ
    public static let maximumTypedAddressLength = 200
    /// 数字の混ざる英字の名前(「utf8」「arm64」)を，日本語のあとの名前(「きょうはv2」)と見分けて打ったとおりに入れるときの，英字のまとまりの長さの上限．
    /// 語の見分けを使わない，つなぎの決まり(CodeValue.isTypedCode)
    public static let maximumMixedNameLetters = 3
    public static let minimumTopLevelDomainLength = 2
    /// 1 回の見分けで，読みの中から英単語にする語の数の上限(「filewosaveshita」の file と save)
    public static let maximumWordsReadAsRomaji = 4
    /// 英単語を含む文のもっともらしさを求めるときに，英単語の代わりに置く名詞の読み(データ)．前後の日本語とのつながりも含めて 1 回で変換し，
    /// 名詞を英単語に替えたときの割合(EnglishLexicon.logRatio)を足す．英単語の前と後ろを別々の文として変換すると，切った所のつながりの
    /// 不自然さが点に入らず，日本語の語の途中を英単語にしてしまう(「さかな」+「く」)．
    /// 2026-12-22 の計測(開発用の日本語の文と英単語入りの文)で，日本語の誤りを 10 件にそろえたときの英単語の誤りは，普通名詞(データ)が 65，
    /// サ変名詞(テスト)が 79，固有名詞(グーグル)が 99，品詞の分からない 1 文字が 127 だった
    public static let englishWordPlaceholder = "でーた"
    /// 後ろに「する」の続く英単語(「defineする」)の代わりに置く，動作の名詞の読み(コピー)．「データする」は日本語として不自然なので，英単語を含む文の点が
    /// 低く出すぎる(「価値をdefineする」が 価値を出フィネスル になる)．日本語の文では，どちらを置いても誤りの数は変わらない
    /// (2026-12-23 の計算．日本語 8,167 文とカタカナ語などの 6,000 文で 0，英単語入り 5,202 文で 537)．
    /// チェック は，前の語とのつながりが強く，「間違えてタイポして」の ipo が英単語になるので使わない
    public static let englishActionPlaceholder = "こぴー"
    /// 英単語とみなすのに，日本語として読んだ文を上回らなければならない差(対数尤度)．どちらの点も同じ物差しなので 0．
    /// 上げると英単語になりにくくなる．2026-12-22 の計測(開発用の日本語 11,840 文と英単語入りの 2,958 文)の誤りは，0 で日本語 5・英単語 226，
    /// +1 で 3・255，-1 で 12・204 だった
    public static let englishWordMargin = 0.0
    /// 打ったもの全体が，かなに読み切れる 1 つの英単語の綴り(「data」)のとき，変換・確定で英単語とみなすのに要る差(対数尤度)．
    /// 前後に日本語が無く，どちらとも取れる綴りは日本語にしたいので，0 より大きくする．
    /// 入力の全体が英単語と同じ綴りになる，よく使う日本語 237 語のうち，1 語で打ち終える形(名詞・基本形・命令形・連用形など)の差は
    /// 最大 2.21(申せ と mouse)で，それを超えるいちばん低い所にした．決めるのに使っていない 347 語で，これを超えるのは
    /// ようつべ(youtube)・引け(bike)・瀬尾(ceo)の 3 語だった．
    /// ローマ字入力で前が英語の語(「Let's make」)は，向きを逆にして，日本語がこの差を超えてもっともらしいときだけ日本語にする(WordLanguageJudge.decide)．
    /// 2026-12-25 の計算(英語の辞書にあってかなに読み切れる 64 語)で，差は かな -4.3，漢字 -6.6，でも -8.5 で，英語にしたい語は make -0.6，you -1.6，game -1.2 だった．
    /// 英語の文でよく使う語は，日本語の点だけでは見分けられず日本語に見える(take -3.0，hate -5.6，are -6.2，came -7.5)ので，
    /// 先に語彙の大きさ(commonEnglishVocabularySize)で英語のままにする
    public static let wholeEnglishWordMargin = 2.3
    /// ローマ字入力で前が英語のとき，英語のままにする英単語の，同梱の英単語のデータの語彙の大きさ(SCOWL の size)の上限．
    /// これより大きい(まれな)語だけ，日本語のほうがはっきりもっともらしければ日本語にする(WordLanguageJudge.decide)．
    /// SCOWL 2026.02.25 で，英語にしたい hate・are・take・came・make・home・name・you・like・game・more・see は size 35，demo・mono は 40，
    /// 日本語にしたい kana・kanji・sensei は 60 で初めて入る(size 10・20 は 0 語，50 と 55 は同じ語)．dame・data・sake・mama も 35 なので英語のまま．
    /// 50 にすると英語の文の語として size 50 までの約 7.4 万語を守り，日本語の語に由来する語の多い 60 だけを見分ける
    public static let commonEnglishVocabularySize = 50
    /// 差がこれより大きい語は，文字のつながりの言語モデルでも，カタカナの語を割るかでも確かめずに英単語にする(EnglishSentence)．
    /// 2026-12-22 の計測で，割られたカタカナの語の差は最大 11.8(ソヴィエット + して の soviet)だった．境目を無くすと，英単語の誤りが
    /// 5,202 文のうち 537 から 851 に増える(native + に → ヴェニス のように，英単語をローマ字として読んだ読みにもカタカナの語が偶然現れる)
    public static let clearEnglishWordMargin = 15.0
    /// 英単語で途中を割らないカタカナの語を，辞書で直接引く読みの長さ(EnglishSentence.hasLoanword)．上限を 8 にしても結果は同じだった
    public static let unsplitLoanwordLookupLength = 3...5
    /// 回数のデータが無いときの，どの英単語にも使う割合の対数．回数のデータの語の真ん中あたり
    public static let uncountedEnglishWordLogRatio = -8.0
    /// 「.」の後ろを拡張子と日本語に分けるとき(「main.pywo」)に，分けずに読んだときと比べる手間(対数尤度)
    public static let fileNameEndingCost = 15.0
    /// 英字入力(自動)で，英語の辞書にない語を日本語にする読みのもっともらしさ(1 文字あたりの対数尤度)の下限．
    /// 日本語の語は -2.7(きょう)〜 -7.1(きて)，ローマ字として読めても日本語でない並びは -8.8(て)〜 -14 だった
    public static let minimumJapanesePlausibilityPerCharacter = -7.5
    /// 英語の辞書の語の読みを日本語として読めるとみなす，読み全体のもっともらしさ(対数尤度)の下限．
    /// 1 文字あたりの下限だけでは，長い読みほど日本語に倒れる(「donation」→ どなちおん は全体 -37.1，1 文字あたり -7.4)．
    /// 日本語の語は長さによらず -8(ありがとう)〜 -16(あてんしょん)，英単語をローマ字として読んだ読みは -24(おゔぇん)〜 -58(ぷりふぃかちおん)だった
    public static let minimumJapaneseWordPlausibility = -22.0
    /// かなで打った読みの候補の英字の語を日本語に替える，語の最短の長さ．短い語は単位(km)や「No」で，英字で書くのがふつう
    public static let minimumReplacedLatinWordLength = 4
    /// 英語か日本語かを決めておく語と決まりの数の上限と，語の長さの上限
    public static let maximumWordLanguageEntries = 2_000
    public static let maximumWordLanguageWordLength = 32
    /// 英語か日本語かを調べた結果を覚えておく語の数
    public static let maximumWordLanguageCache = 256
    /// 英字入力(自動)で，空白を挟まずに続けて打った英語と日本語(「kyouhazoomdekaigi」)から切り出す英単語の長さ(R-05)．
    /// 2 文字までの語(「m」「bn」)は切り出さない．英語の辞書には略語が多く，辞書にない英単語(「github」)を「githu」+「bn」+「i」のように
    /// 削って後ろを日本語にしてしまうため．空白を挟まずに日本語に続ける英単語は，たいてい 3 文字以上の名詞や動詞(「zoom」「push」)
    public static let mixedWordEnglishLength = 3...24
    /// 英字入力(自動)で英語と日本語に分ける並びの長さ(英字の数)の上限．打鍵ごとに分け直すので，長い並びは分けない(R-01)
    public static let maximumMixedWordKeys = 64
    /// OS のスペルチェッカーに英単語かを聞く並びの長さの上限(英語の辞書に載るいちばん長い語の長さ)．
    /// OS のスペルチェッカーは，これより長い並びを，中身に関わらず「誤りなし」と答えることがある(macOS は 73 文字，Windows は 64 文字から)
    public static let maximumSpellCheckLength = 45
    /// 英字入力(自動)で，英語の辞書にあるかを調べた結果を覚えておく並びの数
    public static let maximumEnglishWordCache = 4_096
    /// 設定の画面の「試す」で見分ける語の数の上限
    public static let maximumWordLanguagePreviewWords = 20
    /// 綴りの補正で許す編集距離．短い並びは距離 2 だと別の語になりやすいので，longCorrectionLength 文字からにし，ほかは 1 までにする
    /// (「usbmemori」の sbme が same に，「vuln」が vulg になっていた)
    public static let maximumCorrectionDistance = 2
    public static let longCorrectionLength = 9
    /// 綴りの誤りとして直す並びの最短の長さ．4 文字の並びは 1 文字違いの語が多く，略語や製品の名前を別の語に直してしまう
    public static let minimumMisspellingLength = 5
    /// 英単語かその綴りの誤りに日本語を続けて打ったとき(「jvascript」+「de」)に探す英単語の最短の長さ
    public static let minimumLongWordLength = 7
    /// 打ったキーの並びから英字のまま入れる範囲を選ぶ(EnglishSpanSearch)ときの手間(対数尤度)．
    /// 読みのもっともらしさは，読めずに残った英字 1 つで 18.6 下がる(きょうは -10.5，きょうはt -29.1)．日本語の読みは 1 キーあたり 1.7〜2.5，
    /// 日本語でない読みは 3.5 より大きいので，辞書に無い並びの 1 文字あたりの手間をそのあいだにした
    public static let englishSpanCosts = EnglishSpanSearch.Costs(strayLetter: 19, term: 4, word: 8, shortWord: 14, compoundPart: 5,
                                                                 compoundShortPart: 6, unlisted: 10, unlistedLetter: 3, longUnlistedLetter: 2, unlistedPair: 4, unit: 4,
                                                                 readableAroundUppercase: 8, uppercaseRun: 4, loneKana: 18, followingParticle: 8, pendingMargin: 8, typo: 12)
    /// 英字のまま入れる範囲を，日本語の文の中でも選ぶか．文の 1 か所の打ち間違い(「しまtrた」)で前後の語まで英字にしてしまうことが多いので，
    /// 選ぶのは，記号で分けた部分の全体が 1 つの名前のとき(「chezmoi」)と，部分の先頭の略語(「usbmemori」)だけにする
    public static let searchesEnglishSpansInSentences = false
    /// 文の中では選ばないときに，部分の先頭の略語とみなす長さの下限．短い略語(「IT」「NG」)は日本語の打ち間違いと重なりやすい
    public static let minimumLeadingTermLength = 3
    /// ふつうの名前の長さ(英字の数)．これより長い，辞書に無い並びは，日本語の文の打ち間違いのことが多い
    public static let ordinaryNameLength = 10
    /// 打ち間違い 1 か所で読めずに残る英字の，並びの長さの上限
    public static let maximumTypoStrays = 3
    /// 日本語の読みを変換したときの手間の下限．評価の文から切り出した読み 9,097 通りでは，いちばん小さいもの(「ひと」)が 7.2 だった．
    /// 読みの長さにはよらない(「ありがとうございます」は 8.5)
    public static let minimumJapaneseCost = 5.0
    /// 範囲を比べるときに見る，前後のキーの数．離れたところの読みは範囲のとり方で変わらない
    public static let englishSpanContextKeys = 16
    /// 範囲を選ぶキーの並びの長さの上限．記号で分けた 1 つの部分がこれより長ければ選び直さない
    public static let maximumEnglishSpanSearchKeys = 80
    /// ファイル名の前の語のうち，辞書に無くローマ字としても読めないもの(「vite.ts」の vite のような名前)を名前とみなす長さの上限
    public static let maximumTypedFileStemLength = 12
    /// 辞書の語をつないだ語(「up-to-date」)の，語の数の上限
    public static let maximumCompoundParts = 4
    /// 英単語の辞書に使う OS のスペルチェッカーの言語(macOS は NSSpellChecker，Windows は ISpellChecker)
    public static let englishSpellCheckLanguage = "en-US"
    /// OS のスペルチェッカーから受け取る綴りの候補の数の上限(Windows)．綴りの補正は近い候補から順に試す
    public static let maximumSpellingSuggestions = 8
    /// 文節格子で，第 1 候補と 2 番目の点数の差がこれより小さい文節は確信度が低いとみなし，候補の列を見せる．
    /// 点数は azooKey の対数尤度．値は試験的に決めたもので，利用の記録を見て調整する
    public static let latticeConfidenceGap: Double = 2.0
    /// 打ち間違いを直した読みの候補をいくつまで求めるか
    public static let typoCorrectionCandidateCount = 5
    /// 1 か所の打ち間違いを全部試す探し方(KeyEditSearch)で，言語モデルで採点する候補の数．多いほど拾えるが遅い
    public static let keyEditCandidateCount = 16
    /// かなの単位の訂正(KanaEditSearch)で，言語モデルにかける候補の数．変わったところの前後のもっともらしさで絞る
    public static let kanaEditCandidateCount = 12
    /// 自作のエンジンの訂正(NihongoKitTypoService)で，1 か所の打ち間違いのうち，変換のもっともらしさで選んで採点する候補の数と，
    /// 打ったままの読みのモデルの分布で選んで採点する候補の数(別に足す)．多いほど拾えるが遅い．
    /// 開発用の打ち間違いの組(330 行)で，8・8・2 か所目の元 1 件から 16・16・2 件にすると，正しい行が 291 から 294 になり(悪くなった行は無し)，
    /// 見直しの時間の中央値は 0.53 秒から 0.66 秒になった(自作の推論エンジンを速くしたあと．速くする前の 8・8・1 件は 1.14 秒)
    public static let typoConverterCandidateCount = 16
    public static let typoModelGuidedCandidateCount = 16
    /// 自作のエンジンの訂正で，2 か所の打ち間違いを探す元にする，1 か所を直した候補の数(点数の高い順)と，元ごとに採点する 2 か所目の候補の数
    public static let typoSecondEditSeedCount = 2
    public static let typoSecondEditCandidateCount = 8
    /// 自作のエンジンの訂正で，直した読みを推論し直す長さ(打ったままの読みと同じに戻ってからのトークンの数)．その先は打ったままの読みの確率を使う
    public static let typoRescoringWindow = 4
    /// 自作のエンジンの訂正で，採点しない候補の境目．打ったままの読みと違い始めるトークンの確率が，打ったままよりこれだけ(対数)低い候補は，
    /// 採点しても打ったままに届かない(開発用の打ち間違いの組で，打ったままより十分よかった候補は -3.7 より上だった)
    public static let typoHopelessFirstTokenGain = -5.0
    /// 自作のエンジンの訂正で使う推論の文脈の長さ(トークン)．左の文脈(maximumLeftContextLength 字)と読みが入ればよい
    public static let typoReadingContextLength = 512
    /// 自作のエンジンの訂正で覚えておく，読みの言語モデルの点の数．超えたら捨てる(メモリを増やし続けない)
    public static let maximumTypoReadingScores = 20_000
    /// かなの単位の訂正の手間．置き換えは音の違い(KanaPhonetics．子音と母音)1 つごとに substitutionPerDifference．
    /// 音の違いが maximumPhoneticDistance より大きい字には置き換えない(候補の数を抑え，ありえない置き換えを試さない)
    public static let kanaEditCosts = (substitutionPerDifference: 0.5, maximumPhoneticDistance: 1.5, insertion: 1.0, deletion: 1.0, transposition: 1.0)
    /// 変換でかなのまま残った部分のうち，かなの単位の訂正を試す長さの下限(文字数)．1 字の助詞などは試さない
    public static let minimumUnconvertedSpanLength = 2
    /// 前に見直した部分のうち，探し直す文字の数(KeyEditSearch.searchStart)
    public static let keyEditOverlap = 4
    /// 訂正を裏で求めるときに覚えておく，読みの変換のもっともらしさの数．超えたら捨てる(メモリを増やし続けない)
    public static let maximumPlausibilityCacheEntries = 20_000
    /// 訂正を裏で求めるときに覚えておく，辞書の語の数．超えたら捨てる(メモリを増やし続けない．1 語におよそ 100 バイト)
    public static let maximumCachedTypoDictionaryWords = 50_000
    /// 読みのもっともらしさを求める軽い変換器で覚えておく，辞書の語の数．超えたら捨てる．1 回の入力で比べる読みの分があればよいので，訂正より少なくする
    public static let maximumCachedLightDictionaryWords = 20_000
    /// 訂正を裏で求めるときに覚えておく，キーの並びごとの訂正の候補の数．超えたら捨てる．
    /// 打っているあいだに前もって求めた候補を，打鍵が止まって見直すときにそのまま使うため
    public static let maximumMemoizedCorrections = 256
    /// 左の文脈を使わない点数も求める，訂正の候補の数(点数の高い順)．多いほど裏の処理が長くなる
    public static let contextFreeCandidateCount = 3
    /// KeyEditSearch の手間を，Zenzai の訂正の手間(隣のキーとの取り違え 1 回で 2)にそろえる倍率
    public static let keyEditCostScale = 2.0
    /// 打ち間違いが起きる割合(TypingErrorModel)．
    /// - perKey: 打ったあとに直されずに残った打ち間違いの，1 打あたりの割合．英語の打鍵 1.36 億回の記録から 1.167%
    ///   (Dhakal et al., Observations on Typing from 136 Million Keystrokes, CHI 2018)．打ったとおりに打つ確率(1 - perKey)にだけ使う．種類ごとの重さは typingErrorWeights
    /// - singleNasal: 使える統計が見つからなかったので仮の値．0% から 30% まで変えても，な行を含む正しい文 約 3,400 行を自動で変える数は同じで，
    ///   要らない案内は 5 行しか増えない(2026-12-23)．50% では，正しい語(はねいし)を自動で変え始める
    public static let typingErrorRates = TypingErrorModel.Rates(perKey: 0.01167, singleNasal: 0.3)
    /// 打ち間違いの種類ごとの重さ(TypingErrorModel.Weights．自然対数)．読みの言語モデルの点の差がこの重さを越えると「もしかして」で示し，
    /// さらに約 4.6(correctionThresholds の apply 99%)越えると自動で直す．
    ///
    /// 前の値は，perKey と種類の割合(抜け 19.5%・余分 19.1%・取り違え 61.0%・入れ替え 0.4%．Baba and Suzuki, ACL 2012 の Figure 3)，
    /// 隣のキーの割合 50%(仮の値)から求めたもので，隣のキーへの取り違え 約 7.0，離れたキーへの取り違え 約 8.7，抜け 約 6.1，
    /// 隣か同じキーの余分 約 9.2，離れたキーの余分 約 10.1，入れ替え 約 10.0 だった．割合は直されずに残った打ち間違いから数えたもので，
    /// 見直すのは打った直後(利用者が自分で直す前)なので，打ち間違いの起きやすさとしては低すぎる種類があった．
    ///
    /// 今の値は，nihongoKit(mv7)の読みの点で，学習に使っていない確かめ用の文 4,535 行に打ち間違いを入れて測った分布から決めた(2026-12-27．評価用の文は使っていない)．
    /// - 打ち間違いの読みに対する正しい読みの点の差(中央・差が 6 / 8 を越える割合): 隣のキーへの取り違え 14.5・88% / 82%，離れたキー 14.7・89% / 83%，
    ///   抜け 11.1・79% / 68%，隣のキーの余分 17.1・96% / 92%，同じキーの余分 16.0・96% / 92%，入れ替え 19.0・95% / 92%
    /// - 直しすぎ(正しい読みからキー 1 回で届く読みのうち，いちばん点の高いものが正しい読みを越える割合．4 / 6 / 8 を越える割合):
    ///   隣のキーへの取り違え 4% / 2% / 0%，離れたキー 9% / 5% / 1%，キーを消す(余分とみる)4% / 0% / 0%，キーを足す(抜けとみる)0% / 0% / 0%，入れ替え 0% / 0% / 0%
    /// 決め方: 直しすぎが 2% 以下に収まる重さを下限にし(測った刻みは 4・6・8)，開発用の打ち間違いの組 2 つ(330 行・292 行．
    /// 27 項目の物差しの行は使っていない)で，読み違いの候補どうしの比べも含めて確かめた．
    /// - 入れ替え: 4 でも直しすぎは 0% だが，測った文が 100 行だけなので 6 にした(前の 10.0 では，差 9〜10 の入れ替えを直せなかった)
    /// - 抜け: 4 でも直しすぎは 0%．前の値(約 6.1)とほぼ同じ 6 にした
    /// - 隣のキーへの取り違え(6 で直しすぎ 2%)と，隣か同じキーの余分(6 で 0%): どちらも 6 にした形では，ほかの読みへの直しが正しい直しに勝ち，
    ///   2 つ目の開発用の組で違う読みを示す行が 9 行増えて，正しい数が 262 から 251 に下がった(どちらの種類の分かは分けていない)．
    ///   前の値とのあいだの 6.5(前は約 7.0)と 8(前は約 9.2)にした．この形で 2 つの組は 297 → 302，262 → 261(mv7)
    /// - 離れたキーへの取り違えと余分: 8 でも直しすぎが 1% あるので，前の値のまま(8.7・10.1)
    public static let typingErrorWeights = TypingErrorModel.Weights(neighborSubstitution: 6.5, substitution: 8.7, omission: 6.0,
                                                                    neighborInsertion: 8.0, insertion: 10.1, transposition: 6.0)
    /// 綴りの覚え違いの割合(SpellingHabits)．Web の文 4,236 万行(zenz-v2.5-dataset の Common Crawl に由来する部分)で，覚え違いの綴りと正しい綴りが出た数から求めた(2026-12-22)．
    /// 確定した文に残ったものだけを数えているので，打ったときの割合はこれより大きいはずだが，補正の材料には控えめな側に置く
    /// - duAsZu: 見ずらい・使いずらい・気ずく・近ずく など 575 / 正しい綴り 24,897
    /// - zuAsDu: 少しづつ・ひとつづつ・うなづ 2,170 / 15,591
    /// - haAsWa: こんにちわ・こんばんわ・それでわ・でわない・にわ、・わたしわ 1,448 / 371,840
    /// - longOAsU: とうりに・とうりです・とうりの・とうくに・おうきい など 31 / 5,916
    /// - iuAsYuu: そうゆう・どうゆう・こうゆう・とゆう・てゆう 1,660 / 1,061,777
    /// - duraiAsZurai: 見ずらい・しずらい・使いずらい など 408 / 5,486(同じ文の 4 分の 1 で数えた)
    /// - itteAsYutte: てゆった・もゆった・とゆって・てゆわれ など 395 / 53,421(同じく 4 分の 1)
    /// - misreading: シュミレーション・アボガド・ギブス・ブルドック・コミニケーション・うる覚え・ふいんき 2,709 / 89,735
    public static let spellingHabitRates = SpellingHabits.Rates(duAsZu: 0.0226, duraiAsZurai: 0.074, zuAsDu: 0.122, haAsWa: 0.0039, longOAsU: 0.0052, iuAsYuu: 0.00156,
                                                                  itteAsYutte: 0.0074, misreading: 0.030)
    /// 覚え違いの綴りを，わざとその綴りで書いた(別の語である)とみる割合の下限．言語モデルの差がどれほど大きくても，これより確かとはみなさない
    public static let minimumHonestShare = 0.001
    /// 打鍵が，文や節の途中で止まる割合(ReadingCorrectionRule)．終わりらしくない読みで止まることもあるので，終わりの確率だけで決めない．
    /// 使える統計が見つからなかったので仮の値．0.001 から 0.03 まで変えても，打ち間違い 64 文のうち正しく直す・示す数の差は 2 以内，
    /// ふつうの文 1,000 行に出す要らない案内の差は 1 行
    public static let pauseInsideClause = 0.003
    /// 文や節の終わりらしさを求めるときに，次に来るかを見る句読点
    public static let clauseEndMarks = ["。", "、", "！", "？"]
    /// 終わりらしさを求める，訂正の候補の数(点数の高い順)．多いほど裏の処理が長くなる
    public static let endScoredCandidateCount = 12
    /// 打ったとおりの読みに対する比がこれ以下の直した読みには，終わりらしさを求めない．終わりらしさで増えるのは 1 / pauseInsideClause 倍までなので，
    /// 示す境目の比(標準で 1，高で 1/3)に届かない
    public static let negligibleEndScoredOdds = pauseInsideClause / 4
    /// 打ったとおりの読みに対する比がこれ以下の直した読みは，判定に効かないので，辞書での見立てを求めない(変換を減らすため)
    public static let negligibleCorrectionOdds = 0.01
    /// 直した読みが本当に打とうとしたものである確率(ReadingCorrectionRule)が，どれだけ高ければ自動で直すか(apply)，「もしかして」と示すか(suggest)．
    /// 直しそこねても Tab 1 回で直せるが，正しい語を変えると，気づいて戻す手間がかかり，気づかずに送ることもある．
    /// 標準の 99% は，この重さの違いを約 100 倍とみたもの．迷うときは変えずに示すだけにする
    /// 辞書での見立ても合わせた確率が applySupport より低ければ直さず，suggestSupport より低ければ示さない．示すのは邪魔が小さいので，辞書がはっきり反対するときだけやめる．
    /// 母音・y・な行の前の「ん」を n 1 つで打った形(applyNasal)は，打ったキーを変えずに読み方だけを選び直すので，重さの違いを約 20 倍とみる
    /// 低(cautious)は，重さの違いを約 1,000 倍とみて，直すより示す．高(aggressive)は，正しい語を変えることが少し増えても，よく直す
    public static let correctionThresholds = (
        cautious: CorrectionSensitivity.Thresholds(apply: 0.999, applyNasal: 0.99, applySupport: 0.5, suggest: 0.75, suggestSupport: 0.5),
        standard: CorrectionSensitivity.Thresholds(apply: 0.99, applyNasal: 0.95, applySupport: 0.5, suggest: 0.5, suggestSupport: 0.3),
        aggressive: CorrectionSensitivity.Thresholds(apply: 0.8, applyNasal: 0.8, applySupport: 0.3, suggest: 0.25, suggestSupport: 0.1)
    )
    /// KeyEditSearch の打ち間違いの手間(隣のキー・母音どうし・同じキーは起きやすいので小さい)
    public static let keyEditCosts = (neighborSubstitution: 1.0, substitution: 2.0, easyOmission: 1.5, omission: 2.5,
                                      easyInsertion: 1.0, insertion: 2.0, transposition: 1.0, samePronunciation: 0.5,
                                      nasalSpelling: 0.5)
    /// 打ち間違いを探す幅．広いほど見つけやすいが遅い．4 で 1 文 0.2 秒以内(Zenzai small，Apple Silicon)
    public static let typoCorrectionBeamSize = 16
    public static let typoCorrectionTopK = 32
    /// 再変換できる文字の長さの上限(選んだ文字と読み)．長い文を選んだまま押しても重くならないよう抑える
    public static let maximumReconversionLength = 64
    /// 表記の索引(SurfaceIndex)に入れる語の，辞書の値の下限(漢字 1 字の語は値によらず入れる)．
    /// 下げても読みの正答率はほとんど変わらず(文節で 0.5 ポイントまで)，大きさが何倍にもなる
    public static let surfaceIndexMinimumValue: Float = -16
    /// 確定済みの文字の読みを辞書から求めるとき(SurfaceReader)に，手がかりにする前の文字の数
    public static let surfaceReadingContextLength = 10
    /// 途中の位置ごとに残す読みの数と，求める読みの数
    public static let surfaceReadingBeam = 8
    public static let surfaceReadingPool = 5
    /// 再変換で候補を出す読みの数の上限と，第 1 の読みとの点数の差の上限．開発用の文(日常・ウェブ・百科・ニュースの文節 8,000)で，
    /// 正しい読みを含む割合が，第 1 だけの 92% から 97% になり，余分な読みは 1 回あたり 0.3 個で済む
    public static let surfaceReadingLimit = 3
    public static let surfaceReadingMargin: Float = 5
    /// 1 つの名詞とみなすカタカナ・英字・数字の続きの値と，辞書に無い字の値
    public static let surfaceReadingRunValue: Float = -12
    public static let surfaceReadingUnknownValue: Float = -20
    /// Space で変換したあと，裏で求めている打ち間違いの訂正を待つ長さの上限(秒)．
    /// 変換はすぐに出し，訂正が届いたら(そのあいだにキーを押していなければ)直した変換に入れ替える
    public static let lateCorrectionTimeout = 5.0
    /// 利用者が変えられる lateCorrectionTimeout の範囲(秒)
    public static let lateCorrectionTimeoutRange = 1.0...30.0
    /// 打鍵が止まって見直すときに，裏で求める訂正を待つ上限(秒)．過ぎたらその入力は見直さない．
    /// 入力を待たせない裏の仕事なので，長い文(評価の文で最大 10 秒ほど)も求め終われるよう長めにする
    public static let reviewCorrectionTimeout = 15.0
    /// 利用者が変えられる reviewCorrectionTimeout の範囲(秒)
    public static let reviewCorrectionTimeoutRange = 5.0...60.0
    /// 変換できない読み(英字が残るなど)のもっともらしさの代わりに使う値．ふつうの読みより十分低い
    public static let unconvertiblePlausibility = -60.0
    /// 「nn」のあとの母音・y を な行に読み替えた読み(NasalRereading．konnichiha → こんにちは)を「もしかして」と示す境目．
    /// 読み替えた読みの変換のもっともらしさが，打ったとおりの読みよりこれ以上高いときに示す．
    /// 評価の文(core/Evaluation/nasal-suggestion.tsv)の差の分布で決めた．な行のつもりの語は差が 4 以上に集まり(こんいちは → こんにちは は 10.8)，
    /// 打ったとおりが正しい語は 0 より下に集まる．どちらにも読める語(きんえん・きんねん は 2.2)には示さない値にした
    public static let nasalRereadingSuggestionGain = 3.0
    /// 読み替えた読みを Space の候補(文節の 2 番目)に入れる境目．候補の一覧は利用者が開くものなので，「もしかして」より低くする．
    /// 打ったとおりが正しい行(てんい → てんに は 1.3)に余計な候補を入れない値にした
    public static let nasalRereadingCandidateGain = 1.5
    /// 1 つだけの n を「ん」に読み替えた読み(konya → こんや)を「もしかして」と示す境目と，Space の候補に入れる境目．
    /// 「ん」のつもりの語は差が 5 以上(こにゃ → こんや 5.1，げにん → げんいん 5.8，しにょう → しんよう 12)，
    /// な行の語は 1.5 より下(きにゅう → きんゆう 1.5，きねん → きんえん -1.6)だったので，あいだに置いた
    public static let singleNasalSuggestionGain = 4.5
    public static let singleNasalCandidateGain = 3.0
    /// 1 つだけの n のあとの y(nya・nyu・nyo)を「ん」+や行に読み替えた読みを，示すだけでなく 1 番目の読みにする境目(ライブ変換・Enter・Space で同じ読みを使う)．
    /// 読み替えた読みの変換のもっともらしさが，打ったとおりの読みよりこれ以上高いときだけ使う．
    /// 「nn」と打った入力には使わない(「nn」は必ず「ん」)
    public static let singleNasalAdoptionGain = 4.5
    /// 1 つだけの n の読み替えを使う前に，打ったとおりの読みの変換がすでに漢字の語になっていないか見る，上位の候補の数
    public static let nasalAdoptionCheckedCandidates = 3
    /// 1 つだけの n と母音(な行)を「ん」に読み替えて試す入力の長さ(キーの数)の上限
    public static let maximumSingleNasalKeys = 12
    /// 1 つの入力で読み替えを試すところの数の上限(末尾から)．組み合わせをすべて変換するので抑える
    public static let maximumNasalRereadingPositions = 3
    /// 求めた読み替えを覚えておく数の上限(キーの並びの数)
    public static let maximumRememberedNasalRereadings = 8
    /// 読み替えを試す最短のキーの数(onna)．打ち間違いの見直し(minimumKeysForLiveCorrection)より短い語も試す
    public static let minimumKeysForNasalRereading = 4
    /// 同じキーを続けて打った箇所のうち，1 回にして試す箇所の数の上限．1 か所ごとに Zenzai に問い合わせるので抑える
    public static let maximumRepeatedKeyVariants = 2
    /// ライブ変換で，打鍵が止まったときに打ち間違いを探す最短のキーの数．短い読みは見間違えやすく，直す意味も薄い
    public static let minimumKeysForLiveCorrection = 6
    /// 打ち間違いを探す最長のキーの数．長いと探すのに時間がかかり，打鍵が止まったときに待たせる
    public static let maximumKeysForCorrection = 60
    /// 別のところで求めた訂正の候補を覚えておく数の上限(キーの並びの数)
    public static let maximumProvidedCorrections = 64
    /// ライブ変換で，読みがこの文字数に満たないあいだは，打鍵が止まるまでかなのまま見せる
    public static let liveConversionMinimumLength = 3
    /// ライブ変換しない読みの長さの既定．読みがこの文字数以下なら，打鍵が止まってもかなのまま見せる(「の」「です」を漢字にしない)
    public static let liveConversionSkipLength = 2
    /// 英単語にしない読みの長さの既定．ローマ字として読んだかながこの文字数以下の並び(「no」→ の，「make」→ まけ)は英単語にしない
    public static let englishSkipLength = 2
    /// ライブ変換で，末尾の語の読みがこの文字数以下なら，打鍵が止まるまでかなのまま見せる(「らい」→「雷」を出さない)．
    /// 評価用の文で途中表示の誤りが 50 から 23 に減り，変換して見せた時点は 197 から 169 に減った
    public static let liveConversionHeldWordLength = 3
    /// ライブ変換で，末尾からこの文字数(読み)より前の書き方は，AI の変換が続けて 2 回同じ書き方になるまで変えず，
    /// 変えたあとは打鍵が止まるまでもう変えない．後ろの数語で前の語の意味が決まる分(紙を → 髪を切る)は，すぐに変える
    public static let liveRewriteConfirmationDistance = 8
    /// 設定の画面のスライダーを動かしてから保存するまで待つ時間(秒)．1 段ごとに設定のファイルを書き直さないため
    public static let settingsSaveDelay = 0.4
    /// 打鍵が止まったとみなすまでの時間(秒)．止まったら変換した文を見せる
    public static let liveConversionSettleDelay = 0.4
    /// 打ち間違いを見直すまでの打鍵の止まり(秒)．見直しは 1 文 0.1〜0.7 秒かかり，その間はキーを受け付けないので，
    /// 文を見せるときより長く止まったときだけ行う
    public static let liveCorrectionDelay = 0.8
    /// 打っているあいだに，打ち間違いの訂正を前もって求め始めるまでの打鍵の止まり(秒)．
    /// 見直すとき(liveCorrectionDelay)に求め終わっているよう早めに始め，次のキーが来たら途中でやめる(途中までの分は次に使う)
    public static let correctionPrefetchDelay = 0.1
    /// ローマ字入力で，前が英語でも日本語にする語の長さ(英字の数)の上限．「no」「to」のような短い語は助詞などのことが多く，
    /// 英語にすると上の枝でもかなに直しにくい．英語の語は変換の候補で出せる
    public static let maximumJapaneseFirstShortWordLength = 2
    /// EN 入力で日本語の候補を出し始める英字の数．短い英単語(an，to など)に候補を出さない
    public static let minimumEnglishInputSuggestionLength = 4
    /// 利用者が足すローマ字の綴りとかなの長さの上限と，足せる数
    public static let maximumRomajiKeysLength = 4
    public static let maximumRomajiKanaLength = 6
    /// 「次の入力」を持つローマ字の表の行(入力・出力・次の入力)の長さの上限．
    /// 入力は記号を組み合わせる綴りも書けるよう，利用者が足す綴り(maximumRomajiKeysLength)より長くする．
    /// 出力は空でもよい(次の入力だけを持つ行)が，出力と次の入力の両方を空にはできない
    public static let maximumRomajiInputLength = 8
    public static let maximumRomajiOutputLength = 16
    public static let maximumRomajiNextLength = 8
    /// ローマ字の表の行が，新しいキーを打たずに続けて当たってよい回数の上限．
    /// 「次の入力」がまた別の行に当たる連なりがこの回数で終わらない行は，終わらない繰り返しとみなして表に入れない
    public static let maximumRomajiNextChainSteps = 64
    public static let maximumRomajiRules = 500
    /// 利用者が取り込むローマ字の表(カスタムの表)の行の数の上限．よく使われる表は数百行で，記号の行を足しても収まる
    public static let maximumRomajiTableRows = 2000
    /// 利用者が取り込む同時打鍵の配列(ChordRule)の行の数の上限と，1 行が出す文字列の長さの上限(操作の名前は数えない)
    public static let maximumChordRows = 2000
    public static let maximumChordOutputLength = 16
    /// 相互シフトの配列で，キーを押し続けているとみなす時間の上限(ミリ秒)．離したことがアプリから届かなかったキーを，いつまでもシフトにしない
    public static let maximumChordHold = 10_000
    /// 入力位置の前の 1 文字を読むときの長さの上限(UTF-16)．家族の絵文字なども収まる
    public static let maximumCharacterLength = 16
    /// 配列の行の「{cancel}」で，Esc の操作をくり返す回数の上限
    public static let maximumCancelSteps = 4
    /// キー設定の表の行の上限(R-17)．ひな形はどれも 150 行ほど
    public static let maximumKeymapEntries = 500
    /// 変換中に取り消せる，候補の選択(表記)と文節の区切りの変更の段の数(KeymapCommand.undoConversionEdit)．
    /// 続けて押した同じ種類の変更(Space の連打，同じ字種のキーの連打)は 1 段に数える
    public static let conversionUndoDepth = 8
    /// Windows の設定の画面がエンジンの応答を待つ時間(秒)．入力を止めない画面なので DLL より長く待つ
    public static let settingsAppResponseTimeout = 2.0
    /// 設定の画面がファイルの読み込み・書き出しを待つ時間(秒)．大きな辞書のファイルも読み終えられる長さにする
    public static let settingsAppFileTimeout = 60.0
    /// Windows の設定の画面がエンジンにつながらないとき，つなぎ直す間隔(秒)
    public static let settingsAppReconnectInterval = 3.0
    /// Windows のエンジンが，設定の画面などが書き換えた設定のファイルを読み直すために見る間隔(秒)
    public static let settingsFileWatchInterval = 2.0
    /// エンジンへの要求が来なくなってから，使い終わったメモリーを OS に返すまでの時間(秒．Linux)．
    /// 返しているあいだに次のキーが来ると，そのキーは返し終わるまで待つことがある．待つ時間は，たまっている量で決まる．
    /// 長くためてから返す(400 文のあとで 0.2〜0.4 秒)と 1 打が 0.2 秒近く遅れることがあったので，短く休むたびに少しずつ返す
    public static let freedMemoryReturnDelay = 1.0
    /// エンジンへの要求が来なくなってから，合議の相手のモデル(jinen)を手放すまでの時間(秒．Windows と Linux)．
    /// 手放しても変換の結果は変わらず，次の合議で読み直す(その 1 回だけ時間が増える)
    public static let jinenReleaseDelay = 120.0
    /// 合議の相手のモデル(jinen)を読めなかったとき，もう一度読むまでの時間(秒)．一時的なメモリ不足なら，そのあと使えるようになる．短いと，読めないあいだ何度も待たせる
    public static let modelRetryDelay = 60.0
    /// 使い方の記録を，何回ごとにファイルへ書くか
    public static let usageSaveInterval = 20
    /// 読みから引いた記号を，候補の上から何番目に差し込むか
    public static let symbolCandidateOffset = 3
    /// 丸数字・漢数字などに書き換える数の桁数の上限(NumberForms)．位付きの漢数字は「兆」の位(16 桁)まで書ける
    public static let maximumNumberFormDigits = 16
    /// 数字を区切る桁数(NumberForms の 3 桁区切り)
    public static let numberGroupSize = 3
    /// 読みで引いた絵文字の候補を出す位置(1 から数えた何番目か)と数(EmojiPlacement)．
    /// 分岐図の見えている枝(latticeCandidatesPerSegment)と一覧の 1 ページ目に入り，第 1 候補にはならない位置にする．
    /// 決めた根拠は操作の数の評価(R-25)．位置は 2 から，数は 1 から選べる
    public static let emojiCandidatePosition = 4
    public static let emojiCandidatePositionRange = 2...9
    public static let emojiCandidateCount = 2
    public static let emojiCandidateCountRange = 1...5
    /// 絵文字の候補を出す読みの長さの下限．1 文字の読み(「は」「に」「し」)は助詞や語の切れ端として文節になりやすく，
    /// 絵文字(🦷・2️⃣・💀)を出しても本当の候補を押し下げるだけなので出さない
    public static let minimumEmojiReadingLength = 2
    /// 文節の長さを変えたとき(⇧← ⇧→)に，すぐに分け直す後ろの文節の数．それより後ろは打鍵の合間に分け直す
    public static let resizeResegmentedSegments = 2
    /// 文節格子の列ごとに見せる候補の数
    public static let latticeCandidatesPerSegment = 5
    /// Zenzai が 1 回の変換で推論する回数の上限．小さいほど速く，大きいほど精度がよい(azooKey の既定は 10)
    public static let zenzaiInferenceLimit = 10
    /// 入力中の表示(ライブ変換)で Zenzai を使ってよい 1 回の時間の目安(秒)．Zenzai の変換の時間の移動平均がこれを超える環境では，
    /// 打鍵が止まる前の表示に Zenzai を使わない(R-01 の 1 キー 50ms に，Zenzai 以外の処理と DLL との往復の分を残す)
    public static let zenzaiTypingBudget = 0.025
    /// プロセスを終えるとき，学習と記録を書き出すために待つ時間の上限(秒)．裏の推論が変換器を放すまでの時間に使う
    public static let exitFlushLimit = 1.0
    /// 終わるように頼まれてから，書き出しが済まなくてもプロセスを終えるまでの時間(秒)．サインアウトやシャットダウン・更新を待たせない
    public static let exitLimit = 3.0
    /// Zenzai の変換の時間の移動平均で，新しく測った時間に掛ける重み
    public static let zenzaiCostSmoothing = 0.3
    /// AI モデル(Zenzai と jinen)に渡す左の文脈の最大の長さ(文字数)．アプリから読む入力位置の前の文字の長さでもある．
    /// 2026-12-19 に，Wikipedia の連続した文(約 900 文)で 20・40・80・120 字を比べ，40 字より直った文が 6，壊れた文が 0 だった 80 字にした(120 字も同じ結果)
    public static let maximumLeftContextLength = 80
    /// 確定したあと，次の入力で使う左の文脈を AI モデルに前もって読ませはじめるまでの時間(秒)．この間にキーが来たら読ませない
    /// (打っているあいだは，読ませる計算が打鍵の処理と計算の場所を取り合わないように，打鍵が止まっているときだけ動かす)
    public static let contextWarmupDelay = 0.3
    /// 検証木で文節を採点するときに，右の文脈として渡す後ろの文節の文字数の上限
    public static let maximumRightContextLength = 40
    /// 候補を Zenzai でまとめて採点する(検証木)ときの，1 回の推論で評価するトークンの数の上限(根を含む)．
    /// 時間はおおむねこれに比例する
    public static let candidateTreeTokenLimit = 192
    /// 採点 1 回(プロンプトを評価し直す時間を含む)の時間の移動平均がこれを超える環境では，打鍵の合間に前もって求めた点数だけを使い，
    /// Space では採点を待たない(秒)．GPU の無い Windows を見込む
    public static let candidateScoringSlowThreshold = 0.03
    /// 採点が遅い環境とみなしたあと，速さを測り直すために 1 回採点するまでの間(秒)
    public static let candidateScoringProbeInterval = 30.0
    /// 検証木に入れる候補の数の上限
    public static let candidateTreeCandidateLimit = 16
    /// 合議(ADR 0016 の案 2)で，別のモデル(jinen)の候補を第 1 候補にするかを決めるとき，別のモデルの対数確率にかける重み
    /// (FirstCandidateArbitration)．評価用の文で第 1 候補の正解がどのセットでも減らない値を選んだ
    public static let fusionOtherModelWeight = 0.5
    /// 合議で，別のモデルの候補が今の第 1 候補を上回らなければならない差(対数確率)
    public static let fusionMargin = 2.0
    /// 合議で 2 つの表記をメインのモデル(Zenzai)で比べるときの，検証木のトークンの数の上限．長い文の 2 つの表記が入る数にする
    public static let fusionScoringTokenLimit = 256
    /// 自作のかな漢字変換のエンジン(HajimeConverter)の値．いまの辞書(0.6.2 の中身)の品詞の番号に合わせた値
    /// 文頭と文末の品詞の番号
    public static let converterBeginClass = 0
    public static let converterEndClass = 1316
    /// 辞書に無い 1 字(未知語)の品詞(一般名詞)とコスト．辞書の語より十分大きくし，辞書の語でつなげない所だけで使う
    public static let converterUnknownClass = 1285
    public static let converterUnknownCost: Float = 40
    /// 自作のエンジンで，読みの同じ区間に置く語の数の上限(語のコストの小さい順)
    public static let converterMaximumWordsPerSpan = 32
    /// 自作のエンジンで，位置ごとに先に進める状態の，いちばんよい状態からのコストの差と数の上限
    public static let converterStateCostMargin: Float = 30
    public static let converterMaximumStatesPerPosition = 64
    /// 自作のエンジンで，文の終わりにも品詞の接続のコストを足すか(今のエンジンと同じく足さない．足さないほうが 1 語の入力の正解が多い)
    public static let converterAddsEndConnection = false
    /// 自作のエンジンで経路に使う辞書の語のコストの上限と，表記の字の数で割って上限を下げる量(今のエンジンの足切りと同じ値: 値 −17 と 2 / 字の数)
    public static let converterWordCostLimit: Float = 17
    public static let converterWordCostLengthAllowance: Float = 2
    /// 上の上限を，記号だけで書く語(「。」の言い換えの「…」など)にだけかけるか．すべての語にかけると，めずらしい固有名詞が経路に入らず正解が減る(開発用で確かめた)
    public static let converterLimitsSymbolWordsOnly = true
    /// 自作のエンジンで，格子の語ごとに残す状態の数
    public static let converterBeamWidth = 8
    /// 自作のエンジンの学習のファイルの名前(学習のデータのディレクトリに置く)
    public static let converterLearningFileName = "learning.json"
    /// 自作のエンジンの辞書(HJCD)のファイルの名前(同梱の辞書のディレクトリに置く)
    public static let converterDictionaryFileName = "dictionary.hjcd"
    /// 自作のエンジンの学習: 語ごとには覚えない語の左の品詞(助詞・助動詞・接頭詞・接尾の名詞・記号・文の始まりと終わり．今のエンジンと同じ)と，回数の上限
    public static let converterUnlearnedClasses: [ClosedRange<Int>] = [147...554, 557...560, 1297...1305, 6...9, 0...0, 1316...1316]
    public static let converterLearningMaximumCount = 255
    /// 自作のエンジンの候補の一覧: 文全体の候補と頭の文節の候補の数，特別な候補を頭の語の並びに入れる位置(今のエンジンと同じ)
    public static let converterSentenceCandidateCount = 5
    /// 自作のエンジンの探索で，状態ごとに持ち回る経路のうち表記が同じものを 1 本にする(文の候補の幅を保つ)
    public static let converterKeepsDistinctTexts = true
    public static let converterClauseCandidateCount = 5
    public static let converterSpecialCandidateIndex = 5
    /// 読みをそのままカタカナ・ひらがな・大文字にした候補の値と，その品詞(固有名詞)と意味の番号(一般)．値は大きいほどよい(今のエンジンと同じ)
    public static let converterKatakanaValue: Float = -14
    public static let converterHiraganaValue: Float = -14.5
    public static let converterUppercasedValue: Float = -14.6
    public static let converterAsTypedClass = 1288
    public static let converterAsTypedMeaning = 501
    /// カタカナの語らしさ: この字があればカタカナの候補の値に掛ける数(今のエンジンと同じ)
    public static let converterKatakanaFactors: [(characters: String, factor: Float)] = [("プヴペィフ", 0.5), ("ュピポ", 0.6), ("パォグーム", 0.7)]
    /// 自作のエンジンの特別な候補の値(大きいほどよい．今のエンジンと同じ値): 和暦 → 西暦，西暦 → 和暦(改元の年の前の元号は 1 つ低い)，桁区切りと時刻，U+ の字，版，メールアドレス(@ の前が無いとき)
    public static let converterWesternYearValue: Float = -15
    public static let converterEraYearValue: Float = -18
    public static let converterAlternativeEraYearValue: Float = -19
    public static let converterNumberFormValue: Float = -10
    public static let converterCharacterCodeValue: Float = -10
    public static let converterVersionValue: Float = -30
    public static let converterEmailValue: Float = -13
    public static let converterEmailWithoutNameValue: Float = -20
    /// 特別な候補の品詞(固有名詞・一般名詞)と意味の番号(一般・年)
    public static let converterCommonNounClass = 1285
    public static let converterYearMeaning = 237
    /// メールアドレスの @ のあとに続けるドメイン(よく使う順)
    public static let converterEmailDomains = [
        "gmail.com", "icloud.com", "yahoo.co.jp", "au.com", "docomo.ne.jp", "excite.co.jp", "ezweb.ne.jp", "googlemail.com", "hotmail.co.jp",
        "hotmail.com", "i.softbank.jp", "live.jp", "me.com", "mineo.jp", "nifty.com", "outlook.com", "outlook.jp", "softbank.ne.jp",
        "yahoo.ne.jp", "ybb.ne.jp", "ymobile.ne.jp",
    ]
    /// 文節の切れ目の決まりに使う品詞(いまの辞書の番号)．前の文節に付く語(記号・助詞・助動詞)，接尾語(接尾の名詞)，接頭語
    public static let converterAttachingClasses: [ClosedRange<Int>] = [4...10, 147...554]
    public static let converterSuffixClasses: [ClosedRange<Int>] = [1297...1305]
    public static let converterPrefixClasses: [ClosedRange<Int>] = [557...560]
    /// 意味なしの意味の番号
    public static let converterNoMeaning = 500
    /// 語をその読みで読む割合(ReadingShares)に渡す品詞の種類(辞書 0.6.2 の品詞の番号．前のエンジンと同じ分け方)．
    /// 1 語で立つ体言，付く語(接頭詞・固有名詞と数・接尾の名詞)，後ろに体言が続くときだけの活用の形，名詞，後ろに語が付くもの
    public static let converterStandingClasses: [ClosedRange<Int>] = [1281...1285, 1287...1287, 1296...1296, 1306...1307, 1314...1314]
    public static let converterShareAttachingClasses: [ClosedRange<Int>] = [557...560, 1289...1295, 1297...1305]
    public static let converterStemClasses: [ClosedRange<Int>] = [565...565, 575...575, 601...601, 776...777, 888...888, 899...899, 909...909, 1117...1129]
    public static let converterNounClasses: [ClosedRange<Int>] = [1283...1314]
    public static let converterHostClasses: [ClosedRange<Int>] = [11...146, 557...1280, 1283...1314]
    /// 読みの前後の点を足す内容語の左の品詞(助詞・助動詞・記号でない語．前のエンジンと同じ範囲)
    public static let converterContentWordClasses: [ClosedRange<Int>] = [1...3, 10...146, 555...1315]
    /// 仲裁役(CandidateArbiter)の値．Zenzai を使わない変換で，古典エンジンの上位の候補を nihongoKit の点数で選び直す．
    /// 4 つとも，nihongoKit を学習した側が決めた値．モデルを替えたら，学習した側の値に替える
    /// 選び直す読みの字数の下限(n)．学習した側が開発用の途中までの読み 21,381 行で測ると，仲裁役は全体で +1.02 ポイント伸びたが，
    /// 読みが 1〜3 字の行だけは −0.90 ポイント下がったので，4 字から選び直す
    public static let arbiterMinimumReadingLength = 4
    /// 古典エンジンの点数(上から下がるようにそろえたもの)の 1 番と 2 番の差が，これより小さいときだけ選び直す(m)
    public static let arbiterScoreGap = 15.0
    /// 比べる古典エンジンの候補の数(K)
    public static let arbiterCandidateCount = 5
    /// 選ぶときに nihongoKit の対数確率にかける重み(w)．古典エンジンの点数には重みをかけない．
    /// 読みの字数で 2 つに分ける(短い読みは arbiterShortReadingWeight)．学習した側が開発用の 7 組 15,088 行で選んだ値(松 72,000 歩で古典だけより +1.32 ポイント．
    /// 分けずに w 1 だと +0.76 で，19 字以下の読みで選び直して崩す行が増えた)．公開のときの 27 項目でも，松 48k は分けたほうが分けないより上だった(Q4_K_M で 88.50% と 88.41%)
    public static let arbiterModelWeight = 2.0
    /// 読みがこの字数より短いときは，nihongoKit の対数確率に arbiterShortReadingWeight をかける(0 なら分けず，どの読みも arbiterModelWeight)
    public static let arbiterShortReadingLength = 8
    /// 短い読み(arbiterShortReadingLength 字より短い)で，nihongoKit の対数確率にかける重み
    public static let arbiterShortReadingWeight = 0.5
    /// 仲裁役で候補を nihongoKit で採点する(検証木)ときの，トークンの数の上限．比べる候補(arbiterCandidateCount 個)がどれも入る数にする．
    /// 文節の採点の上限(candidateTreeTokenLimit)では，長い読みで下の候補が入らず，比べずに終わることがあった(学習した側の試験の文で，選び直した 32 行のうち 3 行)
    public static let arbiterTreeTokenLimit = 512
    /// 仲裁役で，nihongoKit が読みに沿って作った文(Zenzai と同じ，格子で許される字だけで 1 字ずつ作る変換の 1 位)も 1 つ比べるか．
    /// 竹(take-tv2s1000)では評価の 1,063 問で，作らないとき 920 問，作ると 912 問(罰 0)・921 問(罰 −6)で，CPU は 1.5 倍になった．
    /// 松 48k でも，学習した側が開発用の 7 組で選んだ一番よい条件(読み 60 字以上だけ作る，罰 0)で +2 行，時間は +7.1% だったので，既定では作らない
    public static let arbiterGenerates = false
    /// 仲裁役で nihongoKit が作った文の古典の点に足す点(罰)
    public static let arbiterGenerationPenalty = 0.0
    /// 仲裁役で nihongoKit に文を作らせるのは，古典の点数の 1 番と 2 番の差がこれより小さいときだけ(選び直す読みの中で絞る)
    public static let arbiterGenerationScoreGap = arbiterScoreGap
    /// 仲裁役で nihongoKit に文を作らせる読みの字数の下限
    public static let arbiterGenerationMinimumReadingLength = 0
    /// 仲裁役で nihongoKit が文を作るときに推論する回数の上限(Zenzai の zenzaiInferenceLimit と同じ考え方)
    public static let arbiterInferenceLimit = zenzaiInferenceLimit
    /// 仲裁役の規則(上の値)
    public static let candidateArbiter = CandidateArbiter(minimumReadingLength: arbiterMinimumReadingLength, scoreGap: arbiterScoreGap,
                                                          candidateCount: arbiterCandidateCount, modelWeight: arbiterModelWeight,
                                                          shortReadingLength: arbiterShortReadingLength, shortReadingWeight: arbiterShortReadingWeight,
                                                          generates: arbiterGenerates, generationPenalty: arbiterGenerationPenalty,
                                                          generationScoreGap: arbiterGenerationScoreGap,
                                                          generationMinimumReadingLength: arbiterGenerationMinimumReadingLength)
    /// 自作のエンジンの仲裁役の決まり．読みの字数によらず呼ぶ(1 字から．Mozc を土台にした辞書の古典の点の幅で，3 字以下でも選び直すと伸びた)
    public static let converterArbiterMinimumReadingLength = 1
    /// 自作のエンジンの仲裁役が比べる，一覧の文の候補の数(上から)
    public static let converterArbiterCandidateCount = 5
    /// 自作のエンジンの仲裁役が比べる文の数の合計．一覧の文の候補がこれより少なければ，広げた探索の文を足してこの数まで比べる
    /// (長い文では正解が一覧の上位に無く，少し点の低い経路にあることが多いため)．0 なら足さない．
    /// 今の nihongoKit(一覧の上位 5 個から選ぶ練習をしたもの)で 16 にすると深い候補を選んで外す(papersdev 167 → 163)ので，
    /// 深い候補から選ぶ練習をしたモデルと深い候補の歯止めが入るまで 0
    public static let converterArbiterWideCount = 0
    /// 深い候補の歯止め．一覧の文の候補の数(converterArbiterCandidateCount)より下の候補は，そろえた点(上から順に，それまでの一番低い点に
    /// 置き換えたもの)が 1 位よりこの点差を超えて低ければ比べない．開発用の 64 個の一覧と mv6a で，K=16 のとき 15 がよかった(Windows の測り)
    public static let converterArbiterWideScoreGap = 15.0
    /// 仲裁役が広げる探索で残す経路の数
    public static let converterArbiterSearchCount = 64
    public static let converterArbiter = CandidateArbiter(minimumReadingLength: converterArbiterMinimumReadingLength, scoreGap: arbiterScoreGap,
                                                          candidateCount: converterArbiterCandidateCount, modelWeight: arbiterModelWeight,
                                                          shortReadingLength: arbiterShortReadingLength, shortReadingWeight: arbiterShortReadingWeight,
                                                          generates: false, generationPenalty: arbiterGenerationPenalty,
                                                          generationScoreGap: arbiterGenerationScoreGap,
                                                          generationMinimumReadingLength: arbiterGenerationMinimumReadingLength)
    /// 採点が遅い環境で，分岐図を出してからこの時間(秒)のうちに点数が求まったら，候補を並べ替えて出し直す．
    /// 過ぎたら，見て選ぼうとしている候補を動かさないよう並べ替えない
    public static let shownReorderWindow = 0.3
    /// 打鍵が止まってから，別のモデルとの合議を求め始めるまでの時間(秒)．打ち続けているあいだは求めない
    public static let fusionStartDelay = 0.15
    /// 打鍵の合間に合議を進める手順の数のうち，jinen のトークンの数(読みの長さの 2 倍)のほかに要る分(プロンプト・読みにそろえる・採点と余り)．
    /// 点数を足して選ぶとき(CombinedSelection)は，候補を集める 1 歩と，比べる候補の数だけの採点の歩が入る
    public static let fusionExtraSteps = 20
    /// 合議の 1 歩(推論 1 回など)の時間の移動平均がこれを超えたら(秒)，打鍵の合間に前もって求めた結果だけを使い，Space では求めない
    public static let fusionSlowStepThreshold = 0.008
    /// 合議で，AI モデル・言語モデル・探索の点数を足して第 1 候補と候補の並びを決めるときの重み(CombinedSelection)．
    /// モデルの重みは，メインのモデル(Zenzai)，もう一方のモデル(jinen)の順．重みの数だけのモデルで採点する．
    /// 探索の中で言語モデルの点を足す変換が使えるときだけ使う．データの点数の目盛りに合わせた値なので，データを替えたら決め直す．
    /// 2026-12-12 に，書き方を直した文から作ったデータ(言語モデル・文字の並び・組・まとまり・読みの文脈)を渡したエンジンの中の点数から決めた:
    /// Tatoeba の 4,000 文の前半 2,000 文で，候補の中から正解の文を選ぶ確率がいちばん高くなる値．
    /// この 2,000 文の第 1 候補の正解は 86.5% → 93.0%(直った 154，壊れた 24)．モデルを 1 つにしたときの値は 0.7608，0.1347，0.0537，-0.5348(92.3%)
    public static let combinedSelectionWeights = CombinedSelection.Weights(models: [0.5170, 0.3858], table: 0.1435, search: 0.0448, missing: -0.8373)
    /// モデルを 1 つだけ使うときの重み(combinedSelectionWeights と同じ文で決めた値)．合議の前に，文がここで終わる見込みを混ぜるときに使う
    public static let singleModelSelectionWeights = CombinedSelection.Weights(models: [0.7608], table: 0.1347, search: 0.0537, missing: -0.5348)
    /// 文全体の候補を学習した重みで選び直せたとき(SentenceRanking)の重み．探索の値の代わりに，選び直しに使った点数(learned)を足す．
    /// 選び直しの重みと言語モデルの点数の目盛りに合わせた値なので，どちらかを替えたら決め直す．
    /// 2026-12-13 に，Tatoeba の 2,000 文・書き分けの文と 1 語の開発用の半分で決め，残りの開発用の 7,563 行で確かめた
    /// (combinedSelectionWeights から，直った 75 行，壊れた 40 行)
    public static let learnedSelectionWeights = CombinedSelection.Weights(models: [0.4530, 0.4112], table: 0.1006, search: 0, learned: 0.2236, missing: -1.1889)
    /// AI を使わない変換(固定エンジン)の 1 番目と 2 番目の点差(文全体の候補を選び直した点)がこの値を超えたら，AI に尋ねずに 1 番目で決める．
    /// 2026-12-24 に，開発用の 8,191 文で，AI をすべて使ったときと比べてどの評価軸の正解も減らない値から選んだ(AI を使う文は 3 分の 2 になる)
    public static let settlingMargin = 5.0
    /// combinedSelectionWeights と learnedSelectionWeights の点どうしの関係．使わないモデルがあるときの重みを，ここから計算する(SelectionCovariance)．
    /// 2026-12-24 に，開発用の 8,191 文の候補の点から求めた
    public static let selectionCovariance = SelectionCovariance(models: 2, values: [
        [19.3232, 15.6415, 9.8448, 38.3588, 8.7344, -0.0274],
        [15.6415, 22.6370, 5.6472, 37.1976, 8.5562, 0.1885],
        [9.8448, 5.6472, 29.5791, 48.9193, 10.7750, -0.3928],
        [38.3588, 37.1976, 48.9193, 172.0173, 37.3515, -0.3301],
        [8.7344, 8.5562, 10.7750, 37.3515, 8.5157, -0.0806],
        [-0.0274, 0.1885, -0.3928, -0.3301, -0.0806, 0.0330],
    ])
    /// メインのモデルまでの点を足した，1 番目と 2 番目の点差がこの値を超えたら，別のモデルに尋ねない．
    /// 2026-12-24 に，開発用の 8,191 文で，すべての文で尋ねたときと正解の数が同じになる値から選んだ(尋ねる文は半分以下になる)
    public static let otherModelMargin = 4.0
    /// AI を使わない変換の点差がこの値以上のときだけ，別のモデルに尋ねる前に，メインのモデルまでで決められるかを確かめる．
    /// 点差がこれより小さい文では，確かめても決まるのは 1〜3 割で，採点の分だけ遅くなる(3 以上では 5〜7 割が決まる．2026-12-24，開発用の 8,191 文)
    public static let screeningGap = 3.0
    /// 読みがこの長さ以上の文では，点差に関わらず別のモデルに尋ねる．長い文では，正しい文が別のモデルの変換にしか無いことがある
    public static let otherModelLongReading = 40
    /// 点数を足して選ぶときに比べる，言語モデルを使わない変換の文全体の候補の数(値の高い順)
    public static let combinedSelectionSearchCount = 5
    /// 点数を足して選んだ第 1 候補の，ひらがなを漢字に替えただけの表記(NotationPromotion)を，点数の差がこの値(足した点数の目盛り)以内なら第 1 候補にする．0 以下なら替えない．
    /// 2026-12-18 に，Tatoeba・ウェブ・Wikipedia の開発用の文(約 1,500 文の抜き取り)で，壊れた文が 0 のまま直った文が最も多い幅から選んだ
    public static let notationPromotionMargin = 0.8
    /// 文がここで終わる見込み(SentenceEndMixture)．0 なら混ぜない．途中で確定する文もあるので 1 にはしない．
    /// 0.5 と 0.9 を，終助詞の文 896 とふつうの文 500 で比べて選んだ(終助詞が漢字になる文は 37 → 0.5 で 18，0.9 で 2．2026-12-22)．
    /// 使うのは，1 番目の候補の終わりが文を終われない形のときだけ(SentenceEnding)
    public static let sentenceEndProbability = 0.9
    /// 文の終わりの読みがこれなら，終わりの漢字(すぐに寝)を終助詞のかなにした文も候補にする(SentenceEnding)
    public static let sentenceFinalEndings = ["ね", "よ", "な", "わ", "さ", "の", "か", "ぞ", "ぜ", "や", "よね", "よな", "かな", "かね", "かよ", "のか", "のね", "のよ", "のさ", "わね", "わよ", "さね"]
    /// 一覧で，点数を足して並べた候補を，文節を替えた文を挟まずに続けて出す数
    public static let listRankedLeadCount = 3
    /// 打鍵が止まったあと，複数の変換器の結果を文節ごとに比べる(読み直し)ときの値．調整用の文 1,000 文(評価の文とは別)で決めた．
    /// この組で，正しい文に別の候補が出るのは 1.5%(813 文のうち 12)，誤った文では 18%(187 文のうち 34)，出たうち役に立つのは 46 のうち 26．
    /// 古典的な変換だけが出した別の表記は見せない(-∞)．検証木の点数の差で絞って足しても，役に立つ文は増えず，正しい文に出る文が増えた．
    /// 採点も要らなくなり，打鍵が止まったあとの AI モデルの推論を増やさない
    public static let rereadingScoreMargin = -Double.infinity
    /// 合議の相手のモデルだけが出した別の表記は，合議の点数の差(相手のモデルの文 − 見えている文)が，この値の符号を変えたもの以上のときだけ見せる
    public static let rereadingFusionMargin = 2.0
    /// 別の表記に替えた文の，言語モデルの点が，見えている文の点よりこれ(自然対数)を超えて低ければ見せない．
    /// 調整用の文で数えると，正しい文に余計に出た候補の多くはこの差が大きい(待ちに → 街に は 7.9，携帯が → 形態が は 11)
    public static let rereadingSentenceMargin = 2.0
    /// 1 回の読み直しで見せる割れ(食い違った文節)の数の上限
    public static let rereadingTagLimit = 2
    /// 割れ 1 つに添える別の候補の数の上限
    public static let rereadingAlternativeLimit = 2
    /// 1 回の読み直しで検証木の採点にかける文節の数の上限
    public static let rereadingScoringLimit = 3
    /// 割れた文節が文節の数のこの割合を超えたら，変換器のどれかが崩れているとみなして 1 つも見せない
    public static let rereadingMarkRatioLimit = 0.5
    /// 打鍵が止まってから，複数の変換器の結果を比べて変換が分かれた所を示すまでの時間(秒)
    public static let rereadingDelay = 1.0
    /// 結果がそろった所を薄くするときの字の色(0xRRGGBB)．入力先の背景の色は分からないので，明るい背景でも暗い背景でも読める中間の灰色にする．
    /// Windows の TSF の DLL(display_attribute.rs)と IBus(engine.cpp)にも同じ値を置く
    public static let agreedTextGray = 0x8E8E93
    /// 読み直しが rereadingDelay からこれ(秒)たっても終わらなければ，その入力では示さない．遅れて出たチップで Tab の意味が変わらないようにする
    public static let rereadingPatience = 3.0
    /// チップ(別の候補のウィンドウ)を出しておく時間(秒)．利用者が操作しなくても出るので，席を離れたあいだ出したままにしない
    public static let rereadingChipLifetime = 20.0
    /// 読み直す読みの長さの上限(文字数)．長い読みは変換も採点の文脈も長くなる
    public static let rereadingMaximumReadingLength = 60
    /// 設定のファイルの大きさの上限(docs/dev/SECURITY-MODEL.md の「外から来るファイル」)．ユーザー辞書を上限いっぱい(10,000 語，読み 32 字，語 64 字)に登録しても，
    /// ふつうの文字なら 1 語 450 バイトほどで約 4.5MB に収まるので，余裕を見て倍にした．
    /// 結合文字を重ねた語のように 1 字が何バイトにもなる場合は超えうるが，書く前に大きさを確かめて断るので，ファイルは壊れない
    public static let maximumSettingsFileBytes = 9 * 1024 * 1024
    /// 同期のファイルの大きさの上限．設定とユーザー辞書と削除の記録が入る
    public static let maximumSyncFileBytes = 2 * maximumSettingsFileBytes
    /// 設定を変えてから同期のファイルに書くまで待つ時間(秒)．続けて変えたときに何度も書かないため
    public static let syncWriteDelay = 2.0
    /// 同期のファイルがほかの Mac で変わったかを確かめる間隔(秒)
    public static let syncPollInterval = 60.0
    /// 同期のフォルダの読み書きを待つ上限(秒)．クラウドのフォルダで手元に無いファイルを読むと時間がかかるため．過ぎたら次の同期でやり直す
    public static let syncFileTimeout = 15.0
    /// 設定の画面から頼まれたファイルの読み書き(大きな辞書の取り込みなど)を待つ上限(秒)
    public static let settingsFileTaskTimeout = 300.0
    /// 使い方の記録のファイルの大きさの上限．回数だけなので小さい
    public static let maximumUsageFileBytes = 16 * 1024
    /// 語の意味の注釈(R-08)に出す意味の数(既定)と，選べる範囲．辞書の順に出す．多いと候補のウィンドウが縦に長くなる
    /// 分岐図で，1 つのまとまりに出す文節の数の上限．文節へ移るキーが 8 つなので，キーがいつも足りる数にする．0 は区切らない
    public static let branchSegmentsPerGroup = 8
    public static let branchSegmentsPerGroupRange = 0...8
    /// 変換して分岐図を出した直後に，幹の上(文節)を選んだ状態にする
    public static let branchStartsOnTrunk = true
    /// 変換中の → ← キーの動き．既定は，先の枝の丸があれば丸へ，無ければ次の文節へ移る(今までの動き)
    public static let convertingArrowStyle = ConvertingArrowStyle.segment
    public static let meaningSenseLimit = 3
    public static let meaningSenseLimitRange = 1...5
    /// ユーザー辞書に登録できる語の数と，読み・語の長さの上限．設定ファイルが大きくなりすぎないようにする
    public static let maximumUserDictionaryEntries = 10_000
    /// 単語を登録するときに選んでおく品詞
    public static let userWordClass = WordClass.noun
    /// 品詞を書いていない語(品詞を選べるようになる前に登録した語)の品詞．それまでと同じに変換するため固有名詞にする
    public static let legacyUserWordClass = WordClass.properNoun
    /// アプリの扱いの規則の上限(CSV で取り込むとき)
    public static let maximumProfileRules = 1_000
    /// 「IME のオンオフを記憶」で覚えておくアプリの数
    public static let maximumRememberedApplications = 256
    public static let maximumProfileRuleFileBytes = 256 * 1024
    public static let maximumApplicationIdentifierLength = 255
    /// 保存できるカスタムテーマの数と名前の長さの上限
    public static let maximumCustomThemes = 50
    public static let maximumThemeNameLength = 40
    public static let customThemeCornerRadius = 12.0
    public static let customThemeCornerRadiusRange = 0.0...24.0
    /// カスタムテーマで文字と背景に求めるコントラスト比(WCAG 2.2 AA)．下回れば設定の画面で知らせる
    public static let minimumTextContrast = 4.5
    /// 候補の横に添える説明の文字を，もとの文字から薄くするときの濃さ(design/tokens の opacity.candidate.selected-detail と同じ)
    public static let detailTextOpacity = 0.7
    /// カスタムテーマで印(修正の下線)と背景に求めるコントラスト比
    public static let minimumMarkContrast = 3.0
    /// 1 ページに出す候補の数を選べる範囲(番号キー 1〜9 で選べる数まで)
    public static let candidatesPerPageRange = 3...9
    /// 候補を表に広げたときの列の数を選べる範囲
    public static let candidateGridColumnsRange = 2...6
    /// ライブ変換で漢字にするまでの待ち時間・打ち間違いを見直すまでの待ち時間・モードの表示の時間を選べる範囲(秒)
    public static let liveConversionDelayRange = 0.1...1.5
    /// ライブ変換しない読みの長さを選べる範囲(文字)．0 はすべてライブ変換する
    public static let liveConversionSkipLengthRange = 0...10
    /// 入力中の候補を出さない件数(この件数以下ならウィンドウを出さない)の範囲．0 なら候補があれば出す．上は出せる候補の数の 1 つ手前まで
    public static let suggestionSkipCountRange = 0...(suggestionCount - 1)
    /// 英単語にしない読みの長さを選べる範囲(文字)．0 は長さで区別しない
    public static let englishSkipLengthRange = 0...10
    public static let correctionDelayRange = 0.4...3.0
    public static let rereadingDelayRange = 0.5...5.0
    /// 分岐図の候補を並べ替えて出し直してから，番号キーが出し直す前の並びを指すとみなす時間(ミリ秒)．
    /// 画面が変わったのを見てから押し直すまでには，これより長くかかる(目で見て押すまでの反応の時間は，速い人で 200 ミリ秒ほど)
    public static let numberKeyReactionMilliseconds = 250
    /// 修飾キー(左右の Alt など)を単独で押したとみなす，押してから離すまでの時間の上限(ミリ秒)．
    /// 押し続けてマウスと組み合わせたときなどに，切り替えのキーとして働かせない．Rust の tsf の solo.rs と同じ値
    public static let soloKeyMilliseconds = 400
    /// CapsLock の押下の知らせが，ロックの状態が同じまま続けて届いたとき，同じ押下の知らせとみなす時間の上限(ミリ秒)．
    /// 押したときと離したときの両方を知らせるキーボードで，1 回の押下を 2 回にしない
    public static let capsLockNoticeMilliseconds = 300
    /// 親指シフト入力で，文字のキーと親指キーを同時に打ったとみなす時間(ミリ秒)と，選べる範囲・刻み(Settings.thumbShiftWindow)．
    /// 「NICOLA配列規格書」の 5.2 は，50〜200 ミリ秒が妥当とし，例を 100 ミリ秒で示している
    public static let thumbShiftWindow = 100
    public static let thumbShiftWindowRange = 50...200
    public static let thumbShiftWindowStep = 10
    /// 文字・親指の順に押し，親指キーを押してから文字のキーを離すまでの時間のこの倍より，押した時刻のずれのほうが長ければ，
    /// 続けて打ったキーがたまたま重なったとみなす(規格書の 5.5.2 の n．値は実装が決める)
    public static let thumbShiftOverlapRatio = 3.0
    /// 入力中の予測を，打鍵が止まってから出すまでの時間(秒)と，選べる範囲(Settings.predictionDelay)
    public static let predictionDelay = 0.5
    public static let predictionDelayRange = 0.1...2.0
    public static let modeIndicatorDurationRange = 0.3...3.0
    /// 分岐図で枝が小さくなったとき，大きいほうの大きさと位置を保つ秒数(Settings.branchShrinkDelay．R-17)と，選べる範囲．0 なら保たない
    public static let branchShrinkDelay = 3.0
    public static let branchShrinkDelayRange = 0.0...10.0
    /// 変換して見せている文字の読みを入力位置の近くに出すか(Settings.showsReadingWindow．R-31)
    public static let showsReadingWindow = false
    /// 候補の文字の大きさ(pt)を選べる範囲
    public static let candidateFontSizeRange = 12.0...24.0
    /// 秒の項目(待ち時間・表示時間)を選ぶ刻み(秒)．macOS の SecondsSlider と Windows の設定の画面で使う
    public static let secondsStep = 0.1
    /// 打ち間違いを探す時間の上限(reviewCorrectionTimeout・lateCorrectionTimeout)を設定の画面で選ぶきざみ(秒)
    public static let correctionTimeoutStep = 1.0
    public static let maximumUserDictionaryReadingLength = 32
    public static let maximumUserDictionaryWordLength = 64
    /// ユーザー辞書の語のコメントの長さの上限．候補のウィンドウでは先頭の userDictionaryCommentShownLength 文字だけを出す
    public static let maximumUserDictionaryCommentLength = 128
    public static let userDictionaryCommentShownLength = 24
    /// 取り込むユーザー辞書のファイルの大きさの上限
    public static let maximumUserDictionaryFileBytes = 4 * 1024 * 1024
    /// リンクした辞書(LinkedDictionary)のファイルが更新されたかを確認する間隔(秒)．
    /// 設定画面の説明(UIStrings.LinkedDictionaries.note と，目録を通した strings.rs の linked::note)はこの値から作る．変えるときは文書も合わせる
    public static let linkedDictionaryCheckInterval = 60.0
    /// リンクした辞書のファイルの確認と読み込みを待つ上限(秒)．つながらないネットワークドライブや，クラウドのフォルダで手元に無いファイルは
    /// 返るまで時間がかかるため(syncFileTimeout と同じ考え方)．過ぎたら読めない扱いにして前回の内容を残し，次の確認でやり直す
    public static let linkedDictionaryFileTimeout = 15.0
    /// リンクできる辞書の数の上限
    public static let maximumLinkedDictionaries = 4
    /// リンクする辞書のファイルのパスの長さの上限(UTF-8 のバイト数．Linux の PATH_MAX と同じ)．
    /// 一覧の応答には上限の数のパスが入るので，まとめても 1 つのメッセージ(WireProtocol.maximumMessageBytes)に収まる長さにする
    public static let maximumLinkedDictionaryPathBytes = 4096
    /// リンクした辞書のファイルのサイズの上限．更新のたびに読み直して変換エンジンに渡すので，インポートの上限より小さくする
    public static let maximumLinkedDictionaryFileBytes = 1024 * 1024
    /// リンクした辞書 1 つの単語の数の上限．ユーザー辞書(maximumUserDictionaryEntries)と同じ
    public static let maximumLinkedDictionaryEntries = 10_000
    /// リンクした辞書の一覧を保存するファイルの名前．パスは端末ごとに違うので，同期しない端末ごとの場所に置く
    public static let linkedDictionariesFileName = "linked-dictionaries.json"
    /// 一覧のファイルのサイズの上限．パスが数個なので小さい
    public static let maximumLinkedDictionariesFileBytes = 1024 * 1024
    /// 読み込む決まりの一覧(置き換え・ローマ字など)のファイルの大きさの上限
    public static let maximumRuleListFileBytes = 1024 * 1024
    /// 同梱の辞書(BundledDictionary)のファイルごとの SHA-256 の一覧の大きさの上限．v0.5.3 は 8060 行で約 700KB
    public static let maximumBundledDictionaryManifestBytes = 4 * 1024 * 1024
    /// 同梱の辞書のファイル 1 つの大きさの上限．本文を 1 つにまとめたファイルが約 290MB
    public static let maximumBundledDictionaryFileBytes = 1024 * 1024 * 1024
    /// 起動のときに同梱の辞書が合わなかったとき，確かめ直すまでの時間(秒)．更新の途中で起動したときは，更新が終われば合う
    public static let dictionaryRetryDelay = 60.0
    /// 確かめ直すまでの時間の上限(秒)．合わないたびに倍にし，ここで止める
    public static let maximumDictionaryRetryDelay = 3600.0
    /// 起動のときに同梱のモデルと辞書を確かめた結果の記録(ADR 0017)のファイルの名前．利用者ごとの，この端末だけの場所に置く
    public static let verificationRecordFileName = "verification-record.json"
    /// 記録のファイルの大きさの上限．確かめるもの 5 つで 2KB ほど
    public static let maximumVerificationRecordBytes = 64 * 1024
    /// 取り込む辞書のファイルの大きさの上限．大きな辞書(数十万語)を読めて，取り込みで手元のメモリを使い切らない大きさ
    public static let maximumImportedDictionaryBytes = 256 * 1024 * 1024
    /// 同期のフォルダと運ぶ索引のファイルの大きさの上限．索引は品詞を書き足すので，取り込むファイルより大きくなりうる
    public static let maximumSyncedDictionaryBytes = 2 * maximumImportedDictionaryBytes
    /// 索引を写すときとハッシュを求めるときに一度に読む大きさ
    public static let syncCopyChunkBytes = 1024 * 1024
    /// 取り込む辞書 1 つの語の数の上限
    public static let maximumImportedWords = 3_000_000
    /// 取り込む前に見せる行の数の上限(読めない行と品詞を名詞にする行は先に残す．ImportPreview)
    public static let maximumImportPreviewRows = 1_000
    /// 取り込める辞書の数の上限
    public static let maximumImportedDictionaries = 32
    /// 取り込む語の読みと語の長さの上限
    public static let maximumImportedReadingLength = 32
    public static let maximumImportedWordLength = 64
    /// 取り込んだ辞書の語の点数(大きいほど優先)．文の中の語の点数と，読みのもっともらしさの点の両方に使う．
    /// 読みのもっともらしさでは，登録した語(registeredReadingPlausibility)よりわずかに低くする
    public static let importedWordCost: Float = -6
    /// 一覧で 1 つ下の辞書ほど，語の点数をこれだけ下げる
    public static let importedDictionaryPriorityStep: Float = 0.5
    /// 文脈の条件の辞書を，最近その辞書の語を確定していないときに下げる点数
    public static let importedDictionaryContextPenalty: Float = 4
    /// 文脈の条件の辞書の優先度を上げる，最近確定したその辞書の語の数
    public static let importedDictionaryContextHits = 2
    /// 読み全体と一致する取り込んだ辞書の語を差し込む位置(上から何番目か)
    public static let importedWordCandidateOffset = 1
    /// 「最近」とみなす確定の回数
    public static let importedDictionaryContextWindow = 30
    /// 同梱の専門用語の辞書(R-29)を使うか．分野ごとのオン・オフは TermFieldSettings(既定はすべてオン)
    public static let termDictionary = true
    /// 利用者が設定の画面から追加できる，追加の語彙(拡張辞書．ExtraVocabulary)の版．Mozc を土台にした辞書の束 0.7.0 に，0.6.0-large の語のうち azooKey の辞書に元からあった語を
    /// 除いたものを足した HJCD と索引(https://github.com/KikuchiTomo/Hajime の Releases の models/hajime-converter-dictionary-0.7.0)．
    /// 前の版(0.6.0-large．azooKey の形の辞書)を入れてあれば，ExtraVocabularyStore.discardUnused が消す
    public static let converterExtraVocabularyRelease = ExtraVocabularyRelease(
        version: "0.7.0-large", wordCount: 656_729, archiveBytes: 159_656_538,
        archiveSHA256: "5c0061964fd9f12154ef4f2d6ddc8199311c25a3dc2bb84ef7129790268a40c0",
        manifestSHA256: "09590a6c2e6bf2876603ad2fbe1263dc983ec802d31f317dac3f642ea021c937")
    /// 追加の語彙を置くディレクトリの名前(この端末の利用者だけの場所の中)
    public static let extraVocabularyDirectoryName = "extra-vocabulary"
    /// 同梱の辞書(BundledDictionary)の中の，専門用語の辞書のファイルの名前
    public static let termDictionaryFileName = "terms.tsv"
    /// 同梱の辞書の中の，予測に使う読みの索引(ReadingIndex)のファイルの名前
    public static let readingIndexFileName = "reading-index.bin"
    /// 入力の始まりが，前の語に付く語から始まる割合(20|歳，WWDC|等)．アプリが前の文字を教えないときに使う．
    /// Wikipedia とウェブの文 16 万行の，確定の切れ目になりやすい所(文節の始まりと，英数字から日本語に替わる所)827,643 か所のうち 41,652 か所
    public static let attachedStartShare = 0.0503
    /// 行の先頭が，前の語に付く語(さん，等，時間)から始まる割合．前に何も無いと分かっているとき(欄の先頭)に使う．
    /// Wikipedia とウェブの文の行を 15 万行ずつ数え，30 万行のうち 2,227 行
    public static let attachedLineStartShare = 0.0074
    /// 語がそこで切れたとみる，次の字(句読点，体言に付く助詞と助動詞の始めの字，形容動詞の な，サ変の し・す)
    public static let wordBoundaryFollowers: [Character] = ["。", "、", "！", "？", "の", "が", "を", "に", "は", "と", "も", "で", "へ", "や", "か", "だ", "な", "し", "す"]
    /// 同梱の辞書の中の，語をその読みで読む割合(ReadingShares)のファイルの名前
    public static let readingSharesFileName = "reading-shares.tsv"
    /// 同梱の辞書の中の，再変換に使う表記の索引(SurfaceIndex)のファイルの名前
    public static let surfaceIndexFileName = "surface-index.bin"
    /// 専門用語の辞書の語の点数．取り込んだ辞書の語(importedWordCost)より低くし，ふだんの語の変換に割り込まないようにする
    public static let termWordCost: Float = -10
    /// 読みが通常の辞書の語と重なる専門用語の語の点数(TermWord.Overlap)．同じ読みのふだんの語(「しかん」の 士官)を押しのけたり，
    /// 語の切れ目をまたいで入り込んだり(「ぽんとたたいた」が「ぽんと多対多」)しないよう，さらに低くする
    public static let termOverlappingWordCost: Float = -16
    /// 読み全体と一致する専門用語の辞書の語を差し込む位置(上から何番目か)．取り込んだ辞書の語(importedWordCandidateOffset)より下．
    /// 通常の辞書に同じ読みの語がある語は差し込まず，エンジンの候補の順に任せる
    public static let termWordCandidateOffset = 2
    /// ユーザー辞書の語を文の中の語としてエンジンに渡すときの点数(対数尤度)．辞書の一般名詞(約 30 万語)のうち点の高い方から 1% の語(-10.3)と
    /// 同じくらいにし，専門用語の辞書の語(termWordCost)と同じく，ふだんの語の変換に割り込まないようにする．
    /// 辞書のどの名詞より高い点(-5)にすると，短い読みの語が長い読みの途中に入った候補(「うるさい」の「販る際」)が上に来る．
    /// 読み全体が一致したときに先に出すのは，SupplementedConverter が候補を並べ直して受け持つ
    public static let userDictionaryWordCost: Float = -10
    /// 読みのもっともらしさを求めるとき，利用者が登録した語の読みに与える点．登録したとおりに打った読みを打ち間違いとして直さないよう，
    /// 辞書のどの名詞よりも高くする(文の中の語の点数 userDictionaryWordCost とは分ける)
    public static let registeredReadingPlausibility: Double = -5
    /// 読みのもっともらしさを求めるとき，読みの中で見る登録した語の数の上限．短い読みをたくさん登録していても，変換の回数が増えすぎないようにする
    public static let maximumRegisteredWordsInReading = 4

    /// 設定の画面の，学習した内容の一覧に出す数の上限(新しく使ったものから)
    public static let maximumListedLearnedEntries = 5_000

    /// 利用者が変えられる記号の決まりの数の上限
    public static let maximumSymbolRules = 2_000
    /// 置き換えの決まりと直さない語の数の上限
    public static let maximumCorrectionRules = 2_000
    /// 直さない語の長さの上限
    public static let maximumExceptionLength = 64
    /// 予測に表示しない語句の数の上限
    public static let maximumHiddenPredictions = 2_000
    /// 予測に表示しない語句の長さの上限
    public static let maximumHiddenPredictionLength = 64
    /// 戻した補正から覚える語句の短さの下限(文字数)．これより短い文節は，読み全体を覚える
    public static let minimumRememberedPhraseLength = 2
    /// 置き換えの決まりの打った英字の長さと，置き換える語句の長さの上限
    public static let correctionRuleTypedLength = 2...24
    public static let maximumCorrectionRuleWordLength = 64
    /// 記号の決まりの入力(連続入力は下限も)と記号の長さの上限
    public static let symbolSequenceInputLength = 2...12
    public static let maximumSymbolOutputLength = 200
    /// カスタムテーマの id と書体の名前の長さの上限
    public static let maximumThemeIdentifierLength = 64
    public static let maximumThemeFontNameLength = 128

    // 連想変換(R-18)
    /// 連想の一覧に出す語の数(既定)と，選べる範囲
    public static let associationLimit = 60
    public static let associationLimitRange = 10...300
    /// 連想の候補数を変える刻み
    public static let associationLimitStep = 10
    /// 取り込める連想の辞書の数の上限(同梱の辞書を含む)
    public static let maximumAssociationDictionaries = 8
    /// アプリに同梱した連想の辞書(日本語 WordNet から作った data/thesaurus/wordnet-ja.tsv)．既定で一覧の先頭に置く
    public static let bundledAssociationDictionary = AssociationDictionary(
        id: "8C1F0E2A-5B7D-4E39-9A61-3D2C4B5E6F70", name: "日本語 WordNet", groupCount: 0, isBundled: true)
    /// 同梱の連想の辞書のファイルの名前(アプリの中・Windows のインストール先に置く)
    public static let bundledAssociationFileName = "wordnet-ja.tsv"
    /// 取り込む連想の辞書のファイルの大きさの上限．日本語 WordNet を丸ごと書き出しても 10MB ほどなので余裕を見た大きさ
    public static let maximumAssociationFileBytes = 64 * 1024 * 1024
    /// 連想の辞書 1 つのまとまり(意味)の数の上限
    public static let maximumAssociationGroups = 1_000_000
    /// 1 つのまとまりの語の数の上限．索引は語ごとにまとまりを書き写すので，語の数の 2 乗で大きくなるのを抑える
    public static let maximumAssociationGroupWords = 64
    /// 連想の語と意味の説明の長さの上限
    public static let maximumAssociationWordLength = 64
    public static let maximumAssociationLabelLength = 80

    /// 手書きの線を書き終えてから認識するまで待つ時間(秒)．続けて書く線を待つ
    public static let handwritingRecognitionDelay = 0.6
    /// 手書きの認識を待つ時間の上限(秒)．超えたら候補を出さずに次の線を待つ
    public static let handwritingRecognitionTimeout = 3.0
    /// Windows で候補のウィンドウを出しているあいだ，DLL がマウスで押した候補を取りに来る(wake)間隔(秒)
    public static let candidateClickPollInterval = 0.1
    /// Windows で手書きのウィンドウを開いているあいだ，DLL が選んだ文字を取りに来る(wake)間隔(秒)
    public static let handwritingPollInterval = 0.15
    /// Windows で打鍵が止まったあと，分岐図の候補を 1 文節ずつ前もって求めるために DLL に来てもらう(wake)間隔(秒)
    public static let latticeWarmingPollInterval = 0.01
    /// 入力中の表示を Zenzai なしで求めたとき，打鍵の合間に Zenzai の変換を求めるまでの間(秒)．Windows では DLL に来てもらう(wake)間隔
    public static let deferredConversionPollInterval = 0.005
    /// 打鍵が止まったあとの処理(止まったときの表示・分岐図の先読み)に使う変換を裏で求めているあいだ，届いたかを確かめる間隔(秒)．
    /// 待つあいだメインスレッドは空いていて，次のキーが来ればそちらを先に処理する
    public static let idlePreparationPollInterval = 0.002
    /// 打鍵の合間の Zenzai の変換にかけてよい時間(秒．Windows)．これより長くかかったら，その入力のあいだは打鍵の合間に求めず，
    /// 打鍵が止まったとき(liveConversionDelay)に求める．CPU で推論すると，読みが長いほど 1 回の変換が打鍵の間隔より長くなり(120 字で約 0.5 秒)，
    /// 合間に求めていると次の打鍵がその変換を待つため．速く打つ人の打鍵の間隔(約 0.1 秒)にする
    public static let deferredConversionBudget = 0.1
    /// キーのあとで，画面を出してから 1 つずつ求めて足す処理(InputSession.followUps)のために，Windows で DLL に来てもらう間隔(秒)．
    /// 待たせずに次を求めたいので短くする(来るまでのあいだに次のキーが来れば，そのキーを先に処理する)
    public static let followUpPollInterval = 0.001
    /// 入力の異常(英字のキーが英字でない文字で届いたなど)を記録する間隔の下限(秒)．打つたびに記録しない
    public static let inputDiagnosticLogInterval = 60.0
    /// 入れた入力メソッドが OS の入力ソースから外れていないかを確かめる間隔の下限(秒)．確かめるたびに補助のアプリを起動するので，
    /// 入力先が変わるたびには確かめない
    public static let inputSourceCheckInterval = 60.0
    /// 手書きのウィンドウから受け取る文字の長さの上限
    public static let maximumHandwritingTextLength = 16
    /// 最新のリリースのページ．自動で更新できないとき(署名の無い開発版，確かめられない配布物，通信の失敗)にブラウザで開く．
    /// macOS と Windows の配布物は同じリリースに置く
    public static let latestReleaseURL = "https://github.com/KikuchiTomo/Hajime/releases/latest"

    // MARK: 更新の確認(R-19)．利用者が「更新を確認」を押したときと，「更新を自動で確認」をオンにしたときだけ通信する(SECURITY-MODEL.md の通信)

    /// 「更新を自動で確認」．通信するので既定ではオフ(オンにするのは設定の画面と初期設定で，利用者が選んだときだけ)
    public static let checksForUpdates = false
    /// コマンド(hajime-ime．R-40)からは読むだけで，変えられない設定の項目．
    /// 通信を始める設定は，通信先と内容を画面で確かめてから変えてもらう．AI モデルの設定は，選ぶとモデルを読み込み直すので画面でだけ変える
    public static let controlReadOnlyFields: Set<String> = ["checksForUpdates", "zenzaiModel", "jinenModel", "aiUsage"]
    /// コマンドがエンジンの応答を待つ時間(秒)
    public static let controlResponseTimeout = 5.0
    /// コマンドが，頼んだ入力モードに変わるのを待つ時間(秒)と，確かめる間隔(秒)
    public static let controlModeChangeTimeout = 1.0
    public static let controlModePollInterval = 0.01
    /// コマンドが 1 度に受け渡しするユーザー辞書の語の数．どの語も長さの上限いっぱいでも，1 通の大きさの上限(256 KB)に収まる数
    public static let controlDictionaryPage = 200
    /// コマンドが画面を開いたあと，すぐに失敗して終わらないかを見ている時間(秒)
    public static let controlOpenWatch = 0.3
    /// 自動の確認の間隔の下限(秒)．前に確かめようとしてから，成功でも失敗でもこれだけ経つまでは確かめない(1 日)
    public static let updateAutoCheckInterval = 24.0 * 60 * 60
    /// 自動の確認を始める時刻かを入力メソッド・エンジンが見る間隔(秒)．見るだけでは通信しない．間隔を過ぎていなければ更新用のアプリは何もせず終わる
    public static let updateAutoCheckPollInterval = 60.0 * 60
    /// 入力メソッド・エンジンが起動してから，初めて見るまでの待ち(秒)．ログインの直後の起動を重くしない
    public static let updateAutoCheckStartDelay = 5.0 * 60
    /// 新しい版の知らせを出しているあいだ，知らせを受ける用意を保つ時間の上限(秒)．過ぎたら知らせは通知の一覧に残り，操作はできなくなる(Windows・Linux)
    public static let updateNoticeLifetime = 10.0 * 60
    /// 自動の確認の記録のファイル名(Windows・Linux．この PC のデータの置き場所に置く)．
    /// 最後に確かめようとした時刻と，知らせた版だけを書く．macOS は更新用のアプリの UserDefaults に同じ 2 つを書く
    public static let updateNoticeFileName = "update-notice.json"
    /// 自動の確認だけを行う設定の画面のアプリの起動の引数(Windows・Linux．macOS は UpdaterRequest)．確認の間隔を過ぎていなければ何もせず，新しい版があるときだけ知らせて終わる
    public static let updateAutoCheckArgument = "--auto-check-update"

    /// 最新のバージョンと配布物の場所・SHA-256・変更点(tools/release/upload_downloads.sh が書く)
    public static let updateManifestURL = "https://haji.men/download/latest.json"
    /// 配布物の場所(latest.json の files の値)の前に付ける URL．ほかの場所からは取らない
    public static let updateDownloadBaseURL = "https://haji.men/download/"
    /// latest.json の大きさの上限(バイト)．変更点を 10 バージョン分載せても収まる
    public static let maximumUpdateManifestBytes = 256 * 1024
    /// 配布物の大きさの上限(バイト)．今の配布物は Zenzai モデルと辞書を入れて 160MB ほど
    public static let maximumUpdatePackageBytes = 1024 * 1024 * 1024
    /// latest.json を取るときの待ち時間の上限(秒)
    public static let updateManifestTimeout = 30.0
    /// 配布物を取るときの待ち時間の上限(秒)．遅い回線でも 160MB を取り切れる長さにする
    public static let updateDownloadTimeout = 1800.0
    /// 取った配布物の署名と公証を確かめるときの待ち時間の上限(秒)．公証の確かめに Apple へ問い合わせることがある(macOS)
    public static let updateVerificationTimeout = 120.0
    /// インストールを終えるまでの待ち時間の上限(秒)．管理者のパスワードの入力を待つ時間を含む(macOS)
    public static let updateInstallTimeout = 1800.0
    /// 更新を勧めるときに出す変更点の長さの上限(文字数)．長いと確かめるウィンドウが画面に収まらない
    public static let maximumUpdateNotesLength = 1200

    // MARK: 絵文字と記号のパレット

    /// パレットの列の数と，選べる範囲
    public static let paletteColumns = 9
    public static let paletteColumnsRange = 6...14
    /// パレットに一度に見せる行の数と，選べる範囲
    public static let paletteRows = 6
    public static let paletteRowsRange = 3...12
    /// パレットのマスの一辺(pt)と，選べる範囲
    public static let paletteCellSize = 36.0
    public static let paletteCellSizeRange = 28.0...64.0
    /// 設定の画面でパレットのマスの大きさを変える刻み(pt)
    public static let paletteCellSizeStep = 2.0
    /// パレット全体(マス・文字・探す欄・見出し・説明・余白・角丸)に掛ける倍率と，選べる範囲．マスの大きさ・列数・行数で決めたウィンドウにそのまま掛ける
    public static let paletteScale = 1.0
    public static let paletteScaleRange = 0.5...1.5
    /// 設定の画面でパレットの倍率を変える刻み
    public static let paletteScaleStep = 0.1
    /// パレットのよく使う文字の行の数と，選べる範囲(0 は出さない)
    public static let paletteFrequentRows = 1
    public static let paletteFrequentRowsRange = 0...4
    /// パレットのマス目の先頭の行がこの数以上飛んだら(まとまりへ飛んだときなど)，中身を送る動きを付ける．1 行ずつのスクロールには付けない
    public static let paletteJumpRows = 2
    /// 顔文字の広いマス 1 つが占める四角いマスの数．1 行の広いマスの数は，列の数をこれで割ったもの(1 つ以上)
    public static let paletteWideCellSpan = 3
    /// Windows の版(ビルド番号の下限)ごとに，OS の絵文字の書体(Segoe UI Emoji)が描ける絵文字のバージョン．
    /// Windows のエンジンのプロセスは書体を確かめられない(描くのは候補ウィンドウ)ので，このデータでパレットに出す絵文字を絞る(R-26)．
    /// 古い順に並べる．どれにも当たらなければ先頭の版にする
    public static let windowsEmojiVersions: [(build: Int, version: EmojiVersion)] = [
        (0, EmojiVersion(major: 12, minor: 0)),
        (22000, EmojiVersion(major: 13, minor: 1)),
        (22621, EmojiVersion(major: 15, minor: 0)),
        (26100, EmojiVersion(major: 16, minor: 0)),
    ]
    /// Linux でパレットに出す絵文字のバージョン．絵文字の書体(Noto Color Emoji)は distro の版で描ける絵文字が違い，
    /// エンジンのプロセスは書体を確かめられないので，対応する distro のうち古いもの(Ubuntu 22.04)の書体が描けるバージョンにそろえる
    public static let linuxEmojiVersion = EmojiVersion(major: 14, minor: 0)
    /// Windows でパレットを出しているあいだ，候補ウィンドウでマウスで操作した対象をためておく数の上限．
    /// DLL が取りに来る(wake)までのあいだのポインタの動きとホイールを落とさずに渡す．超えたら古いものから捨てる
    public static let maximumPendingPaletteTargets = 32
    /// パレットの探す欄に打てる長さの上限(文字数)
    public static let maximumPaletteQueryLength = 32
    /// パレットの下に選んでいる文字の説明を出すか
    public static let paletteShowsPreview = true
    /// パレットの説明に出す項目(Unicode の名前・読み・ショートコード・コードポイント)．どれも出す
    public static let paletteShowsUnicodeName = true
    public static let paletteShowsReadings = true
    public static let paletteShowsShortcodes = true
    public static let paletteShowsCodePoints = true
    /// パレットの説明に出す読みの数
    public static let palettePreviewReadings = 4
    /// 同梱のパレットのデータのファイルの名前(アプリの中・Windows のインストール先に置く)
    public static let bundledPaletteFileName = "palette.tsv"
    /// 同梱の絵文字の同じ意味の語の一覧のファイルの名前(パレットのデータと同じ場所に置く)
    public static let bundledEmojiSynonymsFileName = "emoji-synonyms.tsv"
    /// 同梱の漢字のパレットのデータのファイルの名前(パレットのデータと同じ場所に置く)
    public static let bundledKanjiFileName = "kanji.tsv"
    /// パレットのデータのファイルの大きさの上限．同梱のデータは 700KB ほど(漢字のデータは 400KB ほど)．壊れた大きなファイルを読み込まないため
    public static let maximumPaletteFileBytes = 4 * 1024 * 1024
    /// パレットのデータの 1 つの文字の長さの上限(Character の数)．絵文字の組み合わせも 1 文字に数える
    public static let maximumPaletteTextLength = 4
    /// 顔文字の長さの上限(Character の数)．同梱のデータの顔文字はいちばん長いもので 23 文字(tools/palette/build.py の KAOMOJI_MAX_LENGTH と同じ)
    public static let maximumKaomojiTextLength = 32
    /// パレットで探したときに並べる項目の数の上限
    public static let maximumPaletteSearchResults = 400
    /// あいまいな照合(FuzzyMatch)の点．当たった 1 文字の点，飛ばし始めと飛ばし続けの減点，
    /// 文字列の頭か空白のあと・区切りの記号のあとで当たったときの加点，続けて当たったときの加点，最初の文字の加点の倍率
    public static let fuzzyMatchScores = (match: 16, gapStart: -3, gapExtension: -1, boundaryWhite: 10, boundary: 8, consecutive: 4,
                                          firstCharacterMultiplier: 2)
    /// 飛び飛びの当たりとして出す点の下限(打った 1 文字あたり)．これより低い当たりは，散らばりすぎていて探した語と関係が薄い
    public static let minimumScatteredMatchScorePerCharacter = 14
    /// 飛び飛びの当たりを出す，打った英数字の長さの下限
    public static let minimumScatteredPaletteQueryLength = 3
    /// 名前(名前の読み・ショートコード)で当たったときの加点．読みやキーワードで当たった項目より先にする
    public static let paletteNameMatchBonus = 3
    /// よく使う度合いの加点(scale × log2(1 + 度合い) を maximum で止める)．同じ段の中の並びだけを変える
    public static let paletteUsageBonus = (scale: 20.0, maximum: 60.0)
    /// ピン留めした項目の加点
    public static let palettePinnedBonus = 40.0
    /// パレットで使った度合いが半分になるまでの時間(秒)．14 日
    public static let paletteUsageHalfLife = 14.0 * 24 * 60 * 60
    /// 同じ語で何回選んだら，その語で探したときに先頭に出すか
    public static let paletteLearnedChoiceCount = 2
    /// よく使う行の文字を入れ替えるのは，新しい文字の度合いが外れる文字のこの倍を超えたときだけ
    public static let paletteFrequentReplacementRatio = 1.2
    /// パレットの使い方として覚える文字の数と，探した語の数の上限
    public static let maximumPaletteUsageRecords = 500
    public static let maximumPaletteLearnedQueries = 300
    /// ピン留めできる文字の数の上限
    public static let maximumPalettePins = 36
    /// パレットの使い方のファイルの大きさの上限．壊れた大きなファイルを読み込まないため
    public static let maximumPaletteUsageFileBytes = 1024 * 1024
    /// パレットの使い方のファイルの名前．使い方の記録(usage.json)と同じフォルダに置き，同期しない
    public static let paletteUsageFileName = "palette-usage.json"

    // MARK: 手のずれ・うろ覚えの語・動的なユーザー辞書・コマンド・変換マクロ

    /// うろ覚えの読み(LooseReadings)を試す読みの長さ
    public static let minimumLooseReadingLength = 3
    public static let maximumLooseReadingLength = 14
    /// うろ覚えの読みとして試す組み替えの数の上限(1 つごとに変換を 1 回求めるため)
    public static let maximumLooseReadingVariants = 16
    /// うろ覚えの語として出す候補の数の上限
    public static let maximumLooseReadingWords = 2
    /// うろ覚えの語を候補に出す位置(上からの番目)．第 1 候補は変えない
    public static let looseReadingCandidateOffset = 1
    /// 発音どおりの綴り(PhoneticSpelling)を試す英単語の長さ
    public static let minimumPhoneticWordLength = 3
    public static let maximumPhoneticWordLength = 16
    /// 発音どおりの綴りの置き換えで作る綴りの数の上限(1 つごとに英単語の辞書を引くため)
    public static let maximumPhoneticVariants = 120
    /// 発音どおりの綴りから見つけた英単語を出す数と位置
    public static let maximumPhoneticWords = 2
    public static let phoneticCandidateOffset = 2
    /// 英語の語の辞書(R-24)の語の長さ．1 文字の語(「C」)は英字 1 つの打ち始めと見分けられないので入れない
    public static let englishTermLengthRange = 2...32
    /// 利用者が足せる英語の語の数の上限
    public static let maximumEnglishTerms = 2_000
    /// 同梱の英語の語の辞書のファイルの名前(アプリの中・Windows のインストール先に置く)
    public static let bundledEnglishTermFileName = "english-terms.txt"
    /// 同梱の英語の語の辞書のファイルの大きさの上限．壊れた大きなファイルを読み込まないため
    public static let maximumEnglishTermFileBytes = 1024 * 1024
    /// 同梱の英単語のデータのファイルの名前(アプリの中・インストール先に置く)と，大きさの上限
    public static let bundledEnglishWordFileName = "english-words.txt"
    public static let maximumEnglishWordFileBytes = 4 * 1024 * 1024
    /// 同梱する，日本語の文の中に英単語が出る回数のデータのファイル名(R-02)
    public static let bundledEnglishWordFrequencyFileName = "word-counts.txt"
    /// 設定の画面で項目名の横に出す，その設定で出る候補の見本(打った文字と候補)．説明の文の代わりに見本で違いを見せる．
    /// どれも本物のエンジンで実際にその候補が出ることを SettingsExampleTests で確かめる(Windows の strings.rs の同じ名前の見本も同じ値．make check で比べる)
    public static let emojiConversionExample = (reading: "びーる", candidate: "🍺")
    public static let emojiWordConversionExample = (reading: "ねこが", candidate: "🐈が")
    /// 辞書がそのまま持っている読み違い(しゅみれーしょん → シュミレーション)ではなく，この設定でだけ出る語にする
    public static let looseReadingsExample = (reading: "しゃんぶー", candidate: "シャンプー")
    /// 辞書がもともと出す英単語(ふぉと → photo)ではなく，この設定でだけ出る語にする
    public static let phoneticSpellingExample = (reading: "ここあ", candidate: "cocoa")
    /// 両手が 1 キー右にずれたまま「arigatou」を打った並び
    public static let handShiftExample = (reading: "stohsypi", candidate: "ありがとう")
    /// 前が日本語なら英字の語も日本語にする
    public static let usesContextExample = (reading: "試合に make", candidate: "試合に負け")
    public static let englishTermCandidatesExample = (reading: "api", candidate: "API")
    /// 英字入力で，英語の辞書に無くローマ字として読める語を日本語にして見せる
    public static let englishInputLiveConversionExample = (reading: "kyouha", candidate: "今日は")
    /// 英字入力(自動)で，日本語として読める語だけを日本語にし，英単語はそのまま残す(打った文と確定した文)
    public static let englishAutoExample = (reading: "zoom dekaigi", candidate: "zoom で会議")
    /// 一覧に，第 1 候補の文(reading)の文節を 1 か所だけ替えた文(candidate)を出す
    public static let listSegmentAlternativesExample = (reading: "資料を送る", candidate: "資料を贈る")
    /// 数字の後の「.」と英数字の後の「-」．設定がオフのときに入る文字(reading)と，オンのときに入る文字(candidate)
    public static let numberSeparatorsExample = (reading: "3。14", candidate: "3.14")
    public static let alphanumericHyphenExample = (reading: "Aー1", candidate: "A-1")
    /// 英語の語を，読み全体がふつうの日本語の語になるとき(「そら」→ 空)に出す位置．第 1 候補は日本語のままにする
    public static let englishTermCandidateOffset = 1
    /// カタカナの読みから引く正式な英語の表記(「ちーむず」→ Teams)を差し込む位置(上から何番目か)
    public static let englishNameCandidateOffset = 1
    /// 正式な英語の表記の長さの上限
    public static let maximumEnglishNameLength = 40
    /// 動的なユーザー辞書の語(TextTemplate)を置き換えた文字列の長さの上限
    public static let maximumTemplateOutputLength = 256
    /// `{random:a-b}` の範囲の幅の上限
    public static let maximumTemplateRandomRange = 1_000_000_000
    /// `{date+1d}` などでずらす数の上限(単位によらない)
    public static let maximumTemplateShift = 36_500
    /// `{days:2027-03-31}` `{age:1990-04-01}` に書ける年
    public static let templateYearRange = 1...9_999
    /// `{alnum}` `{hex}` の文字数の既定と上限
    public static let templateRandomTextLength = 8
    public static let maximumTemplateRandomTextLength = 64
    /// コマンドの数・名前と行き先の長さの上限
    public static let maximumCommands = 200
    public static let maximumCommandTitleLength = 40
    public static let maximumCommandTargetLength = 2_048
    /// コマンドで開ける URL の種類
    public static let commandURLSchemes: Set<String> = ["https", "http"]
    /// コマンドの候補の頭に付ける印．文字を入れる候補と見分けるため
    public static let commandCandidateMark = "▶ "
    /// コマンドを候補に出す位置(上からの番目)．第 1 候補(ライブ変換で見える文字・Enter で確定する候補)には決してしない
    public static let commandCandidateOffset = 1
    /// 変換マクロの数と形の長さの上限
    public static let maximumMacros = 100
    public static let maximumMacroPatternLength = 120
    /// 連想の一覧で変換マクロのまとまりに付ける説明
    public static let macroGroupLabel = "整形"
    /// 初めから入っている変換マクロ．addedMacros は無効にして入れておき，使う形だけを利用者がオンにする
    public static let conversionMacros: [ConversionMacro] = [
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000001", pattern: "「{text}」"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000002", pattern: "『{text}』"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000003", pattern: "【{text}】"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000004", pattern: "（{text}）"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000005", pattern: "{text}（{reading}）"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000006", pattern: "|{text}《{reading}》"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000007", pattern: "<ruby>{text}<rt>{reading}</rt></ruby>"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000008", pattern: "**{text}**"),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000009", pattern: "`{text}`"),
    ] + addedMacros
    /// あとから足した変換マクロ(MacroPresetUpgrade が保存済みの一覧にも足す)．
    /// 括弧・フリガナ・ローマ字・pixiv と LaTeX のルビ・傍点・ハッシュタグ・打ち消し線・Wikipedia へのリンク(バージョン 14)，
    /// 語の中の数字の漢数字・大字・3 桁区切り(バージョン 15．数字の無い語では元の語と同じになるので出ない)
    public static let addedMacros: [ConversionMacro] = [
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000A", pattern: "〈{text}〉", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000B", pattern: "“{text}”", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000C", pattern: "\"{text}\"", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000D", pattern: "{text}（{reading|katakana}）", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000E", pattern: "{reading|romaji}", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-00000000000F", pattern: "[[rb:{text} > {reading}]]", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000010", pattern: "\\ruby{{{text}}}{{{reading}}}", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000011", pattern: "《《{text}》》", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000012", pattern: "#{text}", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000013", pattern: "~~{text}~~", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000014", pattern: "[{text}](https://ja.wikipedia.org/wiki/{text|url})", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000015", pattern: "{text|kansuji}", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000016", pattern: "{text|daiji}", isEnabled: false),
        ConversionMacro(id: "6A0C9E10-1B2D-4F3A-8C5D-000000000017", pattern: "{text|comma}", isEnabled: false),
    ]
    /// 直した変換の記録(文脈学習．R-33)を変換に使うか
    public static let contextLearning = true
    /// 文脈学習を使うとき，確定した入力の全体を変換エンジンに覚えさせる，読みの長さの下限．短い語は，別の文の同じ読みまで変えるので覚えさせない
    public static let minimumLearnedPhraseLength = 5
    /// かな 1 字を直すと文字のつながりの点(自然対数)がこれより増える語句は，打ち間違いとみて，2 回目に確定するまで学ばせない(PhraseTypoCheck)
    public static let phraseTypoGain = 8.0
    /// かなのあとに残った英小文字がこの字数までなら，打ち間違いとみる(「しmす」)．それより長ければ英単語とみる
    public static let maximumStrayLetters = 2
    /// ひらがなだけの語がこの字数以上なら，辞書の語として成り立つとみて，語の中の打ち間違いを疑わない．
    /// 漢字の語も，読みがこの字数より短いときだけ，打ち間違えたかなが変わったものかを見る(「すみませ線」)
    public static let minimumTrustedKanaWordLength = 4
    /// 1 回目の確定で学ばせなかった語句を，2 回目の確定まで覚えておく数．メモリの中だけに持ち，古いものから捨てる
    public static let maximumHeldPhrases = 200
    /// 入力の全体がちょうど学習した語句のとき，Zenzai の結果より先に出す読みの長さの下限．1 字の読み(は，に など)は助詞として打つことが多いので除く
    public static let minimumKeptLearnedReadingLength = 2
    /// 直した変換の記録(文脈学習．R-33)の行の数の上限．超えたら，最後の日が古く回数の少ない行から捨てる
    public static let maximumCorrectionRecords = 1000
    /// 直した変換の記録に残す，前後の語の長さ(あいだのかなを含む字数．直した語に近い側を残す)
    public static let correctionNeighborLength = 8
    /// 直した語のあとに続くかながこの字数までで入力が終われば，後ろに語が無いとみる(「回答を」「解答には」)
    public static let correctionEdgeKanaLength = 2
    /// 人名に続く敬称と役職．続いていれば，カタカナの語と地名にも，直した人名を使う(文脈学習)
    public static let personSuffixes = ["さん", "様", "さま", "氏", "くん", "君", "ちゃん", "先生", "部長", "課長", "係長", "社長", "会長", "主任", "教授"]
    /// 合議で，利用者が前に直した表記を含む文の候補に足す点数(足した点数と同じ単位．対数確率にモデルの重み 0.4 ほどをかけたもの)．
    /// 同じ場面でない弱い証拠の分で，モデルの点差より小さくする．直した語を含む文が 2 つのモデルの差より少し足りないとき，同点に近い候補の順だけを替える
    public static let correctionPreference = 0.4
    /// 直した語の前か後ろの片側の語だけが同じ場面で，その直しを使うときの，同じ語の長さ(あいだのかなを含む字数)の下限．
    /// 前後の両側が同じ場面には当てはまらない．短い語はどの文にも現れ，同じ読みの別の表記が正解の文まで替えてしまう(文脈学習．R-33)
    public static let correctionSingleSideMinimumLength = 3
    /// 固有名詞のほかの直しを，その語のすべての場面で使うまでの，違う場面の数
    public static let correctionScenesToSpread = 3
    /// 同じ種類の書き方(送り仮名・数字の幅)の直しが，違う場面でそろった語がこの数あれば，その種類の設定の変更を提案する(段 3)
    public static let correctionKindWordsToPropose = 3
    /// 設定の変更の提案を出したことを覚える印のファイルの名前の頭．あとに提案の種類を付ける
    public static let learningProposalFilePrefix = "learning-proposal-"
    /// 直しを当てたあとの文で場面を見直す回数の上限．隣り合う語の直しが互いの場面になるときに，落ち着くまで繰り返す
    public static let correctionSceneRounds = 6
    /// 直した語の場面を見るのに使う，入力の前の文字の長さ(末尾からの字数)
    public static let correctionLeadingLength = 16
    /// 直した変換の記録に残す読みと表記の長さの上限(字数)．これより長い直しは記録しない
    public static let maximumCorrectionTextLength = 40
    /// 直した変換の記録のファイルの大きさの上限．壊れた大きなファイルを読み込まないため
    public static let maximumCorrectionLedgerFileBytes = 1024 * 1024
    /// 直した変換の記録のファイルの名前．学習データと同じフォルダに置き，同期しない
    public static let correctionLedgerFileName = "corrections.tsv"
    /// 文脈学習が初めて効いたときの案内を出したことを覚える印のファイルの名前．中身は空で，直した変換の記録と同じフォルダに置き，同期しない
    public static let learningNoticeFileName = "learning-notice"
    /// 設定の画面で変換マクロを試す見本の語と読み(語を打たなかったとき)
    public static let macroSampleText = "東京"
    public static let macroSampleReading = "とうきょう"
}
