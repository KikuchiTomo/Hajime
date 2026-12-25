import HajimeApplication
import HajimeDomain

/// 設定の画面がエンジンに頼む，設定のファイルの外にあるもの(学習・使い方の記録・パレットで使った文字の記録・英語と日本語と変換マクロの「試す」)．
/// どれも具象はエンジンのプロセスの composition root(hajime-engine-host)で渡す．渡さなければ何もしない
@MainActor
public struct SettingsServices {
    /// 学習した結果を消す
    public var resetLearning: () -> Void
    /// 学習した内容の一覧と，1 つずつの削除
    public var learned: LearnedContents?
    /// 使い方の記録
    public var usage: (any UsageReading)?
    /// パレットで使った文字の記録を消す(R-26．ピン留めと肌の色は残す)
    public var resetPaletteHistory: () -> Void
    /// 打った文を語ごとに英語か日本語か見分けた結果(設定の画面の「試す」．macOS と同じ WordLanguagePreview)
    public var previewLanguage: (_ text: String, _ precedingText: String?) -> [WordLanguagePreview.Word]
    /// 見本の語に変換マクロを当てた結果(設定の画面の「試す」．macOS と同じ ConversionMacroPreview)．pattern は書いている途中の形
    public var previewMacros: (_ text: String, _ reading: String, _ pattern: String?) -> [String]
    /// Jinen モデルを「自動」にしたときにエンジンが決めた結果(JinenModelChoice の値 small・xsmall・off)．まだ決めていなければ nil．設定の画面の選択肢に添える
    public var automaticJinenModel: () -> String?
    /// 起動したときに読めず，脇に置いた設定のファイルの名前(FileSettingsStore.setAsideFile)．無ければ nil．
    /// 設定の画面が，既定の設定で起動したことを一度だけ知らせるのに使う(macOS の SettingsWindowController.noteSetAsideFile と同じ)
    public var setAsideSettingsFile: String?

    /// 2 つの AI モデルの状態(設定の「情報」)．分からなければ nil
    public var modelStatuses: () -> LanguageModelStatuses?
    /// 動いているエンジンのバージョン(コマンド hajime-ime の status．R-40)．分からなければ nil
    public var version: String?

    public init(resetLearning: @escaping () -> Void = {}, usage: (any UsageReading)? = nil, resetPaletteHistory: @escaping () -> Void = {},
                previewLanguage: @escaping (_ text: String, _ precedingText: String?) -> [WordLanguagePreview.Word] = { _, _ in [] },
                previewMacros: @escaping (_ text: String, _ reading: String, _ pattern: String?) -> [String] = { _, _, _ in [] },
                automaticJinenModel: @escaping () -> String? = { nil }, setAsideSettingsFile: String? = nil, learned: LearnedContents? = nil,
                modelStatuses: @escaping () -> LanguageModelStatuses? = { nil }, version: String? = nil) {
        self.version = version
        self.modelStatuses = modelStatuses
        self.learned = learned
        self.automaticJinenModel = automaticJinenModel
        self.setAsideSettingsFile = setAsideSettingsFile
        self.resetLearning = resetLearning
        self.usage = usage
        self.resetPaletteHistory = resetPaletteHistory
        self.previewLanguage = previewLanguage
        self.previewMacros = previewMacros
    }
}
