import Foundation
import HajimeDomain
import Testing
@testable import HajimeEngine

@Suite("表記から読みを求める")
@MainActor
struct SurfaceReaderTests {
    private static func word(_ surface: String, _ reading: String, _ value: Float, _ id: UInt16 = 1285) -> SurfaceIndex.Word {
        .init(surface: surface, reading: reading, value: value, leftID: id, rightID: id)
    }

    private static let sample = [
        word("君", "クン", -7, 1298), word("君", "キミ", -7.5, 1306), word("が", "ガ", -3, 151), word("開く", "ヒラク", -9, 772),
        word("新聞", "シンブン", -7), word("記者", "キシャ", -7), word("新聞記者", "シンブンキシャ", -9), word("月", "ガツ", -10, 1300), word("、", "、", -1.5, 10),
    ]

    /// 接続の値の無い辞書(どの組も同じ値)で，語の値だけで決まる読みを確かめる
    private static func reader(_ words: [SurfaceIndex.Word] = sample) throws -> SurfaceReader {
        SurfaceReader(index: try #require(SurfaceIndex(words: words)), dictionaryDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-none"))
    }

    @Test("書いた語を，そのまま表記で引ける．区画をまたいでも漏らさない")
    func roundTrip() throws {
        // 1 つの区画(32 語)に入りきらない同じ表記の語と，頭の同じ表記の語
        let same = (0..<80).map { Self.word("生", String(repeating: "ア", count: $0 + 1), -5, UInt16($0)) }
        let similar = (0..<100).map { Self.word("生" + String(repeating: "物", count: $0 % 10 + 1), "セイ" + String(repeating: "イ", count: $0), -6) }
        let words = Self.sample + same + similar
        let index = try #require(SurfaceIndex(words: words))
        #expect(index.count == words.count)
        for surface in Set(words.map(\.surface)) {
            #expect(Set(index.words(surface: surface)) == Set(words.filter { $0.surface == surface }))
        }
        #expect(index.words(surface: "無い").isEmpty && index.words(surface: "").isEmpty)
        #expect(SurfaceIndex(data: index.data)?.count == index.count)
    }

    @Test("壊れたファイルは使わない")
    func brokenData() throws {
        let data = try #require(SurfaceIndex(words: Self.sample)).data
        #expect(SurfaceIndex(data: Data()) == nil)
        #expect(SurfaceIndex(data: data.dropLast()) == nil)
        for offset in [0, 4, 8, 16] {
            var broken = data
            broken.replaceSubrange(offset..<offset + 4, with: [0xff, 0xff, 0xff, 0x7f])
            #expect(SurfaceIndex(data: broken) == nil)
        }
        // 区画の中が壊れていても，範囲の外は読まない
        for offset in data.indices.dropFirst(24) {
            var broken = data
            broken[offset] = 0xff
            if let index = SurfaceIndex(data: broken) { for word in Self.sample { _ = index.words(surface: word.surface) } }
        }
    }

    @Test("索引のファイルが無いか壊れていれば，作らずに nil を返す(再変換は，OS が読みを教えた文字とかなだけの文字に限る)")
    func missingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-surface-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(DefaultSettings.surfaceIndexFileName)
        #expect(SurfaceReader(indexFile: file, dictionaryDirectory: directory) == nil)
        try Data("abc".utf8).write(to: file)
        #expect(SurfaceReader(indexFile: file, dictionaryDirectory: directory) == nil)
        try #require(SurfaceIndex(words: Self.sample)).data.write(to: file)
        #expect(SurfaceReader(indexFile: file, dictionaryDirectory: directory)?.readings(of: "記者", after: "").first?.reading == "きしゃ")

        // 辞書なしで作ったあと，合った辞書を渡すと引けるようになる(同梱の辞書が合わずに起動し，あとで切り替えたとき)
        let bundled = BundledSurfaceReader(dictionary: nil)
        #expect(bundled.readings(of: "記者", after: "").isEmpty)
        bundled.use(BundledDictionary(url: directory, termDictionaryURL: nil, readingIndexURL: nil, readingSharesURL: nil, surfaceIndexURL: file))
        #expect(bundled.readings(of: "記者", after: "").first?.reading == "きしゃ")
    }

    @Test("索引に入れるのは，値の低くない漢字の語とひらがなの語，漢字 1 字の語，記号")
    func accepts() {
        #expect(SurfaceIndex.accepts(surface: "新聞", reading: "シンブン", value: -7))
        #expect(!SurfaceIndex.accepts(surface: "新聞", reading: "シンブン", value: -17))
        #expect(SurfaceIndex.accepts(surface: "鱻", reading: "セン", value: -30))
        #expect(SurfaceIndex.accepts(surface: "です", reading: "デス", value: -3))
        #expect(!SurfaceIndex.accepts(surface: "です", reading: "ダ", value: -3))
        #expect(!SurfaceIndex.accepts(surface: "テレビ", reading: "テレビ", value: -7))
        #expect(!SurfaceIndex.accepts(surface: "TV", reading: "テレビ", value: -7))
        #expect(SurfaceIndex.accepts(surface: "、", reading: "、", value: -2))
    }

    @Test("読みをもっともらしい順に返す．語の並びは元の文字のまま")
    func readings() throws {
        let reader = try Self.reader()
        #expect(reader.readings(of: "君が", after: "").map(\.reading) == ["くんが", "きみが"])
        let whole = try #require(reader.readings(of: "新聞記者", after: "").first)
        #expect(whole.reading == "しんぶんきしゃ" && whole.words.map(\.text) == ["新聞記者"])
        #expect(reader.readings(of: "鱻", after: "").isEmpty)
        #expect(reader.readings(of: "", after: "").isEmpty)
        #expect(reader.readings(of: String(repeating: "君", count: DefaultSettings.maximumReconversionLength + 1), after: "").isEmpty)
    }

    @Test("数字・英字・カタカナ・記号はそのまま読みに入る．全角と半角は，元の文字を変えずに読みだけそろえる", arguments: [
        ("3月", "3がつ"), ("３月", "3がつ"), ("IT記者", "ITきしゃ"), ("ＩＴ記者", "ITきしゃ"), ("テレビ記者", "てれびきしゃ"), ("ﾃﾚﾋﾞ記者", "てれびきしゃ"), ("君が、記者", "くんが、きしゃ"),
    ])
    func mixed(_ text: String, _ reading: String) throws {
        let first = try #require(Self.reader().readings(of: text, after: "").first)
        #expect(first.reading == reading)
        #expect(first.words.map(\.text).joined() == text)
        #expect(first.words.reduce(0) { $0 + $1.readingCount } == reading.count)
    }

    @Test("前の文字とつなぐと別の読みになるときは，その読みを第 1 にする．前に読めない字があっても使える")
    func precedingText() throws {
        // 「細君」はサイクン，「母君」はハハギミ のように，前の字との語で読みが決まる
        let reader = try Self.reader(Self.sample + [Self.word("細君", "サイクン", -7), Self.word("姫君が", "ヒメキミガ", -7)])
        #expect(reader.readings(of: "君が", after: "姫").first?.reading == "きみが")
        #expect(reader.readings(of: "君が", after: "鱻細").first?.reading == "くんが")
        #expect(Set(reader.readings(of: "君が", after: "姫").map(\.reading)) == ["くんが", "きみが"])
    }
}
