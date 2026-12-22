/// キー設定の表で，行が効く入力の状態．
///
/// 他の IME のキー設定の状態とは次のように対応する(docs/dev/adr/0009-keymap.md)．
/// - 英数: 直接入力(IME がオフ)
/// - 入力文字なし: 日本語のモードで何も組み立てていない
/// - 入力中: 読みを組み立てている．ライブ変換の表示と「もしかして」の案内もここ
/// - 変換中: 分岐図か候補の一覧で候補を選んでいる．文字種の行もここ
/// - いつでも: 英数・入力文字なし・入力中・変換中のうち，そのコマンドが効く状態すべて
public enum KeymapState: String, Sendable, Hashable, Codable, CaseIterable {
    case anywhere
    case idle
    case composing
    case converting
    case direct

    /// いつでも を除いた，入力の実際の状態
    public static let concrete: [KeymapState] = [.idle, .composing, .converting, .direct]
}

/// キーで行う操作．キー設定の表(Keymap)の 1 行のコマンド．
/// 値の名前は設定のファイルに書くので変えない
public enum KeymapCommand: String, Sendable, Hashable, Codable, CaseIterable {
    // 入力モード
    /// 日本語入力にする
    case japaneseMode
    /// 英数入力にする．組み立て中の文字は確定する
    case directMode
    /// 日本語入力と英数入力を入れ替える
    case toggleMode
    /// 入力方式を順に切り替える(ローマ字 → かな → 英字 → 英字(自動))．英数のときは日本語にしてから切り替える
    case nextInputStyle
    /// 入力方式を決めて切り替える．英数のときは日本語にしてから切り替える
    case romajiStyle
    case kanaStyle
    case englishStyle
    case englishAutoStyle
    case thumbShiftStyle

    // 文字の入力
    /// 空白を入れる．幅は設定(スペース幅)に従う
    case insertSpace
    /// 設定と逆の幅の空白を入れる
    case insertAlternateSpace
    case insertHalfwidthSpace
    case insertFullwidthSpace

    // 入力中
    /// 変換する．英単語を直した直後は，直す前に戻す(R-02，Q-01)
    case convert
    /// 学習を使わずに変換する．この変換で確定した語は学習しない
    case convertWithoutLearning
    /// 左の 1 文字を消す
    case deleteBackward
    /// 打っている途中に，今の位置を文節の区切りにする
    case insertBoundary
    /// 「もしかして」と示した読みに直す．変換が分かれた所に別の候補を示しているときは，その候補に入れ替える
    case acceptSuggestion
    /// 別の候補に入れ替えた所を元の表記に戻す
    case revertSuggestion
    /// 再変換．入力先で選んでいる確定済みの文字を読みに戻し，変換し直す．Esc で元の文字に戻す．
    /// 確定した直後(文字を選んでいない)は，確定を取り消して確定する前の変換に戻す(undoCommit と同じ．読みのまま確定したものは変換する)
    case reconvert

    // 字種
    /// 全文を字種に変える(入力中は読み全体，変換中も文全体)
    case toHiragana
    case toKatakana
    case toHalfwidthKatakana
    case toFullwidthAlphanumeric
    case toHalfwidthAlphanumeric
    /// ひらがな → 全角カタカナ → 半角カタカナ → ひらがな と順に変える
    case switchKanaType
    /// 変換中に，注目している文節だけを字種に変える(文節の上の枝の字種を選ぶ)．文全体の一覧では全文を変える
    case segmentToHiragana
    case segmentToKatakana
    case segmentToHalfwidthKatakana

    // 候補
    /// 次の候補．入力中なら変換を始める(英単語を直した直後でも戻さない)
    case nextCandidate
    case previousCandidate
    case nextCandidatePage
    case previousCandidatePage
    case firstCandidate
    case lastCandidate
    /// 連想変換．選んでいる文節の語と似た意味・関わりのある語の一覧に切り替える(R-18)．
    /// 入力中なら変換してから切り替える．一覧を出しているときは元の変換に戻す
    case associate
    /// 候補を表に広げる(一覧の候補の数 × 設定の列の数を 1 ページにし，列を横に並べる)．広げているときは元に戻す．
    /// 表では文節を移るキーで列を移り，番号キーは選んでいる列の中で選ぶ．Esc でも元に戻す
    case expandCandidates
    /// 分岐図で，選んでいる候補の先の枝(語の意味・連想・変換マクロ)へ移る．先の枝の中では次の丸へ移る．先の枝が無ければ次の文節へ移る
    case enterBranch

