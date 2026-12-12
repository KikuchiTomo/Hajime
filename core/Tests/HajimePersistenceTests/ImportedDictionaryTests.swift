import Foundation
@testable import HajimeDomain
@testable import HajimePersistence
import Testing

// テストの文を作る(tsv.data(using:))のに Foundation の符号化を使うので，OS の Foundation が書ける符号化だけを試す．
// Windows の Foundation は EUC-JP を，Linux の Foundation は Shift_JIS と EUC-JP を書けない(ADR 0012 の Linux の残り)
#if canImport(Darwin)
private let readableEncodings: [String.Encoding] = [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .shiftJIS, .japaneseEUC]
#elseif os(Windows)
private let readableEncodings: [String.Encoding] = [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .shiftJIS]
#else
private let readableEncodings: [String.Encoding] = [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian]
#endif

@Suite("取り込む辞書のファイル(R-16)")
struct DictionaryFileReaderTests {
    private let tsv = "!コメント\nでんあつ\t電圧\t名詞\tコメント\nやまだ\t山田\t人名\nとうきょう\t東京\t地名\n"

    @Test("タブ区切りを UTF-8・BOM 付き UTF-8・UTF-16(BOM あり/なし)・Shift_JIS・EUC-JP で読む", arguments: readableEncodings)
    func encodings(encoding: String.Encoding) throws {
        let data = try #require(tsv.data(using: encoding))
        let words = try DictionaryFileReader.parse(data)
        #expect(words == [
            DictionaryWord(reading: "でんあつ", word: "電圧", wordClass: .noun),
            DictionaryWord(reading: "やまだ", word: "山田", wordClass: .personName),
            DictionaryWord(reading: "とうきょう", word: "東京", wordClass: .place),
        ])
    }

    @Test("BOM 付きの UTF-8")
    func utf8BOM() throws {
        let words = try DictionaryFileReader.parse(Data([0xEF, 0xBB, 0xBF]) + Data(tsv.utf8))
        #expect(words.first?.reading == "でんあつ")
    }

    @Test("SKK の形式: 1 行の複数の語と注釈を読み，送り仮名のある読みとコメントの行は読まない")
    func skk() throws {
        let text = ";; okuri-ari entries.\nかくr /書/描/\n;; okuri-nasi entries.\nかんじ /漢字/感じ;注釈/幹事/\nほうりつ /法律/\n"
        let words = try DictionaryFileReader.parse(Data(text.utf8))
        #expect(words.map(\.word) == ["漢字", "感じ", "幹事", "法律"])
        #expect(words.allSatisfy { $0.reading == "かんじ" || $0.reading == "ほうりつ" })
    }

    @Test("macOS のユーザ辞書の plist")
    func propertyList() throws {
        let list: [[String: String]] = [["phrase": "電磁誘導", "shortcut": "でんじゆうどう"], ["phrase": "壊れた", "shortcut": "漢字"]]
        let data = try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
        #expect(try DictionaryFileReader.parse(data) == [DictionaryWord(reading: "でんじゆうどう", word: "電磁誘導")])
    }

    @Test("R-16: Google 日本語入力・Microsoft IME の書き出しにある英字の読みは，打ったときの読みにそろえて読む")
    func romajiReadings() throws {
        let google = try DictionaryFileReader.parse(Data("gh\tGitHub\t固有名詞\t\ntoyota\tトヨタ\t名詞\t\n".utf8))
        #expect(google.map(\.reading) == ["gh", "とよた"])
        // Microsoft IME は BOM の付いた UTF-16 で書き出す
        var utf16 = Data([0xFF, 0xFE])
        utf16.append("!Microsoft IME Dictionary Tool\r\nvscode\tVisual Studio Code\t固有名詞\r\n".data(using: .utf16LittleEndian)!)
        #expect(try DictionaryFileReader.parse(utf16).map(\.word) == ["Visual Studio Code"])
    }

    @Test("カタカナの読みはひらがなにそろえ，形の誤った行は読まない")
    func normalize() throws {
        let words = try DictionaryFileReader.parse(Data("デンアツ\t電圧\n漢字\t壊れた\n\t空\n".utf8))
        #expect(words == [DictionaryWord(reading: "でんあつ", word: "電圧")])
    }

    @Test("品詞の名前を対応付け，分からなければ名詞", arguments: [
        ("名詞", WordClass.noun), ("固有名詞", .properNoun), ("人名", .personName), ("姓", .surname), ("名", .givenName),
        ("地名その他", .place), ("組織", .organization), ("顔文字", .symbol), ("動詞ワ行五段", .noun),
        ("名詞サ変", .suruNoun), ("さ変名詞", .suruNoun), ("名詞・サ変形動", .suruNoun), ("名詞形動", .adjectivalNoun), ("形容動詞", .adjectivalNoun),
        ("副詞", .adverb), ("名詞,副詞可能", .noun), ("感動詞", .interjection), ("短縮よみ", .abbreviation), ("短縮読み", .abbreviation),
        ("固有人名", .personName), ("固有地名", .place), ("固有組織", .organization), ("固有一般", .properNoun),
    ])
    func partOfSpeech(name: String, expected: WordClass) {
        #expect(WordClass(partOfSpeech: name) == expected)
    }

    @Test("書き出す品詞の名前は，読み戻すと同じ品詞になる", arguments: WordClass.allCases)
    func partOfSpeechName(wordClass: WordClass) {
        #expect(WordClass(partOfSpeech: wordClass.partOfSpeechName) == wordClass)
    }

    @Test("上限より大きなファイルは読まない")
    func tooLarge() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try #require({ () -> FileHandle? in
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return FileHandle(forWritingAtPath: url.path)
        }())
        try handle.truncate(atOffset: UInt64(DefaultSettings.maximumImportedDictionaryBytes + 1))
        try handle.close()
        #expect(throws: DictionaryFileReader.FileError.fileTooLarge(maximumBytes: DefaultSettings.maximumImportedDictionaryBytes)) {
            try DictionaryFileReader.read(from: url)
        }
    }
}

