import Foundation
import HajimeApplication
import HajimeDomain

/// 組み込んだかな漢字変換のエンジンと，エンジンに頼る部品を作る．azooKey の fork を使うか自作のエンジンを使うかは，
/// 組み立てのとき(Package.swift の trait AzooKey)に決まる．composition root(hajime-engine-host・macOS のアプリ)は，どちらのときもこれを呼ぶ
@MainActor
public enum EngineAssembly {
    /// azooKey の fork を組み込んだか
    public static var usesAzooKey: Bool {
        #if AzooKey
        true
        #else
        false
        #endif
    }

    /// 追加の語彙(拡張辞書)の配布物．azooKey の fork のエンジンは azooKey の形の辞書，自作のエンジンは HJCD の形の辞書を読む
    public static var extraVocabularyRelease: ExtraVocabularyRelease {
        #if AzooKey
        DefaultSettings.extraVocabularyRelease
        #else
        DefaultSettings.converterExtraVocabularyRelease
        #endif
    }

    /// 起動のときに確かめて読んだもの(モデル・辞書・言語モデル)．無いものは nil
    public struct Loaded {
        public var zenzai: ZenzaiModel?
        public var fastZenzai: ZenzaiModel?
        public var jinen: JinenModel?
        public var fastJinen: JinenModel?
        public var nihongoKit: ZenzaiModel?
        public var dictionary: BundledDictionary?
        public var languageModel: CharacterNGramModel?

        public init(zenzai: ZenzaiModel?, fastZenzai: ZenzaiModel?, jinen: JinenModel?, fastJinen: JinenModel?, nihongoKit: ZenzaiModel?,
                    dictionary: BundledDictionary?, languageModel: CharacterNGramModel?) {
            self.zenzai = zenzai
            self.fastZenzai = fastZenzai
            self.jinen = jinen
            self.fastJinen = fastJinen
            self.nihongoKit = nihongoKit
            self.dictionary = dictionary
            self.languageModel = languageModel
        }
    }

    /// 変換エンジン．辞書は同梱の辞書のディレクトリ(確かめた辞書が無いときは bundledDictionaryDirectory)から読む
    public static func makeEngine(memoryDirectory: URL, versionString: String, loaded: Loaded, bundledDictionaryDirectory: URL) throws -> any ConversionEngine {
        #if AzooKey
        return try AzooKeyConverterEngine(memoryDirectory: memoryDirectory, versionString: versionString, zenzai: loaded.zenzai,
                                          fastZenzai: loaded.fastZenzai, jinen: loaded.jinen, fastJinen: loaded.fastJinen, nihongoKit: loaded.nihongoKit,
                                          dictionaryDirectory: loaded.dictionary?.url, languageModel: loaded.languageModel,
                                          searchModel: nil, readingIndexFile: loaded.dictionary?.readingIndexURL,
                                          readingShares: loaded.dictionary?.readingShares)
        #else
        // 自作のかな漢字変換のエンジン．辞書は同梱の辞書のディレクトリの HJCD を読む
        let directory = loaded.dictionary?.url ?? bundledDictionaryDirectory
        let engine = try HajimeConverterEngine(dictionaryFile: directory.appendingPathComponent(DefaultSettings.converterDictionaryFileName),
                                               readingShares: loaded.dictionary?.readingShares, memoryDirectory: memoryDirectory,
                                               readingIndexFile: loaded.dictionary?.readingIndexURL, versionString: versionString)
        // 自前のモデル nihongoKit があれば，自作の推論エンジンで動かして仲裁役に使う(読めなければ古典だけで変換する)
        if let kit = loaded.nihongoKit, let scorer = try? NihongoKitScorer(file: kit.url) {
            engine.useArbiter(model: scorer, rule: DefaultSettings.converterArbiter)
        }
        return engine
        #endif
    }

    /// 打ち間違いの訂正を別に求めるもの(nihongoKit か Zenzai があるときだけ．nihongoKit を先に使う)．
    /// 自作のエンジンでは，nihongoKit を自作の推論エンジンで動かす(NihongoKitTypoService．読めなければ訂正しない)
    public static func makeTypoService(engine: any ConversionEngine, loaded: Loaded, memoryDirectory: URL, versionString: String) -> (any TypoCorrecting)? {
        if let engine = engine as? HajimeConverterEngine {
            return loaded.nihongoKit.flatMap { try? NihongoKitTypoService(file: $0.url, engine: engine) }
        }
        #if AzooKey
        return (loaded.nihongoKit ?? loaded.zenzai).map { ZenzaiTypoService(zenzai: $0, memoryDirectory: memoryDirectory, versionString: versionString) }
        #else
        return nil
        #endif
    }

    /// 再変換で，OS が読みを教えない文字の読みを求めるもの(同梱の辞書の表記の索引と，辞書の接続の値)
    public static func makeSurfaceReadings(engine: any ConversionEngine, dictionary: BundledDictionary?) -> (any SurfaceReadingLookup)? {
        guard let dictionary, let file = dictionary.surfaceIndexURL else { return nil }
        if let engine = engine as? HajimeConverterEngine {
            let converter = engine.whole.converter
            // 表記の索引は，自作のエンジンの辞書と同じ辞書から作ったもの(配布物で辞書と一緒に入れる．--write-converter-surface-index)．
            // 品詞の番号の意味は辞書の品詞の表
            return SurfaceReader(indexFile: file, connection: { -converter.connectionCost(after: $0, before: $1) }, marks: engine.marks)
        }
        #if AzooKey
        return SurfaceReader(indexFile: file, dictionaryDirectory: dictionary.url)
        #else
        return nil
        #endif
    }

    /// パレットのデータが無いときに絵文字を引くもの(azooKey の fork の絵文字の辞書)．自作のエンジンでは何も引かない(パレットのデータから引く)
    public static func fallbackEmojiLookup(engine: any ConversionEngine) -> any EmojiLooking {
        #if AzooKey
        if let engine = engine as? AzooKeyConverterEngine { return engine }
        #endif
        return NoEmojiLookup()
    }

    /// 同梱の辞書が合わずに起動したら，しばらくして確かめ直し，合えば切り替える(更新の途中で起動したとき)．completion は結果の説明を受け取る
    public static func retryDictionaryInBackground(engine: any ConversionEngine, at directory: URL, after failure: BundledDictionary.VerificationError?,
                                                   records: (any VerificationRecordStoring)?, appVersion: String,
                                                   completion: @escaping @Sendable (String) -> Void) {
        #if AzooKey
        (engine as? AzooKeyConverterEngine)?.retryDictionaryInBackground(at: directory, after: failure, records: records, appVersion: appVersion) {
            completion(String(describing: $0))
        }
        #endif
    }
}

/// 絵文字を引かない(パレットのデータが無く，絵文字の辞書も持たないとき)
@MainActor
private final class NoEmojiLookup: EmojiLooking {
    func emoji(for reading: String, word: EmojiWord, limit: Int) -> [String] { [] }

    func name(of emoji: String) -> String? { nil }

    func didCommit(_ emoji: String, reading: String) {}
}