    // 文節
    case nextSegment
    case previousSegment
    case firstSegment
    case lastSegment
    /// 確信の低い次の文節へ移る．入力中は，変換が分かれた次の所へ移り，別の候補を出す
    case nextUncertainSegment
    case previousUncertainSegment
    /// 分岐図の 1〜8 番目の文節へ移る(→ を何度も押さずに，離れた文節へ 1 回で移る)
    case jumpToSegment1
    case jumpToSegment2
    case jumpToSegment3
    case jumpToSegment4
    case jumpToSegment5
    case jumpToSegment6
    case jumpToSegment7
    case jumpToSegment8
    case extendSegment
    case shrinkSegment
    /// 文節の終わりを次の語の切れ目まで延ばす(1 文字ずつの extendSegment より少ない打鍵で長さを変える)
    case extendSegmentToWord
    /// 文節の終わりを前の語の切れ目まで縮める
    case shrinkSegmentToWord
    /// 注目している文節の区切れる位置に番号を出し，数字で区切る
    case splitSegment
    /// 注目している文節を消し，その場で読みを打ち直す．文節を移るキー・Space・Enter で打ち直した読みを変換する
    case editSegment

    // 確定と取り消し
    case commit
    /// 先頭の文節だけを確定し，残りの変換を続ける
    case commitFirstSegment
    /// 取り消す．変換中なら読みに戻し，直した読みは打ったままに戻す．入力中なら読みを捨てる
    case cancel
    /// 組み立て中の文字を捨てて英数入力にする
    case cancelAndDirectMode
    /// 変換をやめて全文を読みに戻す．ライブ変換がオンでも，読みを変えるまで読みのまま見せる(Enter で読みのまま確定する)
    case backToReading
    /// 変換をやめて読みに戻し，読みの末尾から打ち続ける(ライブ変換がオンなら，打っている途中と同じに変換して見せる)
    case resumeEditing
    /// 変換中に，直前に変えた候補の選択(表記)や文節の区切りを 1 段ずつ取り消す．取り消すものが無ければ全文を読みに戻す(cancel と同じ)
    case undoConversionEdit
    /// 予測のウィンドウの予測を確定した直後に，確定した語句を消して補う前の読み(組み立て中の文字)に戻す．確定した語句の学習も取り消す．
    /// 直後でなければ(取り消すものが無い・入力位置の前が確定した語句でない)キーをアプリに渡す
    case undoPrediction
    /// 確定した直後に，確定した文字を消して確定する前に戻す．変換は文節の区切りと選んだ候補まで戻し，読みは読みに，予測は補う前の読みに戻す．
    /// 確定した語の学習も取り消す．直後でなければ(取り消すものが無い・入力位置の前が確定した文字でない)キーをアプリに渡す
    case undoCommit

    // 学習
    /// 選んでいる候補を学習から消す
    case forgetCandidate
    /// 最後に確定した語の学習を取り消す
    case forgetLastCommit
    /// 入力中の予測のウィンドウに出している語句を「予測に表示しない語句」(設定)に入れ，次から予測に出さない
    case hidePrediction

    // ツール
    /// 設定の画面を開く．入力メニューの操作を IME に取り次がないアプリ(cmux など)でも開けるようにする
    case openSettings
    case toggleLiveConversion
    /// 手書きで文字を探すウィンドウを開く(設定の「手書き入力」がオンのときだけ．R-14)
    case handwriting
    /// 絵文字のパレットを開く．開いているときは閉じる(設定の「絵文字と記号のパレット」がオンのときだけ．R-26)
    case emojiPalette
    /// 記号のパレットを開く．開いているときは閉じる
    case symbolPalette
    /// 顔文字のパレットを開く．開いているときは閉じる
    case kaomojiPalette
    /// 漢字のパレット(部首と画数から漢字を探す)を開く．開いているときは閉じる
    case kanjiPalette
    /// 単語を登録する(設定のユーザー辞書の画面を開き，入力中の語か入力先で選んでいる語を単語の欄に入れる)
    case registerWord
    /// 設定のユーザー辞書の画面を開く
    case openUserDictionary
    /// 入力メニュー(macOS のメニューバー・Windows のタスクバーの入力メニューと同じ項目)を入力位置に出す
    case openMenu

