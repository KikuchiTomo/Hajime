import Foundation
import HajimeApplication
import HajimeDomain

/// 起動のときに確かめてから使うファイル(AI のモデル nihongoKit，同梱の辞書，探索のデータの組)を確かめた結果．
///
/// どれも外から取得するファイルなので，それぞれの verified がハッシュを確かめ終えたものだけを使う(docs/dev/SECURITY-MODEL.md)．
/// どれも互いに関係しないので同時に確かめ，すべて終わってから返す(起動から最初の変換までの時間を縮めるため)．
/// 確かめられなかったものは失敗の結果にし，理由は呼ぶ側(composition root)が記録する．そのファイルなしで入力は続ける．
/// 前回確かめて合ったファイルが，大きさ・更新日時・ファイル ID もアプリのバージョンも変わっていなければ，ハッシュを求め直さない(ADR 0017)
public struct StartupResources: Sendable {
    /// 自前のモデル nihongoKit(自作の推論エンジンで動かす)
    public private(set) var nihongoKit: Result<NihongoKitModel, ModelFileError>?
    /// 変換に使う辞書．追加の語彙があって確かめに合えばそれ，無いか合わなければ同梱の辞書
    public private(set) var dictionary: Result<BundledDictionary, BundledDictionary.VerificationError>?
    /// 追加の語彙を確かめた結果
    public enum ExtraVocabularyOutcome: Sendable, Equatable {
        case notInstalled, used
        /// 入れてあるが合わなかったので，同梱の辞書を使う
        case rejected
    }
    public private(set) var extraVocabulary = ExtraVocabularyOutcome.notInstalled
    /// 探索のデータと並べ直しの重みの組(R-25)．組み立てのときに入れていなければ nil．合わなければ失敗の結果にし，探索のデータを使わない変換で動く
    public private(set) var searchTables: Result<SearchTables, SearchTables.LoadError>?

    /// 同梱の辞書が合わなかった理由．合ったか，場所を渡さなかったなら nil
    public var dictionaryFailure: BundledDictionary.VerificationError? {
        if case .failure(let error) = dictionary { error } else { nil }
    }

    private init() {}

    /// 場所を渡さなかったものは確かめずに nil にする．
    /// records を渡すと，前回の記録(appVersion が同じものだけ)と同じファイルはハッシュを求めずに使い，確かめて合ったものを記録し直す
    public static func verified(nihongoKit: URL?, dictionary: URL?, searchTables: URL? = nil, extraVocabulary: ExtraVocabularyStore? = nil,
                                records: (any VerificationRecordStoring)? = nil, appVersion: String = "") -> StartupResources {
        let loaded = records?.load()
        let previous = loaded?.entries(for: appVersion) ?? [:]
        let recording = records != nil && !appVersion.isEmpty
        let jobs = [nihongoKit.map(Job.nihongoKit), dictionary.map { Job.dictionary($0, extraVocabulary) },
                    searchTables.map(Job.searchTables)].compactMap { $0 }
        var resources = StartupResources()
        var record = VerificationRecord(appVersion: appVersion)
        for (job, (outcome, entry)) in zip(jobs, ConcurrentWork.mapJobs(jobs, { $0.run(previous: previous, recording: recording) })) {
            record.entries[job.key] = entry
            switch outcome {
            case .nihongoKit(let result): resources.nihongoKit = result
            case .dictionary(let result, let extra, let extraRecord):
                resources.dictionary = result
                resources.extraVocabulary = extra
                record.entries[Self.extraVocabularyKey] = extraRecord
            case .searchTables(let result): if case .failure(.notInstalled) = result {} else { resources.searchTables = result }
            }
        }
        // 探索のデータを別に確かめる起動(verifiedSearchTables)の記録は，ここで消さない
        if searchTables == nil, let kept = previous[searchTablesKey] { record.entries[searchTablesKey] = kept }
        if let records, recording, record != loaded { records.save(record) }
        return resources
    }

    /// 探索のデータと並べ直しの重みだけを確かめて読む．合わせて約 300 MB あり，初回はハッシュを求めるのに時間がかかるので，
    /// 起動を待たせないよう verified には渡さず，別のスレッドでこちらを呼ぶ(終わるまでは探索のデータを使わない変換で動く)．
    /// records を渡せば，verified と同じ記録に確かめた結果を足し，次からはハッシュを求めない
    public static func verifiedSearchTables(at url: URL, records: (any VerificationRecordStoring)? = nil, appVersion: String = "")
        -> Result<SearchTables, SearchTables.LoadError> {
        let loaded = records?.load()
        let previous = loaded?.entries(for: appVersion) ?? [:]
        let recording = records != nil && !appVersion.isEmpty
        let (outcome, entry) = Job.searchTables(url).run(previous: previous, recording: recording)
        guard case .searchTables(let result) = outcome else { return .failure(.notInstalled) }
        if let records, recording {
            var record = VerificationRecord(appVersion: appVersion)
            record.entries = previous
            record.entries[searchTablesKey] = entry
            if record != loaded { records.save(record) }
        }
        return result
    }

