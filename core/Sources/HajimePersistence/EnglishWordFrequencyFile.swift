import Foundation
import HajimeApplication
import HajimeDomain

/// アプリに同梱した，日本語の文の中に英単語が出る回数のデータ(data/english/word-counts.txt)を読む(R-02)．
/// 初めて使うときに読み込む．通信しない
@MainActor
public final class EnglishWordFrequencyFile: EnglishWordFrequencyProviding {
    private let url: URL
    private var loaded: EnglishWordFrequencies??

    public init(url: URL) {
        self.url = url
    }

    public var englishWordFrequencies: EnglishWordFrequencies? {
        if let loaded { return loaded }
        let frequencies = Self.load(url)
        loaded = .some(frequencies)
        return frequencies
    }

    private static func load(_ url: URL) -> EnglishWordFrequencies? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? Int, size <= DefaultSettings.maximumEnglishWordFileBytes,
            let data = try? Data(contentsOf: url) else { return nil }
        return EnglishWordFrequencies(bytes: Array(data))
    }
}