    /// 設定の画面でコマンドを並べるまとまり
    public enum Group: String, Sendable, CaseIterable {
        case mode
        case characters
        case composing
        case scripts
        case candidates
        case segments
        case commit
        case learning
        case tools
    }

    /// 文節へ移るコマンド．1 番目の文節から順
    public static let segmentJumps: [KeymapCommand] = [
        .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8,
    ]

    /// 文節へ移るコマンドなら，移る先の文節の位置(0 から)
    public var segmentJumpIndex: Int? { Self.segmentJumps.firstIndex(of: self) }

    public var group: Group {
        switch self {
        case .japaneseMode, .directMode, .toggleMode, .nextInputStyle, .romajiStyle, .kanaStyle, .englishStyle, .englishAutoStyle, .thumbShiftStyle,
             .cancelAndDirectMode: .mode
        case .insertSpace, .insertAlternateSpace, .insertHalfwidthSpace, .insertFullwidthSpace: .characters
        case .convert, .convertWithoutLearning, .deleteBackward, .insertBoundary, .acceptSuggestion, .revertSuggestion, .reconvert: .composing
        case .toHiragana, .toKatakana, .toHalfwidthKatakana, .toFullwidthAlphanumeric, .toHalfwidthAlphanumeric, .switchKanaType,
             .segmentToHiragana, .segmentToKatakana, .segmentToHalfwidthKatakana: .scripts
        case .nextCandidate, .previousCandidate, .nextCandidatePage, .previousCandidatePage, .firstCandidate, .lastCandidate, .associate,
             .expandCandidates, .enterBranch: .candidates
        case .nextSegment, .previousSegment, .firstSegment, .lastSegment, .nextUncertainSegment, .previousUncertainSegment,
             .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8,
             .extendSegment, .shrinkSegment, .extendSegmentToWord, .shrinkSegmentToWord, .splitSegment, .editSegment: .segments
        case .commit, .commitFirstSegment, .cancel, .backToReading, .resumeEditing, .undoConversionEdit, .undoPrediction, .undoCommit: .commit
        case .forgetCandidate, .forgetLastCommit, .hidePrediction: .learning
        case .openSettings, .toggleLiveConversion, .handwriting, .emojiPalette, .symbolPalette, .kaomojiPalette, .kanjiPalette, .registerWord,
             .openUserDictionary, .openMenu: .tools
        }
    }

    /// このコマンドが効く状態(いつでも を含まない)
    public var states: Set<KeymapState> {
        switch self {
        // 設定を開く・ライブ変換・手書きは英数のときも効かせる．ターミナル(cmux など)では英数で打っていることが多く，
        // 入力メニューの操作も取り次がないので，キーが唯一の開き方になる
        case .japaneseMode, .directMode, .toggleMode, .nextInputStyle, .romajiStyle, .kanaStyle, .englishStyle, .englishAutoStyle, .thumbShiftStyle,
             .openSettings, .toggleLiveConversion, .handwriting, .emojiPalette, .symbolPalette, .kaomojiPalette, .kanjiPalette, .registerWord,
             .openUserDictionary, .openMenu:
            [.direct, .idle, .composing, .converting]
        case .cancelAndDirectMode, .insertSpace, .insertAlternateSpace, .insertHalfwidthSpace, .insertFullwidthSpace: [.idle, .composing, .converting]
        case .convert, .convertWithoutLearning, .deleteBackward, .insertBoundary, .acceptSuggestion, .revertSuggestion, .hidePrediction: [.composing]
        case .toHiragana, .toKatakana, .toHalfwidthKatakana, .toFullwidthAlphanumeric, .toHalfwidthAlphanumeric, .switchKanaType,
             .commit, .cancel, .nextCandidate, .previousCandidate, .associate, .nextUncertainSegment, .previousUncertainSegment: [.composing, .converting]
        case .nextCandidatePage, .previousCandidatePage, .firstCandidate, .lastCandidate, .expandCandidates, .enterBranch,
             .nextSegment, .previousSegment, .firstSegment, .lastSegment,
             .jumpToSegment1, .jumpToSegment2, .jumpToSegment3, .jumpToSegment4, .jumpToSegment5, .jumpToSegment6, .jumpToSegment7, .jumpToSegment8,
             .extendSegment, .shrinkSegment, .extendSegmentToWord, .shrinkSegmentToWord, .splitSegment, .editSegment, .commitFirstSegment, .backToReading,
             .resumeEditing, .undoConversionEdit, .segmentToHiragana, .segmentToKatakana, .segmentToHalfwidthKatakana,
             .forgetCandidate: [.converting]
        case .forgetLastCommit, .reconvert, .undoPrediction, .undoCommit: [.idle]
        }
    }

