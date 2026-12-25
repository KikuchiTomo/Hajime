import Foundation
import HajimeDomain

/// ユーザー辞書を「読み<タブ>語<タブ>品詞」の行のテキストで読み書きする．
/// 品詞は Google 日本語入力の品詞の名前で書き，読むときは他の IME の品詞の名前も対応付ける(WordClass(partOfSpeech:))．
/// 品詞の列が無い行は名詞として読む．4 列目はコメント(Google 日本語入力の書き出しと同じ)．長すぎるコメントは上限の長さで切る
/// Google 日本語入力・Microsoft IME(UTF-16)・ATOK の書き出し，Shift_JIS・EUC-JP のファイル，macOS のユーザ辞書の plist，SKK の辞書も読む
public enum UserDictionaryFile {
    public enum FileError: Error, Equatable {
        case fileTooLarge(maximumBytes: Int)
        case notText
    }

    /// 外から来るファイルなので，大きさに上限を設け，読みと語の形を確かめた行だけを使う(docs/dev/SECURITY-MODEL.md)
    public static func read(from url: URL) throws -> [UserDictionaryEntry] {
        try readCounting(from: url).entries
    }

    /// 読めた語と，形の誤った行(コメントと空の行を除く)の数
    public static func readCounting(from url: URL) throws -> (entries: [UserDictionaryEntry], skipped: Int) {
        try readCounting(from: url, maximumBytes: DefaultSettings.maximumUserDictionaryFileBytes)
    }

    /// サイズの上限を指定して読む．リンクした辞書(LinkedDictionaryFile)はインポートより小さい上限で読む
    static func readCounting(from url: URL, maximumBytes: Int) throws -> (entries: [UserDictionaryEntry], skipped: Int) {
        let data: Data
        do {
            data = try ProtectedFile.read(from: url, maximumBytes: maximumBytes)
        } catch let error as ProtectedFile.TooLarge {
            throw FileError.fileTooLarge(maximumBytes: error.maximumBytes)
        }
        return try readCounting(data)
    }

    /// 開いてあるファイル(コマンド hajime-ime の標準入力)から，終わりまで読む
    static func readCounting(from handle: FileHandle) throws -> (entries: [UserDictionaryEntry], skipped: Int) {
        let maximumBytes = DefaultSettings.maximumUserDictionaryFileBytes
        var data = Data()
        while data.count <= maximumBytes, let bytes = try handle.read(upToCount: maximumBytes + 1 - data.count), !bytes.isEmpty { data += bytes }
        guard data.count <= maximumBytes else { throw FileError.fileTooLarge(maximumBytes: maximumBytes) }
        return try readCounting(data)
    }

    private static func readCounting(_ data: Data) throws -> (entries: [UserDictionaryEntry], skipped: Int) {
        // 他の IME の書き出しをそのまま読めるよう，文字コードと形(タブ区切り・macOS の plist・SKK)は取り込む辞書と同じに見分ける
        if DictionaryFileReader.isPropertyList(data) { return try fromOtherFormat(data) }
        guard let text = DictionaryFileReader.decode(data) else {
            return try fromOtherFormat(data)
        }
        if DictionaryFileReader.detectFormat(text) == .skk { return try fromOtherFormat(data) }
        let entries = parse(text)
        return (entries, max(entryLines(text).count - entries.count, 0))
    }

    /// タブ区切りでないファイル(plist・SKK)を取り込む辞書と同じに読む．形の誤った行は数えない
    private static func fromOtherFormat(_ data: Data) throws -> (entries: [UserDictionaryEntry], skipped: Int) {
        guard let words = try? DictionaryFileReader.parse(data) else { throw FileError.notText }
        return (words.map { UserDictionaryEntry(reading: $0.reading, word: $0.word, wordClass: $0.wordClass) }.filter(\.isValid), 0)
    }

    /// UTF-8 か，BOM の付いた UTF-16(Windows の辞書ツールが書き出す形)だけを読む(決まりの一覧のファイル RuleListFile が使う)．
    /// BOM の無い UTF-16 はほとんどどんなバイト列でも読めてしまい，Shift_JIS などを文字化けしたまま読むため
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(2))
        if bytes == [0xFF, 0xFE] || bytes == [0xFE, 0xFF] {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8)
    }

    public static func parse(_ text: String) -> [UserDictionaryEntry] {
        entryLines(text).compactMap { line in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { return nil }
            let wordClass = columns.count >= 3 ? WordClass(partOfSpeech: String(columns[2])) : DefaultSettings.userWordClass
            let comment = columns.count >= 4 ? String(columns[3].trimmingCharacters(in: .whitespaces).prefix(DefaultSettings.maximumUserDictionaryCommentLength)) : ""
            let entry = UserDictionaryEntry(reading: String(columns[0]), word: String(columns[1]), wordClass: wordClass, comment: comment)
            return entry.isValid ? entry : nil
        }
    }

    /// 語として読む行(「!」「#」で始まる行と空の行を除く)
    private static func entryLines(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("!") && !$0.hasPrefix("#") }
    }

    public static func write(_ entries: [UserDictionaryEntry], to url: URL) throws {
        let text = entries.map { entry in
            let line = "\(entry.reading)\t\(entry.word)\t\(entry.wordClass.partOfSpeechName)"
            return entry.comment.isEmpty ? line : line + "\t" + entry.comment
        }.joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}
