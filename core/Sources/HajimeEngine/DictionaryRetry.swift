import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 起動のときに同梱の辞書が合わなかったら，しばらくして確かめ直し，合えばその場で切り替える(macOS・Windows・Linux の起動で共通)．
///
/// 更新の途中で起動すると，古い一覧と新しい辞書のように組が食い違い，確かめていない辞書で，語をその読みで読む割合と予測の索引を使わずに動き始める．
/// 何もしなければ，次に起動するまでそのままになり，利用者には理由が分からない
extension HajimeConverterEngine {
    /// 確かめ直した 1 回の結果
    public enum DictionaryRetryResult: Sendable, Equatable {
        /// 合ったので，切り替えた
        case switched
        /// 合ったが，品詞の表が今の辞書と違うので切り替えられない(次の起動から使う)
        case incompatible
        /// まだ合わない．しばらくして確かめ直す
        case failed(BundledDictionary.VerificationError)
    }

    /// - Parameters:
    ///   - failure: 起動のときに合わなかった理由．nil(合った)なら何もしない
    ///   - completion: 確かめ直すたびに，結果を渡す(記録用)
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

    /// 確かめ直すのと辞書を開くのは裏のスレッドで済ませ，切り替えだけをメインスレッドで行う(打鍵を待たせない)
    private nonisolated static func retryOnce(_ engine: WeakEngine, verify: @escaping @Sendable () -> Result<BundledDictionary, BundledDictionary.VerificationError>,
                                              stamp: @escaping @Sendable () -> String?, rejected: RejectedDictionary?, delays: DictionaryRetryDelays,
                                              completion: @escaping @Sendable (DictionaryRetryResult) -> Void) {
        let found = stamp()
        var next = rejected?.stamp == found ? rejected : nil
        // 合わないと決まったファイルのままなら，数百 MB のハッシュを求め直さない
        if next?.isConfirmed != true {
            switch verify() {
            case .success(let dictionary):
                guard let opened = OpenedDictionary(dictionary) else {
                    // 確かめに合ったのに読めない辞書は，作り方が今のエンジンと合わない．次の起動から使う
                    completion(.incompatible)
                    return
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let current = engine.value else { return }
                        let switched = current.useDictionary(opened.dictionary, readingShares: opened.readingShares, readingIndex: opened.readingIndex)
                        completion(switched ? .switched : .incompatible)
                    }
                }
                return
            case .failure(let error):
                completion(.failed(error))
                next = RejectedDictionary(stamp: found, count: (next?.count ?? 0) + 1)
            }
        }
        let later = delays.next
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + later.current) { [next] in
            guard engine.isAlive else { return }
            retryOnce(engine, verify: verify, stamp: stamp, rejected: next, delays: later, completion: completion)
        }
    }
}

/// 確かめ直して合った辞書を，裏のスレッドで開いたもの
private struct OpenedDictionary: @unchecked Sendable {
    // @unchecked Sendable: 中身はどれも読むだけのデータ(ファイルを写さずに引く)で，作ったあとは変えない
    let dictionary: ConverterDictionary
    let readingShares: ReadingShares?
    let readingIndex: ReadingIndex?

    init?(_ bundled: BundledDictionary) {
        guard let dictionary = try? ConverterDictionary(contentsOf: bundled.url.appendingPathComponent(DefaultSettings.converterDictionaryFileName)) else { return nil }
        self.dictionary = dictionary
        readingShares = bundled.readingShares
        readingIndex = bundled.readingIndexURL.flatMap { try? Data(contentsOf: $0, options: LanguageModelFile.readingOptions) }.flatMap { ReadingIndex(data: $0) }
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

/// エンジンを裏のスレッドへ渡すための入れ物．エンジンに触るのはメインスレッドだけ
private final class WeakEngine: @unchecked Sendable {
    // @unchecked Sendable: value を読むのはメインスレッドだけ．裏のスレッドは isAlive で，まだあるかだけを見る
    private weak var engine: HajimeConverterEngine?
    private let lock = NSLock()

    init(value: HajimeConverterEngine) { engine = value }

    @MainActor var value: HajimeConverterEngine? { lock.withLock { engine } }

    var isAlive: Bool { lock.withLock { engine != nil } }
}
