import Foundation
import HajimeDomain

/// 探索の中で使う表(SearchLanguageModel)と，一緒に使う文字 n-gram の言語モデルの表，並べ直しの重みのファイルの組(R-25)．
///
/// 重みはこの組で合わせた値なので，全部そろって，大きさとハッシュが合ったときだけ使う．1 つでも無いか合わなければ全部使わず，
/// 同梱の言語モデルの表(LanguageModelFile)だけの変換で動く．
/// 取得元とファイルの一覧は tools/models/search-tables.tsv にある．版を変えるときは一覧と kind.file を一緒に変える．
/// 表を 1 つ足すときは Kind・一覧・THIRD_PARTY_NOTICES.md と，macOS の apps/macos/project.yml の入力と出力に足す
public struct SearchTables: Sendable {
    public enum LoadError: Error, Equatable {
        /// 組み立てのときに入れていない(1 つも無い)
        case notInstalled
        /// 大きさかハッシュが合わないか，一部が無い
        case unverified(Kind, ZenzaiModel.VerificationError)
        /// ハッシュは合うが，表として読めない
        case invalid
    }

    public enum Kind: String, CaseIterable, Sendable {
        case sequences, pairs, runs, readingContext, wordSplits, languageModel, ranking

        /// 一覧(tools/models/search-tables.tsv)と同じ値
        var file: (name: String, size: Int, sha256: String) {
            switch self {
            case .sequences: ("hajime-search-0.1.0-sequences.hjft", 185_031_416, "5148565f03d2b0f99ba4915f87f02af783dd9b6728d03b5e3903eb8fcc2e4cca")
            case .pairs: ("hajime-search-0.1.0-pairs.hjft", 56_211_088, "8a320bc6fdde20becda1c4b73db043e36ebbfd2b17deaeeb8abc4540749eeb12")
            case .runs: ("hajime-search-0.1.0-runs.hjft", 5_481_280, "28744ee5be0cab29818403932a7da371322cc407c2c13806622f6761cb0c9b72")
            case .readingContext: ("hajime-search-0.1.0-reading-context.hjft", 14_830_400, "6a9e18fe6085b3f242541eb1bc52df75effde390e8c9f91e8f7f58decf9b3293")
            case .wordSplits: ("hajime-search-0.1.0-word-splits.hjft", 8_062_560, "ee4cc2ce2ffed265e3a62c2ce8a4a66ee1142137f3329f543fe789b160156c02")
            case .languageModel: ("hajime-search-0.1.0-language-model.hjlm2", 33_381_994, "6cdb971e410cd978bf9a8aeaa83f35c2c661a6ad230f5ce382d0d81627150b04")
            case .ranking: ("hajime-search-0.1.0-ranking.bin", 4_194_700, "780f4d6336c3ba0cce06eeb81aa3442c3bd1f40bfb8c25b128631a71225c18aa")
            }
        }
    }

    /// インストール先(macOS はアプリの Resources)で，表を置くディレクトリの名前
    public static let directoryName = "SearchTables"

    public let model: SearchLanguageModel
    /// 同梱の表(LanguageModelFile)の代わりに使う，書き方をそろえた文から作った表
    public let languageModel: CharacterNGramModel

    public static func verified(at directory: URL) throws(LoadError) -> SearchTables {
        try verified(at: directory, files: { $0.file }, previous: nil).tables
    }

    /// 前回の記録(ADR 0017)と同じファイルなら，ハッシュを求めずに読む(StartupResources)．記録は組で 1 つ．
    /// - Parameter files: 確かめる値．テストで小さなファイルを使って確かめるために渡せる
    static func verified(at directory: URL, files: (Kind) -> (name: String, size: Int, sha256: String), previous: VerificationRecord.Entry?)
        throws(LoadError) -> (tables: SearchTables, record: VerificationRecord.Entry?) {
        let items = Kind.allCases.map { kind in
            let file = files(kind)
            return Item(kind: kind, url: directory.appendingPathComponent(file.name), size: file.size, sha256: file.sha256)
        }
        guard items.contains(where: { FileManager.default.fileExists(atPath: $0.url.path) }) else { throw .notInstalled }
        let record = record(of: items, in: directory)
        if record == nil || record != previous {
            // 大きい表が終わるまでに，ほかの表を確かめ終える．理由は一覧の順で最初に見つかったものにする(並べ方で変わらないように)
            let failures = ConcurrentWork.map(items) { item -> LoadError? in
                do throws(ZenzaiModel.VerificationError) {
                    _ = try ZenzaiModel.check(item.url, expectedSize: item.size, expectedSHA256: item.sha256, previous: nil)
                    return nil
                } catch {
                    return .unverified(item.kind, error)
                }
            }
            if let failure = failures.lazy.compactMap({ $0 }).first { throw failure }
        }
        return (try read(Dictionary(uniqueKeysWithValues: items.map { ($0.kind, $0.url) })), record)
    }

    private struct Item: Sendable {
        let kind: Kind
        let url: URL
        let size: Int
        let sha256: String
    }

    /// 大きさが合わないファイルか，属性を読めないファイルがあれば nil(記録を使わずに確かめる)．属性はハッシュを求める前に得る
    private static func record(of items: [Item], in directory: URL) -> VerificationRecord.Entry? {
        var stamps: [(name: String, stamp: FileStamp)] = []
        for item in items {
            guard let stamp = FileDigest.stamp(at: item.url), stamp.size == Int64(item.size) else { return nil }
            stamps.append((item.url.lastPathComponent, stamp))
        }
        let expected = FileDigest.sha256(of: Data(items.map(\.sha256).joined(separator: "\n").utf8))
        return VerificationRecord.Entry(location: directory.path, expectedSHA256: expected, files: FileStamp.digest(of: stamps))
    }

    private static func read(_ urls: [Kind: URL]) throws(LoadError) -> SearchTables {
        func data(_ kind: Kind) throws -> Data {
            guard let url = urls[kind] else { throw LoadError.invalid }
            return try Data(contentsOf: url, options: readingOptions)
        }
        do {
            let model = try SearchLanguageModel(sequences: FingerprintTable(data: data(.sequences)), pairs: FingerprintTable(data: data(.pairs)),
                                                runs: FingerprintTable(data: data(.runs)), readingContext: FingerprintTable(data: data(.readingContext)),
                                                wordSplits: WordSplitTable(table: FingerprintTable(data: data(.wordSplits))),
                                                ranking: SentenceRankingWeights(data: data(.ranking)))
            return SearchTables(model: model, languageModel: try CharacterNGramModel(data: data(.languageModel)))
        } catch {
            throw .invalid
        }
    }

    /// 表は合わせて約 300 MB あり，使うのは一部なので，メモリーに写さずファイルのまま引く．
    /// Linux の Foundation は mappedIfSafe では中身を全部読み込むので，必ずファイルのまま引く指定にする．
    /// Windows は，開いているあいだ更新で置き換えられなくなるおそれがあるので mappedIfSafe にする(LanguageModelFile と同じ)
    private static var readingOptions: Data.ReadingOptions {
        #if os(Linux)
        .alwaysMapped
        #else
        .mappedIfSafe
        #endif
    }
}
