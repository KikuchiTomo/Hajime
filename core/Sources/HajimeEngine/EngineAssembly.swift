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
        return try HajimeConverterEngine(dictionaryFile: directory.appendingPathComponent(DefaultSettings.converterDictionaryFileName),
                                         readingShares: loaded.dictionary?.readingShares, memoryDirectory: memoryDirectory,
                                         readingIndexFile: loaded.dictionary?.readingIndexURL, versionString: versionString)
        #endif
    }

    /// 打ち間違いの訂正を別に求めるもの(nihongoKit か Zenzai があるときだけ．nihongoKit を先に使う)．自作のエンジンではまだ無い
    public static func makeTypoService(loaded: Loaded, memoryDirectory: URL, versionString: String) -> (any TypoCorrecting)? {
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
            // 表記の索引は同梱の辞書 0.6.2(azooKey の辞書の品詞の番号)から作ったもの．自作のエンジンの辞書も同じ番号のときだけ使う
            guard engine.classes == .azooKey else { return nil }
            return SurfaceReader(indexFile: file, connection: { -converter.connectionCost(after: $0, before: $1) }, marks: .azooKey)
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
