import Foundation
import HajimeApplication
import HajimeDomain

/// 取り込んだ連想の辞書を，辞書ごとに索引のファイルに置き，語で引く(R-18)．
///
/// 索引のファイルは「見出しの語<タブ>意味の説明<タブ>語<タブ>語…」の行を見出しのバイト順に並べた UTF-8 のテキスト(SortedTabFile)．
/// まとまりの語ごとに，その語を見出しにした行を書く．見出しが同じ行は取り込んだファイルの順(よく使う意味が先)のまま並べる．
/// 起動時には読まず，初めて引くときに開く．
///
/// 同梱の辞書(AssociationDictionary.isBundled)は，アプリに入れた取り込む形のファイル(bundledSource)を裏で読んで索引を作り，中身はファイルのまま引く．
/// 読み終わるまでと，読めなかったときは何も返さない(連想変換だけが効かなくなり，入力は止めない)
@MainActor
public final class AssociationDictionaryStore: AssociationLookup {
    /// 置き場所(Application Support の associations/)
    public let directory: URL
    private var indexes: [String: SortedTabFile] = [:]
    /// 同梱の辞書のファイル．無ければ同梱の辞書は引けない
    private let bundledSource: URL?
    private var bundled: BundledIndex?
    private var bundledLoading: Task<Void, Never>?
    /// 同梱の辞書を読み終えたら，その意味の数を書く設定．設定の画面は設定の groupCount を「〜件の意味」として出すので，
    /// 書かないと同梱の辞書がいつも 0 件に見える(既定値の groupCount は 0)
    private let settings: (any SettingsStoring)?

    public init(directory: URL, bundledSource: URL? = nil, settings: (any SettingsStoring)? = nil) {
        self.directory = directory
        self.bundledSource = bundledSource
        self.settings = settings
    }

    /// 同梱の辞書を裏で読み始める．起動時に呼んでおくと，初めて連想変換を使うときに待たない
    public func preloadBundled() {
        guard bundledLoading == nil, let source = bundledSource else { return }
        bundledLoading = Task.detached(priority: .utility) { [weak self] in
            let index = BundledIndex.load(source)
            await self?.finishLoading(index)
        }
    }

    /// 同梱の辞書を読み終わるまで待つ(試す道具とテストのため)
    public func waitForBundled() async {
        preloadBundled()
        await bundledLoading?.value
    }

    private func finishLoading(_ index: BundledIndex?) {
        bundled = index
        guard let count = index?.groupCount, let settings,
            settings.current.associationDictionaries.contains(where: { $0.isBundled && $0.groupCount != count }) else { return }
        try? settings.update { current in
            for position in current.associationDictionaries.indices where current.associationDictionaries[position].isBundled {
                current.associationDictionaries[position].groupCount = count
            }
        }
    }

    public func url(for dictionary: AssociationDictionary) -> URL {
        directory.appendingPathComponent(dictionary.indexFileName)
    }

    /// まとまりを語ごとの行にして索引のファイルに書く
    public nonisolated static func write(_ groups: [AssociationGroup], to url: URL) throws {
        var lines: [String] = []
        for group in groups where group.isValid {
            for word in group.words {
                lines.append(([word, group.label] + group.words.filter { $0 != word }).joined(separator: "\t"))
            }
        }
        try SortedTabFile.write(lines, to: url)
    }

    /// 取り込み直したあとに呼ぶ．開いている索引を閉じ，次に引くときに開き直す
    public func reload(_ dictionary: AssociationDictionary) {
        indexes[dictionary.id] = nil
    }

    public func remove(_ dictionary: AssociationDictionary) {
        indexes[dictionary.id] = nil
        try? FileManager.default.removeItem(at: url(for: dictionary))
    }

    public func groups(for word: String, in dictionary: AssociationDictionary) -> [AssociationGroup] {
        if dictionary.isBundled {
            preloadBundled()
            return bundled?.groups(for: word) ?? []
        }
        guard dictionary.hasValidIdentity, let index = index(for: dictionary) else { return [] }
        return index.lines(withKey: word).compactMap(Self.parse)
    }

    private func index(for dictionary: AssociationDictionary) -> SortedTabFile? {
        if let index = indexes[dictionary.id] { return index }
        guard let index = SortedTabFile(url: url(for: dictionary)) else { return nil }
        indexes[dictionary.id] = index
        return index
    }

    /// 行をまとまりに読む．まとまりの語は見出しを除いたもの．
    /// 索引のファイルを書き換えられていても変な語を出さないよう，取り込むときと同じ確かめをする
    private static func parse(_ line: String) -> AssociationGroup? {
        let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard columns.count >= 3 else { return nil }
        let others = Array(columns.dropFirst(2))
        guard AssociationGroup(label: columns[1], words: [columns[0]] + others).isValid else { return nil }
        return AssociationGroup(label: columns[1], words: others)
    }
}

