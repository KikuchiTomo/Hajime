/// 設定のファイルの形式のバージョンと，古いバージョンから新しいバージョンへの移し替え(TODO 49)．
///
/// - バージョン 1: バージョンを書いていない形(2026-10-26 までの main)
/// - バージョン 2: `schemaVersion` を書くようにした．項目の形はバージョン 1 と同じ
/// - バージョン 3: キーの設定 `conversionKeys`(変換中のキー)と `modeKeys`(切り替えのキー)を，キー設定の表 `keymap` にまとめた(R-17)
/// - バージョン 4: 入力方式 `inputStyle` に英字入力(自動)`englishAuto` を足し，`englishInputLiveConversion` と `wordLanguage` を足した．
///   移し替えは要らない．バージョン 3 までの Hajime IME は `englishAuto` を読めずにローマ字入力として読む
/// - バージョン 5: 連想変換(R-18)の項目と，キー設定の表のコマンド `associate` を足した．表に連想変換のキーを足す(AssociationKeyUpgrade)
/// - バージョン 6: キー設定の表のコマンド `reconvert`(再変換)を足した．表に再変換のキーを足す(ReconversionKeyUpgrade)
/// - バージョン 7: 変換中の Tab を文節の移動にし，連想変換の Ctrl+Tab を変換中の Shift+↑ にした(NavigationKeyUpgrade)
/// - バージョン 8: 標準の表に，変換中の ⌃⌫ で学習から消すキーを足した(ForgetKeyUpgrade)
/// - バージョン 9: キー設定の表のコマンド(文節だけの字種・直前の変更の取り消し・読みに戻して打ち続ける)を足し，
///   標準の表に変換中のページ送り・先頭と末尾の文節・文節の字種・取り消し・打ち続けるキーを足した(ConversionKeysUpgrade)
/// - バージョン 10: 絵文字と記号のパレットを開くキー(⌃⌥E・⌃⌥K)を足した(PaletteKeyUpgrade)
/// - バージョン 11: 顔文字のパレットを開くキー(⌃⌥F)を足した(KaomojiKeyUpgrade)
/// - バージョン 12: キー設定の表のコマンド `hidePrediction`(予測に表示しない)を足し，表に入力中の ⌃⌫ か Ctrl+Delete を足した(HidePredictionKeyUpgrade)
/// - バージョン 13: キー設定の表のコマンド `undoPrediction`(予測の確定を取り消し)を足し，表に入力文字なしの Backspace か Ctrl+Backspace を足した
///   (PredictionUndoKeyUpgrade)
/// - バージョン 14: 変換マクロの形(括弧・ルビ・ローマ字など)を足した．保存した一覧に無効のまま足す(MacroPresetUpgrade)
/// - バージョン 15: 変換マクロの形(語の中の数字の漢数字・大字・3 桁区切り)を足した．保存した一覧に無効のまま足す(MacroPresetUpgrade)
/// - バージョン 16: キー設定の表のコマンド `undoCommit`(確定の取り消し)を足し，表に入力文字なしの Ctrl+Backspace を足した．
///   Windows 風・ATOK 風の同じキーの予測の確定の取り消しは，確定の取り消しに替えた(UndoCommitKeyUpgrade)
/// - バージョン 17: キー設定の表のコマンド `registerWord`(単語の登録)・`openUserDictionary`(ユーザー辞書を開く)・`openMenu`(入力メニュー)を足し，
///   表に Ctrl+F7(単語の登録)と Ctrl+F10・Ctrl+変換(入力メニュー)を足した(WordToolKeyUpgrade)
/// - バージョン 18: キー設定の表のコマンド `expandCandidates`(候補を表に広げる)と設定 `candidateGridColumns`(表の列の数)を足し，
///   表に変換中の ⌥↓ か Tab を足した(GridKeyUpgrade)
/// - バージョン 19: キー設定の表のコマンド `jumpToSegment1`〜`jumpToSegment8`(分岐図の文節へ移る)を足し，表に変換中の ⌥A・⌥S・⌥D・⌥F・⌥J・⌥K・⌥L・⌥; を足した
///   (SegmentJumpKeyUpgrade)
/// - バージョン 20: キー設定の表のコマンド `enterBranch`(候補の先の枝へ移る)を足し，標準・Emacs 風・Vim 風の変換中の → を次の文節から替えた(BranchKeyUpgrade)
/// - バージョン 21: 利用者が変えた表でも，矢印の行が標準の系統のまま(変換中の → が次の文節，← が前の文節，Tab が次の文節)なら，
///   変換中の → を `enterBranch` に替えた(BranchKeyCustomUpgrade)
/// - バージョン 22: キー設定の表のコマンド `kanjiPalette`(漢字のパレット)を足し，表に ⌃⌥J を足した(KanjiKeyUpgrade)
/// - バージョン 23: キー設定の表のコマンド `revertSuggestion`(別の候補への入れ替えを戻す)を足し，表に入力中の →・←・Shift+Tab を足した(RereadingKeyUpgrade)
/// - バージョン 24: ライブ変換の切り替えの ⌃⌥L をひな形から外した．ひな形のまま保存した表からも外す(StandardKeysUpgrade)．
///   除外設定の標準のアプリを増やし，保存した一覧にも足した(ProfileRulesUpgrade)．
///   いくつかの項目の既定を変えた．保存した設定に無い項目には，前の既定を書き足す(PreviousDefaults)
///
/// 項目の名前や形を変えるときは，バージョンを 1 つ上げ，`migrations` に移し替えを足す．移し替えは JSON のまま行い，
/// 読み込む前に古いバージョンから順に当てる．新しいバージョンのファイルを古いバージョンで開いたときは移し替えず，知らない項目を残す(Settings.unknownFields)
public enum SettingsSchema {
    public static let currentVersion = 24
    public static let versionKey = "schemaVersion"

