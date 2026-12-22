import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence
import Testing

/// 本物の辞書で変換できることを確かめる結合テスト．変換の質そのものは確かめない
@Suite("azooKey のエンジン")
@MainActor
struct AzooKeyConverterAdapterTests {
    private func makeEngine() throws -> AzooKeyConverterEngine {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-engine-\(UUID().uuidString)")
        return try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "Hajime tests")
    }

    @Test("読み全体を変換した候補を返す")
    func converts() throws {
        let session = try makeEngine().makeSession()
        let candidates = session.candidates(for: "へんかん")
        #expect(candidates.contains { $0.text == "変換" && $0.readingCount == 4 })
    }

    @Test("打っている読みに続く語の予測を返し，予測は読み全体を置き換える")
    func predictions() throws {
        let session = try makeEngine().makeSession()
        let predictions = session.predictions(for: "ありがと")
        #expect(predictions.contains { $0.text.hasPrefix("ありがとう") || $0.text.hasPrefix("有難う") })
        #expect(predictions.allSatisfy { $0.readingCount == 4 })
        // 予測を選んで読みを補えるよう，語句全体の読みも返す(打った読みで始まる)
        #expect(predictions.contains { $0.reading?.hasPrefix("ありがと") == true && ($0.reading?.count ?? 0) > 4 })
        #expect(predictions.count <= DefaultSettings.suggestionCount)
    }

    @Test("文の先頭の文節だけの候補も返す")
    func firstClause() throws {
        let session = try makeEngine().makeSession()
        let candidates = session.candidates(for: "きょうはいいてんきです")
        #expect(candidates.contains { $0.readingCount < 11 })
        #expect(candidates.first?.readingCount == 11)
    }

    @Test("R-16: 取り込んだ辞書の語を渡すと，文の中の語として候補に出る")
    func auxiliaryWords() throws {
        let session = try makeEngine().makeSession()
        let word = AuxiliaryWord(word: DictionaryWord(reading: "でんあつ", word: "電圧ピヨ", wordClass: .noun), costOffset: 0)
        #expect(!session.candidates(for: "でんあつをはかる").contains { $0.text.hasPrefix("電圧ピヨ") })
        session.setAuxiliaryWords([word])
        #expect(session.candidates(for: "でんあつをはかる").contains { $0.text.hasPrefix("電圧ピヨ") })
        session.setAuxiliaryWords([])
        #expect(!session.candidates(for: "でんあつをはかる").contains { $0.text.hasPrefix("電圧ピヨ") })
    }

    @Test("R-16: 本体の辞書に無い読みの取り込んだ辞書の語も，文の途中で候補に出る")
    func auxiliaryWordsOutsideDefaultDictionary() throws {
        // 「ぴえぞでんき」は本体の辞書に 1 語としては無い読み．エンジンが本体の辞書の続きだけをたどると，読み全体と一致したときにしか出ない．
        // 「ピエゾ」と「電気」をつないだ候補と見分けるため，語は本体の辞書から作れない表記にする
        let session = try makeEngine().makeSession()
        let word = AuxiliaryWord(word: DictionaryWord(reading: "ぴえぞでんき", word: "ピヨ圧電", wordClass: .noun), costOffset: 0)
        #expect(!session.candidates(for: "ぴえぞでんきをつかう").contains { $0.text.contains("ピヨ圧電") })
        session.setAuxiliaryWords([word])
        #expect(session.candidates(for: "ぴえぞでんきをつかう").contains { $0.text.contains("ピヨ圧電") })
        #expect(session.candidates(for: "これはぴえぞでんきをつかう").contains { $0.text.contains("ピヨ圧電") })
    }

    /// 専門用語の辞書(読みから語を引く)
    @MainActor
    private final class Terms: TermDictionaryLookup {
        func words(reading: String) -> [TermWord] {
            reading == "ぴえぞでんき" ? [TermWord(word: DictionaryWord(reading: reading, word: "ピヨ圧電"), field: .engineering)] : []
        }
    }

    @MainActor
    private final class CurrentSettings: SettingsReading {
        var current = DefaultSettings.settings
    }

    @Test("R-29: 専門用語の辞書の語は，ほかの入力欄に残らない．流した順でも，続けて変換しても結果が変わらない")
    func termsStayInTheirOwnField() throws {
        let engine = try makeEngine()
        let on = CurrentSettings(), off = CurrentSettings()
        off.current.termDictionary = false
        func field(_ settings: CurrentSettings) -> SupplementedConverter {
            SupplementedConverter(engine.makeSession(), settings: settings, calendar: SystemCalendar(clock: { Date() }), terms: Terms())
        }
        func texts(_ converter: SupplementedConverter) -> [String] { converter.candidates(for: "ぴえぞでんきをつかう").map(\.text) }
        let shows = { (texts: [String]) in texts.contains { $0.contains("ピヨ圧電") } }
        let before = texts(field(off))
        #expect(!shows(before))
        // オンの入力欄のあとに，オフの新しい入力欄で変換する
        let first = field(on)
        let words = texts(first)
        #expect(shows(words))
        #expect(texts(field(off)) == before)
        // 前から使っている入力欄に戻っても，新しい入力欄でも，オンの結果は同じ
        #expect(texts(first) == words)
        #expect(texts(field(on)) == words)
        // 変換の途中で設定をオフにしたら，次の変換から出さない
        on.current.termDictionary = false
        #expect(texts(first) == before)
    }

    @Test("ユーザー辞書から消した語は，その語で変換した入力欄でも，新しい入力欄でも出ない")
    func deletedUserWords() throws {
        let engine = try makeEngine()
        var settings = DefaultSettings.settings
        let session = engine.makeSession()
        let shows = { (session: any KanaKanjiConverting) in session.candidates(for: "でんあつをはかる").contains { $0.text.contains("電圧ピヨ") } }
        #expect(!shows(session))
        settings.userDictionary = [UserDictionaryEntry(reading: "でんあつ", word: "電圧ピヨ")]
        engine.apply(settings)
        #expect(shows(session) && shows(engine.makeSession()))
        settings.userDictionary = []
        engine.apply(settings)
        #expect(!shows(session) && !shows(engine.makeSession()))
        // リンクした辞書の語も同じ
        engine.setLinkedDictionaryEntries([UserDictionaryEntry(reading: "でんあつ", word: "電圧ピヨ")])
        #expect(shows(session))
        engine.setLinkedDictionaryEntries([])
        #expect(!shows(session) && !shows(engine.makeSession()))
    }

    @Test("空の読みには何も返さない")
    func empty() throws {
        #expect(try makeEngine().makeSession().candidates(for: "").isEmpty)
    }

    @Test("学習のディレクトリは本人だけが使える権限で作る")
    func permissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-engine-\(UUID().uuidString)")
        _ = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "test")
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o700)
        #endif
    }
}