/// 同梱の辞書．中身は値の形に組み立てて持たず，単語ごとに，その単語を含むまとまりの行の場所だけを持ち，引くときに行を読む．作ったあとは変えない
final class BundledIndex: Sendable {
    private let text: Data
    /// まとまりごとの，行の場所(ファイルの順)
    private let lines: [Line]
    /// (単語のハッシュ，まとまりの番号)を昇順に並べたもの
    private let words: [UInt64]

    private struct Line {
        /// 行の始まりの位置
        var start: UInt32
        /// 行をタブで分けたものが，そのまま「説明，語，語…」になるか(除く空白や，重なる語が無い)．引くときに調べ直さずに済む
        var isPlain: Bool
    }

    /// - Parameters:
    ///   - text: UTF-8 の中身
    ///   - kept: 引くときに読む中身(text と同じもの．ファイルのまま引くため)．省けば text を持つ
    init(text: Data, kept: Data? = nil) {
        var lines: [Line] = [], words: [UInt64] = []
        text.withUnsafeBytes { bytes in
            var start = 0
            while start < bytes.count, lines.count < DefaultSettings.maximumAssociationGroups {
                let end = Self.lineEnd(in: bytes, from: start)
                if end > start, let group = Self.group(in: bytes, start..<end) {
                    for word in group.words { words.append(UInt64(Self.hash(word)) << 32 | UInt64(lines.count)) }
                    lines.append(Line(start: UInt32(start), isPlain: Self.plainGroup(in: bytes, start..<end) == group))
                }
                start = end + 1
            }
        }
        self.text = kept ?? text
        self.lines = lines
        self.words = words.sorted()
    }

    /// まとまり(意味)の数
    var groupCount: Int { lines.count }

    /// 読めなければ nil．取り込むときと同じ大きさの上限と形の確かめをする(AssociationFileReader)
    static func load(_ url: URL) -> BundledIndex? {
        guard let text = try? ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumAssociationFileBytes),
              String(data: text, encoding: .utf8) != nil, let kept = DataFile.mapped(url, matching: text) else { return nil }
        let index = BundledIndex(text: text, kept: kept)
        return index.groupCount > 0 ? index : nil
    }

    /// word を含むまとまり．まとまりの語は word を除いたもの
    func groups(for word: String) -> [AssociationGroup] {
        let hash = UInt64(Self.hash(word))
        var low = 0, high = words.count
        while low < high {
            let middle = (low + high) / 2
            if words[middle] >> 32 < hash { low = middle + 1 } else { high = middle }
        }
        return text.withUnsafeBytes { bytes in
            var result: [AssociationGroup] = []
            while low < words.count, words[low] >> 32 == hash {
                let line = lines[Int(words[low] & UInt64(UInt32.max))]
                low += 1
                let start = Int(line.start)
                guard start < bytes.count else { continue }
                let range = start..<Self.lineEnd(in: bytes, from: start)
                guard let group = line.isPlain ? Self.plainGroup(in: bytes, range) : Self.group(in: bytes, range) else { continue }
                let others = group.words.filter { $0 != word }
                // 別の単語のハッシュが重なることがあるので，word が行にあることを確かめる
                if others.count < group.words.count { result.append(AssociationGroup(label: group.label, words: others)) }
            }
            return result
        }
    }

    private static func group(in bytes: UnsafeRawBufferPointer, _ range: Range<Int>) -> AssociationGroup? {
        AssociationFileReader.parseLine(Substring(decoding: UnsafeRawBufferPointer(rebasing: bytes[range]), as: UTF8.self))
    }

    /// 行をタブで分けただけのまとまり
    private static func plainGroup(in bytes: UnsafeRawBufferPointer, _ range: Range<Int>) -> AssociationGroup? {
        var columns: [String] = []
        var start = range.lowerBound
        for index in range where bytes[index] == UInt8(ascii: "\t") {
            columns.append(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self))
            start = index + 1
        }
        columns.append(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<range.upperBound]), as: UTF8.self))
        let group = AssociationGroup(label: columns[0], words: Array(columns.dropFirst()))
        return group.isValid ? group : nil
    }

    private static func lineEnd(in bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var end = start
        while end < bytes.count, bytes[end] != UInt8(ascii: "\n"), bytes[end] != UInt8(ascii: "\r") { end += 1 }
        return end
    }

    /// 単語の UTF-8 の FNV-1a(32 ビット)
    private static func hash(_ word: String) -> UInt32 {
        word.utf8.reduce(0x811c_9dc5) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
    }
}
