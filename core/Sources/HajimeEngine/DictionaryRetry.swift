import Foundation
import HajimeApplication
import HajimeDomain

/// 起動のときに同梱の辞書が合わなかったら，しばらくして確かめ直し，合えばその場で切り替える(macOS・Windows・Linux の起動で共通)．
///
/// 更新の途中で起動すると，古い一覧と新しい辞書のように組が食い違い，azooKey の小さい辞書で動き始める．
/// 何もしなければ，次に起動するまで語の少ない変換のままになり，利用者には理由が分からない
extension AzooKeyConverterEngine {
    /// 確かめ直した 1 回の結果
    public enum DictionaryRetryResult: Sendable, Equatable, CustomStringConvertible {
        /// 合ったので，切り替えた．専門用語の辞書と表記の索引は変換エンジンの外で引くので，この辞書のものに替える
        case switched(BundledDictionary)
        /// 合ったが，文字の番号の一覧が今の辞書と違うので切り替えられない(次の起動から使う)
        case incompatible
        /// まだ合わない．しばらくして確かめ直す
        case failed(BundledDictionary.VerificationError)

        /// 記録用．利用者のフォルダの名前を含むことがある，辞書の場所は出さない
        public var description: String {
            switch self {
            case .switched: "switched"
            case .incompatible: "incompatible"
            case .failed(let error): "failed(\(error))"
            }
        }
    }

    /// - Parameters:
    ///   - failure: 起動のときに合わなかった理由．nil(合った)なら何もしない
    ///   - completion: 確かめ直すたびに，裏のスレッドで結果を渡す(記録用)
    public func retryDictionaryInBackground(at directory: URL, after failure: BundledDictionary.VerificationError?,
                                            records: (any VerificationRecordStoring)?, appVersion: String,
                                            completion: @escaping @Sendable (DictionaryRetryResult) -> Void = { _ in }) {
        guard failure != nil else { return }
        retryDictionary(verify: { StartupResources.verifiedDictionary(at: directory, records: records, appVersion: appVersion) },
                        stamp: { BundledDictionary.stamp(of: directory) }, delays: DictionaryRetryDelays(), completion: completion)
    }

    /// 待つ時間と確かめ方を渡せる形．テストで，待たずに確かめるため
    func retryDictionary(verify: @escaping @Sendable () -> Result<BundledDictionary, BundledDictionary.VerificationError>,
                         stamp: @escaping @Sendable () -> String?, delays: DictionaryRetryDelays,
                         completion: @escaping @Sendable (DictionaryRetryResult) -> Void) {
        let engine = WeakEngine(value: self)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delays.current) {
            Self.retryOnce(engine, verify: verify, stamp: stamp, rejected: nil, delays: delays, completion: completion)
        }
    }

    private nonisolated static func retryOnce(_ engine: WeakEngine, verify: @escaping @Sendable () -> Result<BundledDictionary, BundledDictionary.VerificationError>,
                                              stamp: @escaping @Sendable () -> String?, rejected: RejectedDictionary?, delays: DictionaryRetryDelays,
                                              completion: @escaping @Sendable (DictionaryRetryResult) -> Void) {
        guard let current = engine.value else { return }
        let found = stamp()
        var next = rejected?.stamp == found ? rejected : nil
        // 合わないと決まったファイルのままなら，数百 MB のハッシュを求め直さない
        if next?.isConfirmed != true {
            switch verify() {
            case .success(let dictionary):
                completion(current.useDictionary(dictionary) ? .switched(dictionary) : .incompatible)
                return
            case .failure(let error):
                completion(.failed(error))
                next = RejectedDictionary(stamp: found, count: (next?.count ?? 0) + 1)
            }
        }
        let later = delays.next
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + later.current) { [next] in
            retryOnce(engine, verify: verify, stamp: stamp, rejected: next, delays: later, completion: completion)
        }
    }
}

/// 確かめて合わなかったファイル
private struct RejectedDictionary: Sendable {
    /// ファイルの属性をまとめた値(BundledDictionary.stamp)．読めなければ nil
    var stamp: String?
    /// 属性が同じまま，続けて合わなかった回数
    var count: Int

    /// 1 回では決めない．入れ替えた直後は，ほかのプログラム(インストーラーやウイルス対策)がつかんでいて，正しいファイルでも読めないことがある
    var isConfirmed: Bool { stamp != nil && count >= 2 }
}

/// 確かめ直すまでの時間．初めは DefaultSettings.dictionaryRetryDelay で，合わないたびに倍にする(上限あり)
struct DictionaryRetryDelays: Sendable, Equatable {
    var current = DefaultSettings.dictionaryRetryDelay
    var maximum = DefaultSettings.maximumDictionaryRetryDelay

    var next: DictionaryRetryDelays { DictionaryRetryDelays(current: min(current * 2, maximum), maximum: maximum) }
}

/// エンジンを裏のスレッドへ渡すための入れ物．触るのは，鍵で守った useDictionary だけ
private final class WeakEngine: @unchecked Sendable {
    private(set) weak var value: AzooKeyConverterEngine?
    init(value: AzooKeyConverterEngine) { self.value = value }
}
