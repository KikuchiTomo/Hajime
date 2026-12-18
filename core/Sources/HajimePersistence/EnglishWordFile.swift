import Foundation
import HajimeApplication
import HajimeDomain

/// アプリに同梱した英単語のデータ(data/english/english-words.txt)を読む(R-24)．
/// 初めて使うときに読み込む．読めなければ OS のスペルチェッカーだけを使う．通信しない
@MainActor
public final class EnglishWordFile: EnglishWordProviding {
    private let url: URL
    private var loaded: EnglishWordList??

    public init(url: URL) {
        self.url = url
    }

    public var englishWords: EnglishWordList? {
        if let loaded { return loaded }
        let list = Self.load(url)
        loaded = .some(list)
        return list
    }

    private static func load(_ url: URL) -> EnglishWordList? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? Int, size <= DefaultSettings.maximumEnglishWordFileBytes,
            let data = try? Data(contentsOf: url) else { return nil }
        let list = EnglishWordList(bytes: Array(data))
        return list.isEmpty ? nil : list
    }
}
