import Foundation
import HajimeConverter
import HajimeDomain

/// 変換器が書き出した学習のファイルから，覚えた語句の一覧を読む．書くことはしない(消すのは変換器に頼む)．
///
/// 変換器は一覧を返さないので，書き出したファイルの形をここで読む(fork の LearningMemory.swift と Loudstxt3Builder)．
/// - memory.memorymetadata: 先頭の 4 バイトが読みの数．読みごとに，語の数(1 バイト)と，語ごとの 最後に使った日・更新した日(2 バイトずつ)・回数(1 バイト)
/// - memory0.loudstxt3, memory1.loudstxt3, …: 先頭の 2 バイトが読みの数，続けて読みごとの位置(4 バイトずつ)．位置の先は，語の数(2 バイト)，
///   語ごとの品詞などの数(10 バイトずつ)，読みと語をタブでつないだ UTF-8 の文字列．読みと同じ語は空にしてある
///
/// 数はどれもリトルエンディアン．形に合わない読みは飛ばし，途中で切れたファイルは，読めたところまでにする
struct LearnedMemoryFile {
    /// 日の数え始め(1970-01-01 からの日数)
    private static let firstDay = 19_000
    private static let numbersPerWord = 10
    private static let usageBytes = 5

    let directory: URL

    func entries() -> [LearnedEntry] {
        // 書き出しの途中で止まったときの印．ファイルどうしがそろっていないことがあるので読まない(次に書き出すときに変換器が直す)
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".pause").path),
              let metadata = read("memory.memorymetadata"), let readingCount = Self.number(metadata, at: 0, bytes: 4) else { return [] }
        var entries: [LearnedEntry] = []
        var offset = 4
        var seen = 0
        for shard in 0... {
            guard seen < readingCount, let data = read("memory\(shard).loudstxt3"), let count = Self.number(data, at: 0, bytes: 2), count > 0 else { break }
            for index in 0..<count {
                guard let words = Self.number(metadata, at: offset, bytes: 1), offset + 1 + words * Self.usageBytes <= metadata.count else { return entries }
                let usage = (0..<words).map { word in
                    let start = offset + 1 + word * Self.usageBytes
                    return (day: Self.number(metadata, at: start, bytes: 2) ?? 0, count: Self.number(metadata, at: start + 4, bytes: 1) ?? 0)
                }
                offset += 1 + words * Self.usageBytes
                guard words > 0, let (reading, texts) = Self.phrases(data, index: index, count: count), texts.count == words else { continue }
                for (text, usage) in zip(texts, usage) {
                    entries.append(LearnedEntry(kind: .phrase, reading: KanaWidth.hiragana(from: reading), text: text.isEmpty ? reading : text,
                                                count: usage.count, lastDay: Self.firstDay + usage.day))
                }
            }
            seen += count
        }
        return entries
    }

    /// 学習の語を，品詞と意味の番号もつけて読む(自作のエンジンの学習へ移すため)．読みはカタカナのまま
    func words() -> [LearningMemory.Entry] {
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".pause").path),
              let metadata = read("memory.memorymetadata"), let readingCount = Self.number(metadata, at: 0, bytes: 4) else { return [] }
        var result: [LearningMemory.Entry] = []
        var offset = 4
        var seen = 0
        for shard in 0... {
            guard seen < readingCount, let data = read("memory\(shard).loudstxt3"), let count = Self.number(data, at: 0, bytes: 2), count > 0 else { break }
            for index in 0..<count {
                guard let words = Self.number(metadata, at: offset, bytes: 1), offset + 1 + words * Self.usageBytes <= metadata.count else { return result }
                let usage = (0..<words).map { word in
                    let start = offset + 1 + word * Self.usageBytes
                    return (day: Self.number(metadata, at: start, bytes: 2) ?? 0, count: Self.number(metadata, at: start + 4, bytes: 1) ?? 0)
                }
                offset += 1 + words * Self.usageBytes
                guard words > 0, let (reading, texts) = Self.phrases(data, index: index, count: count), texts.count == words,
                      let start = Self.number(data, at: 2 + index * 4, bytes: 4) else { continue }
                for (number, (text, usage)) in zip(texts, usage).enumerated() {
                    let base = start + 2 + number * Self.numbersPerWord
                    guard let leftClass = Self.number(data, at: base, bytes: 2), let rightClass = Self.number(data, at: base + 2, bytes: 2),
                          let meaning = Self.number(data, at: base + 4, bytes: 2) else { continue }
                    result.append(LearningMemory.Entry(ruby: reading, surface: text.isEmpty ? reading : text, leftClass: leftClass, rightClass: rightClass,
                                                       meaning: meaning, count: max(usage.count, 1), lastDay: Self.firstDay + usage.day))
                }
            }
            seen += count
        }
        return result
    }

    private func read(_ name: String) -> [UInt8]? {
        (try? Data(contentsOf: directory.appendingPathComponent(name))).map { [UInt8]($0) }
    }

    /// 読みと語の並び
    private static func phrases(_ data: [UInt8], index: Int, count: Int) -> (reading: String, texts: [String])? {
        let header = 2 + count * 4
        guard let start = number(data, at: 2 + index * 4, bytes: 4), start >= header,
              let words = number(data, at: start, bytes: 2), words > 0 else { return nil }
        let end = index == count - 1 ? data.count : number(data, at: 2 + (index + 1) * 4, bytes: 4) ?? 0
        let textStart = start + 2 + words * numbersPerWord
        guard textStart <= end, end <= data.count, let text = String(bytes: data[textStart..<end], encoding: .utf8) else { return nil }
        let fields = text.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard let reading = fields.first, !reading.isEmpty else { return nil }
        return (reading, Array(fields.dropFirst()))
    }

    private static func number(_ data: [UInt8], at offset: Int, bytes: Int) -> Int? {
        guard offset >= 0, offset + bytes <= data.count else { return nil }
        return (0..<bytes).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
    }
}
