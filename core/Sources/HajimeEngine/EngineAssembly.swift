import Foundation
import HajimeApplication
import HajimeDomain

/// かな漢字変換のエンジン(自作の HajimeConverterEngine)と，エンジンに頼る部品を作る．
/// composition root(hajime-engine-host・macOS のアプリ)はこれを呼ぶ
@MainActor
public enum EngineAssembly {
    /// 追加の語彙(拡張辞書)の配布物(HJCD の形の辞書)
    public static var extraVocabularyRelease: ExtraVocabularyRelease {
        DefaultSettings.converterExtraVocabularyRelease
    }

    /// 起動のときに確かめて読んだもの(モデル・辞書)．無いものは nil
    public struct Loaded {
        public var nihongoKit: NihongoKitModel?
        public var dictionary: BundledDictionary?

        public init(nihongoKit: NihongoKitModel?, dictionary: BundledDictionary?) {
            self.nihongoKit = nihongoKit
            self.dictionary = dictionary
        }
    }

    /// 変換エンジン．辞書は同梱の辞書のディレクトリ(確かめた辞書が無いときは bundledDictionaryDirectory)の HJCD を読む
    public static func makeEngine(memoryDirectory: URL, versionString: String, loaded: Loaded, bundledDictionaryDirectory: URL) throws -> HajimeConverterEngine {
        let directory = loaded.dictionary?.url ?? bundledDictionaryDirectory
        let engine = try HajimeConverterEngine(dictionaryFile: directory.appendingPathComponent(DefaultSettings.converterDictionaryFileName),
                                               readingShares: loaded.dictionary?.readingShares, memoryDirectory: memoryDirectory,
                                               readingIndexFile: loaded.dictionary?.readingIndexURL, versionString: versionString)
        // 自前のモデル nihongoKit があれば，自作の推論エンジンで動かして仲裁役に使う(読めなければ古典だけで変換する)
        if let kit = loaded.nihongoKit, let scorer = try? NihongoKitScorer(file: kit.url) {
            engine.useArbiter(model: scorer, rule: DefaultSettings.converterArbiter)
        }
        return engine
    }

    /// 打ち間違いの訂正を別に求めるもの(nihongoKit があるときだけ)．nihongoKit を自作の推論エンジンで動かす(読めなければ訂正しない)
    public static func makeTypoService(engine: HajimeConverterEngine, loaded: Loaded) -> (any TypoCorrecting)? {
        loaded.nihongoKit.flatMap { try? NihongoKitTypoService(file: $0.url, engine: engine) }
    }

    /// 再変換で，OS が読みを教えない文字の読みを求めるもの(同梱の辞書の表記の索引と，辞書の接続の値)
    public static func makeSurfaceReadings(engine: HajimeConverterEngine, dictionary: BundledDictionary?) -> (any SurfaceReadingLookup)? {
        guard let file = dictionary?.surfaceIndexURL else { return nil }
        return makeSurfaceReadings(engine: engine, indexFile: file)
    }

    /// 表記の索引のファイルから作る(評価の道具は，確かめていない辞書のディレクトリの索引を渡す)．ファイルが無いか，形が合わなければ nil
    public static func makeSurfaceReadings(engine: HajimeConverterEngine, indexFile file: URL) -> (any SurfaceReadingLookup)? {
        let converter = engine.whole.converter
        // 表記の索引は，自作のエンジンの辞書と同じ辞書から作ったもの(配布物で辞書と一緒に入れる．--write-converter-surface-index)．
        // 品詞の番号の意味は辞書の品詞の表
        return SurfaceReader(indexFile: file, connection: { -converter.connectionCost(after: $0, before: $1) }, marks: engine.marks)
    }
}
