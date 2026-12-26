// azooKey の fork を組み込むときだけ(Package.swift の trait AzooKey)
#if AzooKey
import Foundation
import HajimeApplication

/// 起動のあとで探索のデータを読み，読み終えたらエンジンを探索のデータを使う変換に切り替える(macOS・Windows・Linux の起動で共通)
extension AzooKeyConverterEngine {
    /// 別のスレッドで load を呼び，成功したらその場で探索のデータを使う変換に切り替える．それまでの変換は，エンジンを作ったときの言語モデルだけで動く．
    /// 切り替えは次の変換から効き，変換中のものは始めたデータで終わる(useSearchTables)．
    /// completion は結果を受け取る(失敗の記録用．load を走らせたスレッドで呼ぶ)
    public func loadSearchTablesInBackground(
        load: @escaping @Sendable () -> Result<SearchTables, SearchTables.LoadError>,
        completion: @escaping @Sendable (Result<SearchTables, SearchTables.LoadError>) -> Void = { _ in }
    ) {
        let engine = EngineReference(self)
        DispatchQueue.global(qos: .utility).async {
            let result = load()
            if case .success(let tables) = result {
                engine.value.useSearchTables(languageModel: tables.languageModel, searchModel: tables.model)
            }
            completion(result)
        }
    }

    /// 組み立てのときに入れた探索のデータを，確かめて(記録があればハッシュは求めずに)読んで切り替える．
    /// 入れていなければ(notInstalled)何もせず，completion も呼ばない
    public func loadSearchTablesInBackground(at directory: URL, records: (any VerificationRecordStoring)?, appVersion: String,
                                             completion: @escaping @Sendable (SearchTables.LoadError) -> Void = { _ in }) {
        loadSearchTablesInBackground(load: { StartupResources.verifiedSearchTables(at: directory, records: records, appVersion: appVersion) }) { result in
            if case .failure(let error) = result, error != .notInstalled { completion(error) }
        }
    }
}

/// エンジンを別のスレッドへ渡すための入れ物．渡したあとに触るのは，鍵で守った useSearchTables だけ
private final class EngineReference: @unchecked Sendable {
    let value: AzooKeyConverterEngine
    init(_ value: AzooKeyConverterEngine) { self.value = value }
}
#endif