    /// state の行に置けるか．いつでも の行にはどのコマンドも置ける(効く状態でだけ効く)
    public func isAvailable(in state: KeymapState) -> Bool {
        state == .anywhere || states.contains(state)
    }

    /// 入力方式を決めて切り替えるコマンドなら，その入力方式
    public var inputStyle: InputStyle? {
        switch self {
        case .romajiStyle: .romaji
        case .kanaStyle: .kana
        case .englishStyle: .english
        case .englishAutoStyle: .englishAuto
        case .thumbShiftStyle: .thumbShift
        default: nil
        }
    }

    /// パレットを開くコマンドなら，開くパレットの種類
    public var paletteKind: PaletteItem.Kind? {
        switch self {
        case .emojiPalette: .emoji
        case .symbolPalette: .symbol
        case .kaomojiPalette: .kaomoji
        case .kanjiPalette: .kanji
        default: nil
        }
    }

    /// 空白を入れるコマンドなら，入れる空白が全角か．空白を入れるコマンドでなければ nil．
    /// 設定(スペース幅)に従う空白とその逆の幅の空白は，記号を半角にするアプリでは常に半角にする
    public func insertsFullwidthSpace(setting: CharacterWidth, profile: AppProfile) -> Bool? {
        switch self {
        case .insertSpace: setting == .fullwidth && !profile.prefersHalfwidthSymbols
        case .insertAlternateSpace: setting != .fullwidth && !profile.prefersHalfwidthSymbols
        case .insertHalfwidthSpace: false
        case .insertFullwidthSpace: true
        default: nil
        }
    }

    /// stroke でこのコマンドを呼ぶと，文字を入れずにキーそのものをアプリに渡すか．
    /// 半角の空白を Space(Shift+Space)で入れるときは，Space そのものをアプリに渡す(アプリの補完などを妨げない)
    public func passesSpaceKey(_ stroke: KeyStroke, spaceWidth: CharacterWidth, profile: AppProfile) -> Bool {
        insertsFullwidthSpace(setting: spaceWidth, profile: profile) == false
            && stroke.key == .space && !stroke.control && !stroke.option && !stroke.command
    }

    /// 入力モードを変えるコマンド．アプリごとの設定で IME を使わないアプリでは効かない
    public var changesMode: Bool { group == .mode && self != .cancelAndDirectMode }

    /// 設定を開く・ライブ変換・手書きのように，入力の状態を変えずに IME の機能を呼ぶコマンド．
    /// IME を使わないアプリでも効く(入力メニューの操作を取り次がないアプリでも設定を開けるように)
    public var isTool: Bool { group == .tools }

    /// 英数のときと IME を使わないアプリで，いつでも の行のキーをアプリに譲るコマンドか(DefaultSettings.takesToolKeysInDirectMode が false の OS)．
    /// 設定を開くキーは譲らない．入力メニューの操作を取り次がないアプリでは，キーが唯一の開き方になるため
    public var yieldsKeyInDirectMode: Bool { isTool && self != .openSettings }
}