    /// 同梱の辞書だけを確かめ直す(起動のときに合わなかったあと)．合えば，次の起動のために記録も書き直す
    public static func verifiedDictionary(at url: URL, records: (any VerificationRecordStoring)? = nil, appVersion: String = "")
        -> Result<BundledDictionary, BundledDictionary.VerificationError> {
        let loaded = records?.load()
        let recording = records != nil && !appVersion.isEmpty
        let (outcome, entry) = Job.dictionary(url, nil).run(previous: [:], recording: recording)
        guard case .dictionary(let result, _, _) = outcome else { return .failure(.manifestNotFound) }
        if let records, recording, let entry {
            var record = VerificationRecord(appVersion: appVersion)
            record.entries = loaded?.entries(for: appVersion) ?? [:]
            record.entries[Job.dictionary(url, nil).key] = entry
            if record != loaded { records.save(record) }
        }
        return result
    }

    static let searchTablesKey = "searchTables"

    /// 実行ファイルを見分ける値(大きさ・更新日時・ファイル ID)．アプリのバージョンを持たない Windows のエンジンで，
    /// 記録の appVersion に使う(入れ直せば実行ファイルが置き換わって値が変わる)．読めなければ nil
    public static func executableIdentity(at url: URL) -> String? {
        FileDigest.stamp(at: url).map { "executable:\(FileStamp.digest(of: [(name: url.lastPathComponent, stamp: $0)]))" }
    }

    /// 追加の語彙の記録(VerificationRecord.entries)の名前．同梱の辞書とは別に持ち，どちらに切り替えても確かめ直さずに済むようにする
    static let extraVocabularyKey = "dictionary.extra"

    private enum Job: Sendable {
        case nihongoKit(URL)
        case dictionary(URL, ExtraVocabularyStore?)
        case searchTables(URL)

        /// 記録(VerificationRecord.entries)の名前
        var key: String {
            switch self {
            case .nihongoKit: "nihongoKit"
            case .dictionary: "dictionary"
            case .searchTables: StartupResources.searchTablesKey
            }
        }

        /// 確かめた結果と，合ったときの記録(記録しないときと合わなかったときは nil)
        func run(previous records: [String: VerificationRecord.Entry], recording: Bool) -> (Outcome, VerificationRecord.Entry?) {
            let previous = records[key]
            switch self {
            case .nihongoKit(let url):
                let result = Result { () throws(ModelFileError) in try NihongoKitModel.verified(at: url, previous: previous) }
                return (.nihongoKit(result.map(\.model)), recording ? (try? result.get())?.record : nil)
            case .dictionary(let url, let extra):
                var outcome = ExtraVocabularyOutcome.notInstalled
                if let extra, let directory = extra.startupDirectory() {
                    // 合えば同梱の辞書は使わないので確かめない．合わなければ同梱の辞書に戻る
                    if let found = try? BundledDictionary.verified(at: directory, expectedManifestSHA256: extra.release.manifestSHA256,
                                                                   previous: records[StartupResources.extraVocabularyKey], recording: recording) {
                        // 同梱の辞書の前の記録は残す(使うときに，ファイルが変わっていないかを改めて比べる)
                        return (.dictionary(.success(found.dictionary), .used, found.record), recording ? previous : nil)
                    }
                    outcome = .rejected
                }
                let result = Result { () throws(BundledDictionary.VerificationError) in
                    try BundledDictionary.verified(at: url, previous: previous, recording: recording)
                }
                return (.dictionary(result.map(\.dictionary), outcome, nil), recording ? (try? result.get())?.record : nil)
            case .searchTables(let url):
                let result = Result { () throws(SearchTables.LoadError) in try SearchTables.verified(at: url, files: { $0.file }, previous: previous) }
                return (.searchTables(result.map(\.tables)), recording ? (try? result.get())?.record : nil)
            }
        }
    }

    private enum Outcome: Sendable {
        case nihongoKit(Result<NihongoKitModel, ModelFileError>)
        case dictionary(Result<BundledDictionary, BundledDictionary.VerificationError>, ExtraVocabularyOutcome, VerificationRecord.Entry?)
        case searchTables(Result<SearchTables, SearchTables.LoadError>)
    }
}
