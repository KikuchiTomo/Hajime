import Foundation
import HajimeApplication
import HajimeDomain

/// かな漢字変換のエンジン(自作の HajimeConverterEngine)の口．
/// 評価の道具(hajime-playground)と設定の画面に渡す部品は，組み立てと設定と学習の書き出しにこの口だけを使う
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
    /// 自動で選んだ合議の相手のモデル(設定の画面の「Jinen モデルの大きさ」の「自動」に添える．今のエンジンは合議の相手のモデルを持たないので nil)
    var automaticJinenModel: JinenModelChoice? { get }
    var onModelLoadFailure: ((_ model: String, _ reason: String) -> Void)? { get set }
    /// 組み立てのときに入れた探索のデータを裏で読み，読み終えたら次の変換から使う
    func loadSearchTablesInBackground(at directory: URL, records: (any VerificationRecordStoring)?, appVersion: String,
                                      completion: @escaping @Sendable (SearchTables.LoadError) -> Void)
}

extension HajimeConverterEngine: ConversionEngine {}
