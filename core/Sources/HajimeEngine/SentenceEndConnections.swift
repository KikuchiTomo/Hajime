import Foundation

/// 最後の語の品詞から，文末(品詞の番号 CIDData.EOS)へのつながりの値を引くもの．
///
/// 変換器は，最後の語と文末のつながりの値を足さない(FullInputProcessing.updateResultNode)．辞書には値があるので，ここで品詞ごとに 1 回だけ読んで覚える．
/// ファイル(cb/<左の語の品詞>.binary)は，(右の語の品詞，値)の組の並びで，先頭の組は，載っていない品詞の値
final class SentenceEndConnections: @unchecked Sendable {
    private struct Entry {
        var partOfSpeech: Int32
        var value: Float
    }

    private let directory: URL
    private let lock = NSLock()
    private var values: [Int: Float] = [:]

    init(dictionaryDirectory: URL) {
        directory = dictionaryDirectory.appendingPathComponent("cb", isDirectory: true)
    }

    /// 読めないときは nil(文末の点を足さない)
    func value(after partOfSpeech: Int, end: Int) -> Float? {
        lock.lock()
        defer { lock.unlock() }
        if let known = values[partOfSpeech] { return known }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(partOfSpeech).binary")) else { return nil }
        let entries = data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count - MemoryLayout<Entry>.size + 1, by: MemoryLayout<Entry>.stride).map { bytes.loadUnaligned(fromByteOffset: $0, as: Entry.self) }
        }
        guard let missing = entries.first else { return nil }
        let found = entries.dropFirst().first { Int($0.partOfSpeech) == end }?.value ?? missing.value
        values[partOfSpeech] = found
        return found
    }
}
