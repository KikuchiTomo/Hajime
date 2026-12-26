import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimeTestSupport
import Testing

/// ユーザー辞書に登録した語の候補の順を，本物の辞書で確かめる結合テスト
@Suite("登録した語の候補の順(本物の辞書)")
@MainActor
struct RegisteredWordEngineTests {
    private func makeConverter(_ entries: [UserDictionaryEntry]) throws -> (SupplementedConverter, AzooKeyConverterEngine) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-engine-\(UUID().uuidString)")
        let engine = try AzooKeyConverterEngine(memoryDirectory: directory, versionString: "Hajime tests")
        var settings = DefaultSettings.settings
        settings.userDictionary = entries
        engine.apply(settings)
        return (SupplementedConverter(engine.makeSession(), settings: FakeSettings(settings), calendar: FakeCalendar()), engine)
    }

    @Test("R-21: 短い読みで登録した語は，読み全体が一致すれば変換したときの 1 番目に出る．長い読みの途中に入った候補は，登録しないときに上に出る候補より下に来る",
          arguments: [("うる", "販る", "うるさい"), ("かい", "株式会社はじめ", "かいしゃ"), ("かた", "潟", "かたづける")])
    func shortWordDoesNotIntrude(reading: String, word: String, longer: String) throws {
        let (converter, engine) = try makeConverter([UserDictionaryEntry(reading: reading, word: word)])
        #expect(converter.listCandidates(for: reading).first?.text == word)
        let (plain, plainEngine) = try makeConverter([])
        func texts(_ candidates: [Candidate]) -> [String] { candidates.filter { $0.readingCount == longer.count }.map(\.text) }
        let pairs = [(texts(converter.candidates(for: longer)), texts(plain.candidates(for: longer))),
                     (texts(converter.listCandidates(for: longer)), texts(plain.listCandidates(for: longer)))]
        for (registered, unregistered) in pairs {
            let intruding = registered.firstIndex { $0.hasPrefix(word) } ?? registered.count
            for text in unregistered.prefix(DefaultSettings.suggestionCount) {
                let index = try #require(registered.firstIndex(of: text))
                #expect(index < intruding, "\(text)")
            }
        }
        withExtendedLifetime((engine, plainEngine)) {}
    }
}
