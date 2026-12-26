import Foundation
import HajimeApplication
import HajimeDomain

/// かな漢字変換のエンジン(azooKey の fork を使う AzooKeyConverterEngine と，自作の HajimeConverterEngine)．
/// composition root(hajime-engine-host・macOS のアプリ)は，組み立てと設定と学習の書き出しにこの口だけを使う
@MainActor
public protocol ConversionEngine: AnyObject, Sendable, LearnedPhraseStoring {
    /// 入力欄ごとのセッション．候補を文脈で並べ替える採点と合議も受け持つ
    func makeSession() -> any KanaKanjiConverting & CandidateScoring & CandidateFusing
    /// 変換に効く設定を入れる．設定が変わるたびに呼ぶ
    func apply(_ settings: Settings)
    /// リンクした辞書の単語を入れ替える
    func setLinkedDictionaryEntries(_ entries: [UserDictionaryEntry])
    /// 最初の変換を待たせないよう，起動のあとに 1 度変換しておく
    func warmUp()
    /// 学習をファイルに書き出す
    func flushLearning()
    /// プロセスが終わる前に学習を書き出す．書けなければ false
    func flushLearningBeforeExit(within limit: Duration) -> Bool
    /// 学んだことをすべて消す
    func resetLearning()
    /// AI のモデルの状態(設定の「情報」)
    var modelStatuses: LanguageModelStatuses { get }
    /// 自動で選んだ合議の相手のモデル
    var automaticJinenModel: JinenModelChoice? { get }
    var onModelLoadFailure: ((_ model: String, _ reason: String) -> Void)? { get set }
    /// 裏で合議が進んだとき
    var onFusionActivity: (() -> Void)? { get set }
    /// 組み立てのときに入れた探索のデータを裏で読み，読み終えたら次の変換から使う
    func loadSearchTablesInBackground(at directory: URL, records: (any VerificationRecordStoring)?, appVersion: String,
                                      completion: @escaping @Sendable (SearchTables.LoadError) -> Void)
    /// 長く使われていなければ，合議の相手のモデルを手放す．手放したら true
    func releaseIdleOtherModel(after idle: Duration) -> Bool
}

extension HajimeConverterEngine: ConversionEngine {
    /// 合議の相手のモデルはまだ持たない
    public func releaseIdleOtherModel(after idle: Duration) -> Bool { false }
}