    /// バージョン n から n+1 への移し替え．添字 0 がバージョン 1 → 2
    static let migrations: [@Sendable (inout [String: JSONValue]) -> Void] = [
        { _ in },
        { LegacyKeySettings.upgrade(&$0) },
        { _ in },
        { AssociationKeyUpgrade.upgrade(&$0) },
        { ReconversionKeyUpgrade.upgrade(&$0) },
        { NavigationKeyUpgrade.upgrade(&$0) },
        { ForgetKeyUpgrade.upgrade(&$0) },
        { ConversionKeysUpgrade.upgrade(&$0) },
        { PaletteKeyUpgrade.upgrade(&$0) },
        { KaomojiKeyUpgrade.upgrade(&$0) },
        { HidePredictionKeyUpgrade.upgrade(&$0) },
        { PredictionUndoKeyUpgrade.upgrade(&$0) },
        { MacroPresetUpgrade.upgrade(&$0, adding: DefaultSettings.bracketMacros) },
        { MacroPresetUpgrade.upgrade(&$0, adding: DefaultSettings.numberMacros) },
        { UndoCommitKeyUpgrade.upgrade(&$0) },
        { WordToolKeyUpgrade.upgrade(&$0) },
        { GridKeyUpgrade.upgrade(&$0) },
        { SegmentJumpKeyUpgrade.upgrade(&$0) },
        { BranchKeyUpgrade.upgrade(&$0) },
        { BranchKeyCustomUpgrade.upgrade(&$0) },
        { KanjiKeyUpgrade.upgrade(&$0) },
        { RereadingKeyUpgrade.upgrade(&$0) },
        {
            StandardKeysUpgrade.upgrade(&$0)
            ProfileRulesUpgrade.upgrade(&$0)
            PreviousDefaults.upgrade(&$0)
        },
    ]

    /// ファイルのバージョンを読み，今のバージョンまで移し替える．今より新しいバージョンはそのまま
    public static func migrate(_ object: inout [String: JSONValue]) {
        var version = Self.version(of: object)
        while version < currentVersion, version >= 1, version - 1 < migrations.count {
            migrations[version - 1](&object)
            version += 1
        }
        if version <= currentVersion { object[versionKey] = .number(Double(max(version, currentVersion))) }
    }

    /// バージョン 23 までの Hajime IME を，設定を保存せずに使っていた人の設定．前の既定のままにする
    public static func settingsForReturningUser() -> Settings {
        (try? SettingsCoding.decode([versionKey: .number(23)])) ?? DefaultSettings.settings
    }

    /// ファイルのバージョン．書いていなければ 1
    public static func version(of object: [String: JSONValue]) -> Int {
        if case .number(let value)? = object[versionKey], value >= 1, value < 10_000 { return Int(value) }
        return 1
    }
}