@MainActor
@Suite("取り込んだ辞書の索引(R-16)")
struct ImportedDictionaryStoreTests {
    private func makeStore() -> (ImportedDictionaryStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (ImportedDictionaryStore(directory: directory), directory)
    }

    @Test("読みがちょうど一致する語だけを引く")
    func lookup() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dictionary = ImportedDictionary(id: "a", name: "電気", wordCount: 3)
        try ImportedDictionaryStore.write([
            DictionaryWord(reading: "でんあつ", word: "電圧"),
            DictionaryWord(reading: "でんあつ", word: "電圧計"),
            DictionaryWord(reading: "でんあ", word: "電亜"),
            DictionaryWord(reading: "でんあつけい", word: "電圧計"),
        ], to: store.url(for: dictionary))
        #expect(Set(store.words(reading: "でんあつ", in: dictionary).map(\.word)) == ["電圧", "電圧計"])
        #expect(store.words(reading: "でん", in: dictionary).isEmpty)
        #expect(store.words(reading: "でんあつけい", in: dictionary).map(\.word) == ["電圧計"])
    }

    @Test("数十万語の辞書でも，1 つの読みを引くのは 1 ミリ秒もかからない")
    func largeDictionary() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let kana = Array("あいうえおかきくけこさしすせそたちつてとなにぬねの")
        var words: [DictionaryWord] = []
        for i in 0..<300_000 {
            var reading = ""
            var n = i
            repeat {
                reading.append(kana[n % kana.count])
                n /= kana.count
            } while n > 0
            words.append(DictionaryWord(reading: reading, word: "語\(i)"))
        }
        let dictionary = ImportedDictionary(id: "big", name: "大", wordCount: words.count)
        try ImportedDictionaryStore.write(words, to: store.url(for: dictionary))
        _ = store.words(reading: "あ", in: dictionary)
        let clock = ContinuousClock()
        var found = 0
        let elapsed = clock.measure {
            for word in words.prefix(1000) { found += store.words(reading: word.reading, in: dictionary).count }
        }
        #expect(found == 1000)
        #expect(elapsed < .milliseconds(1000))
    }

    @Test("R-16: 引いている辞書も取り込み直せ，読み直すと新しい語を引く．消すと何も残らない")
    func replacesOpenIndex() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dictionary = ImportedDictionary(id: "a", name: "電気", wordCount: 1)
        try ImportedDictionaryStore.write([DictionaryWord(reading: "でんあつ", word: "電圧")], to: store.url(for: dictionary))
        // 引くと，索引のファイルを開いたままになる
        #expect(store.words(reading: "でんあつ", in: dictionary).map(\.word) == ["電圧"])
        try ImportedDictionaryStore.write([DictionaryWord(reading: "でんあつ", word: "電圧計")], to: store.url(for: dictionary))
        // 読み直すまでは，前の語を引き続ける
        #expect(store.words(reading: "でんあつ", in: dictionary).map(\.word) == ["電圧"])
        store.reload(dictionary)
        #expect(store.words(reading: "でんあつ", in: dictionary).map(\.word) == ["電圧計"])
        store.remove(dictionary)
        // 次に起動したとき(置き場所を開き直したとき)には，前の索引も残っていない
        _ = ImportedDictionaryStore(directory: directory)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test("消すと索引のファイルも消える")
    func remove() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dictionary = ImportedDictionary(id: "a", name: "a", wordCount: 1)
        try ImportedDictionaryStore.write([DictionaryWord(reading: "あ", word: "亜")], to: store.url(for: dictionary))
        #expect(store.words(reading: "あ", in: dictionary).count == 1)
        store.remove(dictionary)
        #expect(!FileManager.default.fileExists(atPath: store.url(for: dictionary).path))
        #expect(store.words(reading: "あ", in: dictionary).isEmpty)
    }
}
